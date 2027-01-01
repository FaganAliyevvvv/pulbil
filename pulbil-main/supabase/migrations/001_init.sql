create function today() returns date language sql stable
as $$ select (now() at time zone 'Asia/Baku')::date $$;

create table profiles (
  id uuid primary key references auth.users on delete cascade,
  full_name text not null default '',
  role text not null default 'teacher' check (role in ('teacher','super_admin')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now());

create table subscriptions (
  teacher_id uuid primary key references profiles on delete cascade,
  expires_on date not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now());

create table students (
  id uuid primary key default gen_random_uuid(),
  teacher_id uuid not null default auth.uid() references profiles,
  first_name text not null check (trim(first_name) <> ''),
  last_name text not null check (trim(last_name) <> ''),
  phone text,
  monthly_fee numeric(10,2) not null check (monthly_fee > 0),
  first_due_date date not null check (first_due_date >= '2020-01-01'),
  anchor_date date not null,
  cycle_no int not null default 0,
  next_due_date date generated always as ((anchor_date + make_interval(months => cycle_no))::date) stored,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, teacher_id));

create table payment_obligations (
  id uuid primary key default gen_random_uuid(),
  teacher_id uuid not null,
  student_id uuid not null,
  due_date date not null,
  amount numeric(10,2) not null check (amount > 0),
  paid_amount numeric(10,2) not null default 0 check (paid_amount between 0 and amount),
  status text generated always as (case when paid_amount = amount then 'Ödənilib'
    when paid_amount > 0 then 'Qismən ödənilib' else 'Ödənilməyib' end) stored,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (student_id, due_date),
  foreign key (student_id, teacher_id) references students (id, teacher_id));

create table payments (
  id uuid primary key default gen_random_uuid(),
  teacher_id uuid not null,
  student_id uuid not null,
  amount numeric(10,2) not null check (amount > 0),
  paid_on date not null,
  note text,
  request_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (teacher_id, request_id),
  foreign key (student_id, teacher_id) references students (id, teacher_id));

create table payment_allocations (
  payment_id uuid references payments,
  obligation_id uuid references payment_obligations,
  teacher_id uuid not null,
  amount numeric(10,2) not null check (amount > 0),
  primary key (payment_id, obligation_id));

create table notifications (
  id uuid primary key default gen_random_uuid(),
  teacher_id uuid not null references profiles,
  obligation_id uuid not null references payment_obligations,
  type text not null check (type in ('upcoming','overdue')),
  message text not null,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (obligation_id, type));

create index on students (teacher_id);
create index on payment_obligations (teacher_id, due_date);
create index on payments (teacher_id, paid_on);
create index on notifications (teacher_id, read_at);

create function touch() returns trigger language plpgsql
as $$ begin new.updated_at = now(); return new; end $$;
do $$ declare t text; begin
  foreach t in array array['profiles','subscriptions','students','payment_obligations','payments','notifications'] loop
    execute format('create trigger touch before update on %I for each row execute function touch()', t);
  end loop; end $$;

-- the role is never taken from user-supplied metadata
create function new_user() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, full_name) values (new.id, coalesce(new.raw_user_meta_data->>'full_name',''));
  return new;
end $$;
create trigger on_new_user after insert on auth.users for each row execute function new_user();

create function can_read() returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and role = 'teacher' and is_active) $$;
create function can_write() returns boolean language sql stable security definer set search_path = public as $$
  select can_read() and exists (select 1 from subscriptions where teacher_id = auth.uid() and expires_on >= today()) $$;

create function generate_obligations(p_student uuid, p_until date) returns void
language plpgsql security definer set search_path = public as $$
declare s students; d date;
begin
  select * into s from students where id = p_student and is_active for update;
  if not found then return; end if;
  loop
    d := (s.anchor_date + make_interval(months => s.cycle_no))::date;
    exit when d > p_until;
    insert into payment_obligations (teacher_id, student_id, due_date, amount)
    values (s.teacher_id, s.id, d, s.monthly_fee) on conflict (student_id, due_date) do nothing;
    s.cycle_no := s.cycle_no + 1;
  end loop;
  update students set cycle_no = s.cycle_no where id = s.id;
end $$;

create function horizon() returns date language sql stable as $$
  select greatest((date_trunc('month', today()) + interval '1 month - 1 day')::date, today() + 3) $$;

create function student_before() returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.anchor_date := new.first_due_date; new.cycle_no := 0;
  elsif new.is_active and not old.is_active and old.next_due_date < today() then
    new.anchor_date := today(); new.cycle_no := 0; -- inactive months are not billed
  end if;
  return new;
end $$;
create trigger student_before before insert or update of is_active on students
for each row execute function student_before();

create function student_after() returns trigger language plpgsql security definer set search_path = public as $$
begin perform generate_obligations(new.id, horizon()); return new; end $$;
create trigger student_after after insert on students for each row execute function student_after();

