-- One student's AI usage is found by index and counted once, however many
-- ways it belongs to them (20261231200000).
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;
select no_plan();

create function pg_temp.u(i integer) returns uuid language sql immutable as
  $$ select ('c0c00000-0000-4000-8000-' || lpad(i::text, 12, '0'))::uuid $$;
create function pg_temp.sign_up(i integer, apple text) returns void language sql as $$
  insert into auth.users (id, instance_id, aud, role, created_at, updated_at, is_anonymous)
  values (pg_temp.u(i), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          now(), now(), apple is null);
  insert into auth.identities (user_id, provider_id, identity_data, provider, created_at, updated_at)
  select pg_temp.u(i), apple, jsonb_build_object('sub', apple), 'apple', now(), now()
   where apple is not null;
$$;
create function pg_temp.use(i integer, p_kind text, p_state text, p_age interval, p_actual integer)
returns uuid language sql as $$
  insert into public.ai_usage (user_id, kind, model, attempt_state, reserved_cost_microusd,
                               actual_cost_microusd, budget_pool, created_at)
  values (pg_temp.u(i), p_kind, 'claude-sonnet-5', p_state, 1000, p_actual, 'free', now() - p_age)
  returning id;
$$;
create function pg_temp.buy(i integer, purchase text) returns void language sql as $$
  select public.apply_verified_subscription_state(purchase, pg_temp.u(i), 'tx-' || purchase,
    'com.felipegutierrez.albus.pro.monthly', 'Production', now(), now() + interval '1 month', null,
    'buy-' || purchase, now() - interval '3 days', 'APP_STORE', 'unit-app');
$$;
-- Plans this week, attempts this week, attempts this hour, gradings this week, cost this week.
create function pg_temp.counts(i integer) returns text language sql as $$
  select concat_ws(' ',
    public.ai_spend_count(pg_temp.u(i), 'breakdown', interval '7 days'),
    private.ai_attempt_count(pg_temp.u(i), 'breakdown', interval '7 days'),
    private.ai_attempt_count(pg_temp.u(i), 'breakdown', interval '1 hour'),
    public.ai_spend_count(pg_temp.u(i), 'grade', interval '7 days'),
    private.ai_account_cost(pg_temp.u(i), interval '7 days'));
$$;

-- ---------------------------------------------------------------------------
-- Each way of belonging. Student 1 deleted an account (3) that used the same
-- Apple ID, and holds a purchase that student 4 used first. Costs of 1, 20 and
-- 300 say which rows were counted.

select pg_temp.sign_up(3, 'by-index-one');
select pg_temp.use(3, 'breakdown', 'completed', interval '4 hours', 20);
delete from auth.users where id = pg_temp.u(3);
select pg_temp.sign_up(1, 'by-index-one');
select is(pg_temp.counts(1), '1 1 0 0 20', 'usage of a deleted account with the same Apple ID counts');

select pg_temp.sign_up(4, 'by-index-four');
select pg_temp.buy(4, 'by-index-p1');
select pg_temp.use(4, 'breakdown', 'completed', interval '5 hours', 300);
select public.transfer_verified_subscriptions(array[pg_temp.u(4)], pg_temp.u(1), 'by-index-move',
  now() - interval '1 minute', array['unit-app']);
select is((select user_id from public.subscription_transactions
            where original_transaction_id = 'by-index-p1'), pg_temp.u(1), 'the purchase moved');
select is(pg_temp.counts(1), '2 2 0 0 320', 'usage tied to a purchase the student now holds counts');
select is(pg_temp.counts(4), '1 1 0 0 300', 'and the student who made it still counts it as their own');

-- The purchase is held now, so this row is the student's own and the purchase's.
select pg_temp.use(1, 'breakdown', 'completed', interval '3 hours', 1);
select is((select count(*)::integer from private.ai_usage_purchases l join public.ai_usage u on u.id = l.usage_id
            where u.user_id = pg_temp.u(1)), 1, 'the student''s own usage is tied to their purchase too');
select is(pg_temp.counts(1), '3 3 0 0 321', 'a row that is their own and their purchase''s counts once');

-- A second purchase takes a link to every row the first one has.
select pg_temp.buy(1, 'by-index-p2');
select is((select count(*)::integer from private.ai_usage_purchases
            where original_transaction_id = 'by-index-p2'), 2, 'a second purchase is tied to the same usage');
select is(pg_temp.counts(1), '3 3 0 0 321', 'two purchases that lead to the same row count it once');

-- Every row tied in every way at once, and to a second Apple ID nobody has.
insert into private.ai_usage_purchases (usage_id, original_transaction_id)
  select u.id, p from public.ai_usage u, unnest(array['by-index-p1', 'by-index-p2']) p
   where u.actual_cost_microusd in (1, 20, 300)
  on conflict do nothing;
insert into private.ai_usage_apple_ids (usage_id, apple_hash)
  select u.id, h from public.ai_usage u, unnest(array[private.apple_id_hash(pg_temp.u(1)), repeat('a', 64)]) h
   where u.actual_cost_microusd in (1, 20, 300)
  on conflict do nothing;
select is(pg_temp.counts(1), '3 3 0 0 321', 'a row that belongs in every way still counts once');
select is((select count(*)::integer from private.student_ai_usage(pg_temp.u(1), interval '7 days')), 3,
  'and is one row in the shared function');
select is(public.ai_window_resets_at(pg_temp.u(1), 'breakdown', interval '7 days'),
          now() - interval '5 hours' + interval '7 days',
  'the week resets by the oldest row, whichever way it belongs');

-- ---------------------------------------------------------------------------
-- Another student's usage never counts.

