-- TEST PROJECT ONLY. Run the whole file. No error = passed. Everything is rolled back.
begin;
create function pg_temp.fails(q text) returns boolean language plpgsql as $$ begin execute q; return false; exception when others then return true; end $$;
create function pg_temp.login(u uuid) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub',u,'role','authenticated')::text, true) $$;
create function pg_temp.pay(s uuid, a numeric, d date default today()) returns uuid language sql as $$ select record_payment(s,a,d,gen_random_uuid()) $$;
create function pg_temp.st(s uuid, out rem numeric, out nxt date) language sql as $$
  select remaining, (select next_due_date from students where id = s) from student_balances where id = s $$;
create function pg_temp.add(d date) returns uuid language sql as $$
  insert into students (first_name,last_name,monthly_fee,first_due_date) values ('T','T',100,d) returning id $$;
do $$
declare a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); s uuid; p uuid; m date := (today() + interval '1 month')::date;
begin
  insert into auth.users (id,email) values (a,a||'@test.az'), (b,b||'@test.az');
  insert into subscriptions values (a, today()+30), (b, today()+30);
  perform pg_temp.login(a); set local role authenticated;

  s := pg_temp.add(today()); perform pg_temp.pay(s,60); assert (pg_temp.st(s)).rem = 40, '100-60';
  perform pg_temp.pay(s,30); assert (pg_temp.st(s)).rem = 10 and (pg_temp.st(s)).nxt = m, 'partials';
  perform pg_temp.pay(s,10); assert (pg_temp.st(s)).rem = 0 and (pg_temp.st(s)).nxt = m, 'settled';

  s := pg_temp.add((today() - interval '1 month')::date); perform pg_temp.pay(s,60); assert (pg_temp.st(s)).rem = 140, 'carry 140';
  s := pg_temp.add((today() - interval '3 months')::date); perform pg_temp.pay(s,250); assert (pg_temp.st(s)).rem = 150, 'arrears';
  assert (select array_agg(paid_amount order by due_date) from payment_obligations where student_id = s) = array[100,100,50,0]::numeric[], 'oldest first';

  s := pg_temp.add(today()+2); p := pg_temp.pay(s,100); assert (pg_temp.st(s)).nxt = m, 'early';
  assert pg_temp.fails(format('select pg_temp.pay(%L,100)', s)), 'second future cycle';
  perform reverse_payment(p,'test'); assert (pg_temp.st(s)).rem = 100 and (pg_temp.st(s)).nxt = (today()+2 + interval '1 month')::date, 'reverse early';

  s := pg_temp.add(today()); perform pg_temp.pay(s,100); p := pg_temp.pay(s,100);
  perform reverse_payment(p,'test'); assert (pg_temp.st(s)).rem = 0 and (pg_temp.st(s)).nxt = m, 'reverse advance';

  s := pg_temp.add(today()); p := pg_temp.pay(s,50); perform reverse_payment(p,'test');
  p := pg_temp.pay(s,100,today()-5); assert (pg_temp.st(s)).nxt = (today()-5 + interval '1 month')::date, 'reversed date ignored';

  perform pg_temp.login(b);
  assert not exists (select 1 from students) and not exists (select 1 from payments) and not exists (select 1 from payment_obligations)
    and not exists (select 1 from student_balances), 'B reads A';
  assert pg_temp.fails(format('select pg_temp.pay(%L,1)', s)), 'B pays A';
  assert pg_temp.fails(format('select reverse_payment(%L,%L)', p, 'x')), 'B reverses A';
  update students set first_name = 'X' where id = s; assert not found, 'B edits A';
  assert pg_temp.fails('select run_daily()'), 'run_daily exposed';
  assert pg_temp.fails('update profiles set role = ''super_admin'''), 'role escalation';

  reset role; update subscriptions set expires_on = today()-1 where teacher_id = a;
  perform run_daily(); perform pg_temp.login(a); set local role authenticated;
  assert pg_temp.fails('select pg_temp.add(today())'), 'expired insert';
  assert pg_temp.fails(format('select pg_temp.pay(%L,1)', s)), 'expired pay';
  assert pg_temp.fails(format('select reverse_payment(%L,%L)', p, 'x')), 'expired reverse';
  update students set first_name = 'X' where id = s; assert not found, 'expired edit';
  update notifications set read_at = now(); assert not found, 'expired mark read';
end $$;
rollback;