-- One transaction: oldest debt is paid first
create function record_payment(p_student uuid, p_amount numeric, p_paid_on date, p_request_id uuid, p_note text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare s students; o payment_obligations; v_id uuid; v_left numeric; v_part numeric; v_open numeric; v_settled date;
begin
  if not can_write() then raise exception 'İcazə yoxdur və ya abunəlik bitib'; end if;
  select * into s from students where id = p_student and teacher_id = auth.uid() for update;
  if not found then raise exception 'Şagird tapılmadı'; end if;
  select id into v_id from payments where teacher_id = auth.uid() and request_id = p_request_id;
  if found then return v_id; end if; -- double click or retry
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'Məbləğ yanlışdır'; end if;
  if p_paid_on is null or p_paid_on > today() then raise exception 'Tarix yanlışdır'; end if;
  perform generate_obligations(s.id, horizon());
  select coalesce(sum(amount - paid_amount), 0) into v_open from payment_obligations where student_id = s.id;
  if v_open = 0 and s.is_active then -- advance payment for the next cycle
    select next_due_date into s.next_due_date from students where id = s.id;
    perform generate_obligations(s.id, s.next_due_date);
    select coalesce(sum(amount - paid_amount), 0) into v_open from payment_obligations where student_id = s.id;
  end if;
  if p_amount > v_open then raise exception 'Məbləğ borcdan çoxdur (% AZN)', v_open; end if;

  insert into payments (teacher_id, student_id, amount, paid_on, note, request_id)
  values (s.teacher_id, s.id, p_amount, p_paid_on, p_note, p_request_id) returning id into v_id;
  v_left := p_amount;
  for o in select * from payment_obligations where student_id = s.id and paid_amount < amount order by due_date for update loop
    exit when v_left = 0;
    v_part := least(v_left, o.amount - o.paid_amount);
    update payment_obligations set paid_amount = paid_amount + v_part where id = o.id;
    insert into payment_allocations values (v_id, o.id, s.teacher_id, v_part);
    v_left := v_left - v_part;
  end loop;

  if p_amount = v_open then -- fully settled: restart the cycle from the settlement date
    select max(paid_on) into v_settled from payments where student_id = s.id;
    update students set anchor_date = (v_settled + interval '1 month')::date, cycle_no = 0 where id = s.id;
  end if;
  return v_id;
end $$;

create function run_daily() returns void language plpgsql security definer set search_path = public as $$
begin
  perform generate_obligations(id, horizon()) from students where is_active;
  insert into notifications (teacher_id, obligation_id, type, message)
  select o.teacher_id, o.id, k.type,
    s.first_name || ' ' || s.last_name || ': ' || (o.amount - o.paid_amount) || ' AZN, son tarix ' || to_char(o.due_date, 'DD.MM.YYYY')
  from payment_obligations o join students s on s.id = o.student_id
  cross join lateral (select case when o.due_date < today() then 'overdue' else 'upcoming' end as type) k
  where o.paid_amount < o.amount and o.due_date <= today() + 3
  on conflict (obligation_id, type) do nothing;
end $$;

create view student_balances with (security_invoker = true) as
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
  left join payment_obligations o on o.student_id = s.id
    and o.due_date < m.start + interval '1 month'
    and (o.due_date >= m.start or o.paid_amount < o.amount)
  group by s.id, m.start) x;

do $$ declare t text; begin
  foreach t in array array['profiles','subscriptions','students','payment_obligations','payments','payment_allocations','notifications'] loop
    execute format('alter table %I enable row level security', t);
  end loop;
  foreach t in array array['students','payment_obligations','payments','payment_allocations','notifications'] loop
    execute format('create policy own_read on %I for select using (teacher_id = auth.uid() and can_read())', t);
  end loop; end $$;
create policy own_profile on profiles for select using (id = auth.uid());
create policy own_sub on subscriptions for select using (teacher_id = auth.uid());
create policy add_student on students for insert with check (teacher_id = auth.uid() and can_write());
create policy edit_student on students for update using (teacher_id = auth.uid() and can_write()) with check (teacher_id = auth.uid());
create policy mark_read on notifications for update using (teacher_id = auth.uid() and can_read()) with check (teacher_id = auth.uid());

revoke all on all tables in schema public from anon, authenticated;
grant select on all tables in schema public to authenticated;
grant insert (first_name, last_name, phone, monthly_fee, first_due_date) on students to authenticated;
grant update (first_name, last_name, phone, monthly_fee, is_active) on students to authenticated;
grant update (read_at) on notifications to authenticated;
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function today(), can_read(), can_write(), record_payment(uuid,numeric,date,uuid,text) to authenticated;
grant execute on function today(), run_daily() to service_role;