select pg_temp.sign_up(2, 'by-index-two');
select pg_temp.buy(2, 'by-index-p3');
select is(pg_temp.counts(2), '0 0 0 0 0', 'a student with no usage has none, whatever others used');
select is(public.ai_window_resets_at(pg_temp.u(2), 'breakdown', interval '7 days'), null,
  'and nothing to wait for');
select pg_temp.use(2, 'breakdown', 'completed', interval '10 minutes', 5000);
select is(pg_temp.counts(2), '1 1 1 0 5000', 'their own usage is counted for them');
select is(pg_temp.counts(1), '3 3 0 0 321', 'and not for anybody else');
select pg_temp.sign_up(5, null);
select is(pg_temp.counts(5), '0 0 0 0 0', 'an account with no Apple ID and no purchase inherits nothing');

-- Ownerless rows exist here (account 3's), and "nobody" must not match them.
select ok((select count(*) > 0 from public.ai_usage where user_id is null), 'there is usage without an owner');
select is((select count(*)::integer from private.student_ai_usage(null, interval '7 days')), 0,
  'no student has no usage, not the ownerless rows');
select is((select count(*)::integer from private.student_ai_usage(pg_temp.u(1), null)), 0,
  'no window, no usage');
select is(private.ai_account_cost(null, interval '7 days'), 0::bigint, 'and costs nothing rather than null');

-- ---------------------------------------------------------------------------
-- The edges of each window and state, first on the student's own rows, then on
-- the same rows reached only through the Apple ID.

select pg_temp.sign_up(7, 'by-index-edges');
select pg_temp.use(7, 'breakdown', 'completed', interval '7 days', 100);
select pg_temp.use(7, 'breakdown', 'completed', interval '7 days' - interval '1 microsecond', 100);
select pg_temp.use(7, 'breakdown', 'failed', interval '30 minutes', 0);
select pg_temp.use(7, 'breakdown', 'reserved', interval '15 minutes', null);
select pg_temp.use(7, 'breakdown', 'reserved', interval '15 minutes' - interval '1 microsecond', null);
select pg_temp.use(7, 'grade', 'completed', interval '2 days', 100);
select is(pg_temp.counts(7), '2 4 3 1 2200',
  'exactly a week old is out, a moment younger is in; failed and stuck calls are attempts, not plans');
select is(public.ai_window_resets_at(pg_temp.u(7), 'breakdown', interval '7 days'),
          now() + interval '1 microsecond', 'the oldest row still in the window decides the reset');
select is(public.ai_window_resets_at(pg_temp.u(7), 'grade', interval '7 days'),
          now() + interval '5 days', 'each kind resets on its own');
select is(public.ai_spend_count(pg_temp.u(7), 'breakdown', interval '15 minutes'), 1,
  'a reservation counts as a plan for 15 minutes, and no longer');
select is(public.ai_spend_count(pg_temp.u(7), 'chat', interval '7 days'), 0, 'a kind never used is zero');

delete from auth.users where id = pg_temp.u(7);
select pg_temp.sign_up(8, 'by-index-edges');
select is((select count(*)::integer from public.ai_usage where user_id = pg_temp.u(8)), 0,
  'the new account has no usage of its own');
select is(pg_temp.counts(8), '2 4 3 1 2200', 'the same edges hold for usage reached by a link');
select is(public.ai_window_resets_at(pg_temp.u(8), 'breakdown', interval '7 days'),
          now() + interval '1 microsecond', 'and the same reset time');

-- ---------------------------------------------------------------------------
-- Counting one student does not read the others. Postgres counts the rows it
-- reads from each table, so this needs no clock: 5,000 rows of other students
-- are in the way, and the four counts read almost none of them.

select pg_temp.sign_up(i, null) from generate_series(100, 149) i;
insert into public.ai_usage (user_id, kind, model, attempt_state, reserved_cost_microusd,
                             actual_cost_microusd, budget_pool, created_at)
select pg_temp.u(100 + g % 50), 'breakdown', 'claude-sonnet-5', 'completed', 1000, 10, 'free',
       now() - g * interval '1 minute'
  from generate_series(1, 5000) g;
analyze public.ai_usage;
analyze private.ai_usage_purchases;
analyze private.ai_usage_apple_ids;

create function pg_temp.usage_rows_read() returns bigint language sql volatile as $$
  select pg_stat_get_xact_tuples_returned('public.ai_usage'::regclass)
       + pg_stat_get_xact_tuples_fetched('public.ai_usage'::regclass);
$$;
create temp table reads (at text, rows bigint);
insert into reads select 'before', pg_temp.usage_rows_read();
select is(pg_temp.counts(1), '3 3 0 0 321', 'the counts are the same with 5,000 other rows around');
insert into reads select 'after', pg_temp.usage_rows_read();
select cmp_ok((select max(rows) - min(rows) from reads), '<', 200::bigint,
  'and five counts together read fewer than 200 rows, not 5,000 each');

select has_index('public', 'gradings', 'gradings_rubric_idx', array['rubric_id'],
  'the gradings made with a rubric are found by index when it is deleted');

-- ---------------------------------------------------------------------------
-- Closed to everyone but the functions above: checked by privilege, never by
-- calling as a student.

select ok(not has_function_privilege(r, 'private.student_ai_usage(uuid, interval)', 'execute'),
  r || ' cannot read a student''s usage rows')
  from unnest(array['anon', 'authenticated', 'service_role']) r;
select ok(not has_function_privilege(r, f, 'execute'), r || ' cannot call ' || f)
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['private.ai_account_cost(uuid, interval)',
                    'private.ai_attempt_count(uuid, text, interval)',
                    'public.ai_spend_count(uuid, text, interval)',
                    'public.ai_window_resets_at(uuid, text, interval)']) f;

select * from finish();
rollback;
