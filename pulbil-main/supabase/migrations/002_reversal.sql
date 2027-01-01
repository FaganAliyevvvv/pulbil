alter table payments add reversed_at timestamptz, add reversal_reason text, add prev_anchor date, add prev_cycle int;

create function keep_schedule() returns trigger language plpgsql security definer set search_path = public as $$
begin
  select anchor_date, cycle_no into new.prev_anchor, new.prev_cycle from students where id = new.student_id;
  return new;
end $$;
create trigger keep_schedule before insert on payments for each row execute function keep_schedule();

-- Only the newest live payment can be reversed, so oldest-first allocation stays consistent
create function reverse_payment(p_payment uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare p payments;
begin
  if not can_write() then raise exception 'İcazə yoxdur'; end if;
  select * into p from payments where id = p_payment and teacher_id = auth.uid();
  if not found then raise exception 'Ödəniş tapılmadı'; end if;
  perform 1 from students where id = p.student_id for update;
  select * into p from payments where id = p_payment;
  if p.reversed_at is not null then return; end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'Səbəb yazın'; end if;
  if exists (select 1 from payments where student_id = p.student_id and reversed_at is null and created_at > p.created_at)
    then raise exception 'Əvvəlcə daha yeni ödənişi ləğv edin'; end if;
  update payment_obligations o set paid_amount = o.paid_amount - a.amount
    from payment_allocations a where a.payment_id = p.id and a.obligation_id = o.id;
  update payments set reversed_at = now(), reversal_reason = p_reason where id = p.id;
  -- restore the old schedule only if nothing was billed under the new one
  update students s set anchor_date = p.prev_anchor, cycle_no = p.prev_cycle
    where s.id = p.student_id and p.prev_anchor is not null and s.anchor_date <> p.prev_anchor
    and not exists (select 1 from payment_obligations where student_id = s.id and due_date >= s.anchor_date);
end $$;
revoke execute on function keep_schedule(), reverse_payment(uuid,text) from public, anon, authenticated;
grant execute on function reverse_payment(uuid,text) to authenticated;

-- fix: show every open obligation, including ones due early next month
create or replace view student_balances with (security_invoker = true) as
select *, case when remaining = 0 then 'Ödənilib' when paid > 0 then 'Qismən ödənilib' else 'Ödənilməyib' end as status
from (
  select s.id, s.teacher_id, s.first_name, s.last_name, s.phone, s.monthly_fee, s.is_active,
    coalesce(sum(o.amount - o.paid_amount) filter (where o.due_date < m.start), 0) as previous_debt,
    coalesce(sum(o.amount) filter (where o.due_date >= m.start), 0) as current_fee,
    coalesce(sum(o.paid_amount), 0) as paid,
    coalesce(sum(o.amount - o.paid_amount), 0) as remaining,
    coalesce(min(o.due_date) filter (where o.paid_amount < o.amount), s.next_due_date) as due_date
  from students s
  cross join (select date_trunc('month', today())::date as start) m
  left join payment_obligations o on o.student_id = s.id and (o.due_date >= m.start or o.paid_amount < o.amount)
  group by s.id, m.start) x;
