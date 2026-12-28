-- 20261227230000_plan_limits_and_rights, and the emergency stop.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;
select no_plan();

create function pg_temp.student(p_id uuid) returns void language sql as $$
  insert into auth.users (
    id, instance_id, aud, role, email, encrypted_password,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_anonymous
  ) values (
    p_id, '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', null, '', '{}', '{}', now(), now(), false
  );
$$;

create function pg_temp.buy(p_id text, p_user uuid, p_environment text,
                            p_expires timestamptz, p_at timestamptz default now())
returns text language sql as $$
  select public.apply_verified_subscription_state(
    p_id, p_user, p_id || '-tx', 'com.felipegutierrez.albus.pro.monthly',
    p_environment, p_at, p_expires, null, p_id || '-event', p_at, 'APP_STORE', 'unit-app');
$$;

select pg_temp.student(('e3000000-0000-4000-8000-00000000000' || i)::uuid)
  from generate_series(1, 6) i;

-- -------------------------------------------------------------------------
-- A test purchase keeps a plan for a day at a time.

select is(pg_temp.buy('test-long', 'e3000000-0000-4000-8000-000000000001', 'Sandbox',
                      now() + interval '10 years'), 'active_pro',
          'a test purchase unlocks the plan, whatever date it carries');
select is((select expires_at from public.entitlements
            where user_id = 'e3000000-0000-4000-8000-000000000001'),
          now() + interval '25 hours',
          'until 25 hours after it was made, unless it renews');

select is(pg_temp.buy('test-day', 'e3000000-0000-4000-8000-000000000002', 'Sandbox',
                      now() + interval '1 day'), 'active_pro',
          'a day-long one, the longest Apple makes, unlocks it too');
select is((select expires_at from public.entitlements
            where user_id = 'e3000000-0000-4000-8000-000000000002'),
          now() + interval '1 day',
          'and keeps the date Apple gave it');

select is(pg_temp.buy('test-old', 'e3000000-0000-4000-8000-000000000003', 'Sandbox',
                      now() + interval '10 years', now() - interval '26 hours'), 'inactive',
          'one that has not renewed in more than a day has ended');
select is(public.effective_tier('e3000000-0000-4000-8000-000000000003'), 'free',
          'so the account is Free');

select isnt(pg_temp.buy('test-none', 'e3000000-0000-4000-8000-000000000004', 'Sandbox', null),
            'active_pro', 'a test purchase with no end date still unlocks nothing');
select is(public.effective_tier('e3000000-0000-4000-8000-000000000004'), 'free',
          'and leaves the account Free');

select is(pg_temp.buy('real-year', 'e3000000-0000-4000-8000-000000000005', 'Production',
                      now() + interval '1 year'), 'active_pro',
          'a real purchase unlocks the plan');
select is((select expires_at from public.entitlements
            where user_id = 'e3000000-0000-4000-8000-000000000005'),
          now() + interval '1 year',
          'for as long as was paid for');

-- -------------------------------------------------------------------------
-- The emergency stop, exactly as docs/security/incident-runbook.md gives it.

insert into public.app_config (key, int_value) values ('ai_emergency_stop', 1)
on conflict (key) do update set int_value = 1, updated_at = now();
select throws_ok(
  $$select public.check_and_record_ai_usage(
      'e3000000-0000-4000-8000-000000000005', 'grade', 'claude-sonnet-5')$$,
  'Q0013', 'AI_EMERGENCY_STOP', 'with the stop on, a paying student''s marking does not start');
select throws_ok(
  $$select public.check_and_record_ai_usage(
      'e3000000-0000-4000-8000-000000000006', 'breakdown', 'claude-haiku-4-5')$$,
  'Q0013', 'AI_EMERGENCY_STOP', 'nor does a Free student''s plan');
select is((select count(*)::integer from public.ai_usage
            where user_id in ('e3000000-0000-4000-8000-000000000005',
                              'e3000000-0000-4000-8000-000000000006')), 0,
          'and nothing is recorded as spent');

insert into public.app_config (key, int_value) values ('ai_emergency_stop', 0)
on conflict (key) do update set int_value = 0, updated_at = now();

-- -------------------------------------------------------------------------
-- Rights nothing uses are gone, and what the functions do still works.

select ok(not has_table_privilege('authenticated', 'public.profiles', 'insert'),
          'a student cannot add a profile');
select ok(not has_table_privilege('authenticated', 'public.profiles', 'update'),
          'or change one');
select ok(has_table_privilege('authenticated', 'public.profiles', 'select'),
          'and can still read their own');
select is((select count(*)::integer from public.profiles
            where id = 'e3000000-0000-4000-8000-000000000006'), 1,
          'which signing up still makes');

select ok(not has_table_privilege('service_role', t, p), format('the functions cannot %s %s', p, t))
  from unnest(array['public.plans', 'public.ai_usage']) t,
       unnest(array['insert', 'update', 'delete', 'truncate']) p;

set local role service_role;
select is((select count(*)::integer from public.plans), 3, 'the functions can still read the plans');
select lives_ok(
  $$select public.finalize_ai_usage(
      public.check_and_record_ai_usage(
        'e3000000-0000-4000-8000-000000000006', 'breakdown', 'claude-haiku-4-5'),
      'completed', 1000, 500)$$,
  'and still record what an AI call cost');
reset role;
select is((select actual_cost_microusd from public.ai_usage
            where user_id = 'e3000000-0000-4000-8000-000000000006'), 3500,
          'at the ledger''s own prices');

select * from finish();
rollback;
