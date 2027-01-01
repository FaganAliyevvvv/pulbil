alter table payments add seq bigint generated always as identity, add new_anchor date, add advance boolean not null default false;
alter table payment_obligations add voided_at timestamptz;
drop trigger keep_schedule on payments; drop function keep_schedule();
drop policy own_read on payment_obligations;
create policy own_read on payment_obligations for select using (teacher_id = auth.uid() and can_read() and voided_at is null);
drop policy mark_read on notifications;
create policy mark_read on notifications for update using (teacher_id = auth.uid() and can_write()) with check (teacher_id = auth.uid());

create or replace function generate_obligations(p_student uuid, p_until date) returns void
language plpgsql security definer set search_path = public as $$
declare s students; d date;
begin
  select * into s from students where id = p_student and is_active for update;
  if not found then return; end if;
  loop
    d := (s.anchor_date + make_interval(months => s.cycle_no))::date;
    exit when d > p_until;
    insert into payment_obligations as o (teacher_id, student_id, due_date, amount)
    values (s.teacher_id, s.id, d, s.monthly_fee)
    on conflict (student_id, due_date) do update set voided_at = null, amount = excluded.amount where o.voided_at is not null;
    s.cycle_no := s.cycle_no + 1;
  end loop;
  update students set cycle_no = s.cycle_no where id = s.id;
end $$;

create or replace function record_payment(p_student uuid, p_amount numeric, p_paid_on date, p_request_id uuid, p_note text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare s students; o payment_obligations; v_id uuid; v_left numeric; v_part numeric; v_open numeric; v_new date; v_adv boolean := false;
begin
  if not can_write() then raise exception 'İcazə yoxdur və ya abunəlik bitib'; end if;
  select * into s from students where id = p_student and teacher_id = auth.uid() for update;
  if not found then raise exception 'Şagird tapılmadı'; end if;
  select id into v_id from payments where teacher_id = auth.uid() and request_id = p_request_id;
  if found then return v_id; end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'Məbləğ yanlışdır'; end if;
  if p_paid_on is null or p_paid_on > today() then raise exception 'Tarix yanlışdır'; end if;
  perform generate_obligations(s.id, horizon());
  select * into s from students where id = s.id; -- schedule before this payment
  select coalesce(sum(amount - paid_amount), 0) into v_open from payment_obligations where student_id = s.id and voided_at is null;
  if v_open = 0 and s.is_active then
    if exists (select 1 from payment_obligations where student_id = s.id and voided_at is null and due_date > today())
      then raise exception 'Növbəti dövr artıq ödənilib'; end if;
    perform generate_obligations(s.id, s.next_due_date);
    v_adv := true;
    select coalesce(sum(amount - paid_amount), 0) into v_open from payment_obligations where student_id = s.id and voided_at is null;
  end if;
  if p_amount > v_open then raise exception 'Məbləğ borcdan çoxdur (% AZN)', v_open; end if;

  insert into payments (teacher_id, student_id, amount, paid_on, note, request_id, prev_anchor, prev_cycle, advance)
  values (s.teacher_id, s.id, p_amount, p_paid_on, p_note, p_request_id, s.anchor_date, s.cycle_no, v_adv) returning id into v_id;
  v_left := p_amount;
  for o in select * from payment_obligations where student_id = s.id and voided_at is null and paid_amount < amount order by due_date for update loop
    exit when v_left = 0;
    v_part := least(v_left, o.amount - o.paid_amount);
    update payment_obligations set paid_amount = paid_amount + v_part where id = o.id;
    insert into payment_allocations values (v_id, o.id, s.teacher_id, v_part);
    v_left := v_left - v_part;
  end loop;

  if p_amount = v_open then
    select (max(paid_on) + interval '1 month')::date into v_new from payments where student_id = s.id and reversed_at is null;
    update students set anchor_date = v_new, cycle_no = 0 where id = s.id;
    update payments set new_anchor = v_new where id = v_id;
  end if;
  return v_id;
end $$;

create or replace function reverse_payment(p_payment uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare p payments; s students; v_void uuid[];
begin
  if not can_write() then raise exception 'İcazə yoxdur'; end if;
  select * into p from payments where id = p_payment and teacher_id = auth.uid();
  if not found then raise exception 'Ödəniş tapılmadı'; end if;
  select * into s from students where id = p.student_id for update;
  select * into p from payments where id = p_payment;
  if p.reversed_at is not null then return; end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'Səbəb yazın'; end if;
  if exists (select 1 from payments where student_id = p.student_id and reversed_at is null and seq > p.seq)
    then raise exception 'Əvvəlcə daha yeni ödənişi ləğv edin'; end if;
  update payment_obligations o set paid_amount = o.paid_amount - a.amount
    from payment_allocations a where a.payment_id = p.id and a.obligation_id = o.id;
  update payments set reversed_at = now(), reversal_reason = p_reason where id = p.id;
  -- undo the schedule change, unless it was reset since (e.g. reactivation)
  if (p.new_anchor is not null or p.advance) and s.anchor_date = coalesce(p.new_anchor, p.prev_anchor) then
    select array_agg(id) into v_void from payment_obligations
      where student_id = s.id and paid_amount = 0 and created_at >= p.created_at
      and due_date >= least((p.prev_anchor + make_interval(months => p.prev_cycle))::date, p.new_anchor);
    delete from notifications where obligation_id = any(v_void);
    update payment_obligations set voided_at = now() where id = any(v_void);
    update students set anchor_date = p.prev_anchor, cycle_no = p.prev_cycle where id = s.id;
    perform generate_obligations(s.id, horizon());
  end if;
end $$;

create or replace function run_daily() returns void language plpgsql security definer set search_path = public as $$
begin
  perform generate_obligations(id, horizon()) from students where is_active;
  insert into notifications (teacher_id, obligation_id, type, message)
  select o.teacher_id, o.id, case when o.due_date < today() then 'overdue' else 'upcoming' end,
    s.first_name || ' ' || s.last_name || ': ' || (o.amount - o.paid_amount) || ' AZN, son tarix ' || to_char(o.due_date, 'DD.MM.YYYY')
  from payment_obligations o join students s on s.id = o.student_id
  where o.voided_at is null and o.paid_amount < o.amount and o.due_date <= today() + 3
  on conflict (obligation_id, type) do nothing;
end $$;
