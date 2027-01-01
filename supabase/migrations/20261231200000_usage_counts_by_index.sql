-- 20261231200000_usage_counts_by_index
--
-- Counting one student's AI usage read everybody's.
--
-- A usage row can belong to a student in three ways: it is their own, it is
-- tied to a purchase they hold (20260925170000), or it is tied to their Apple
-- ID by an account they deleted (20261126120000). The four counting functions
-- asked for all three at once, "mine OR my purchase's OR my Apple ID's", and no
-- index can answer an OR across three tables. So Postgres read every student's
-- usage in the window and checked it row by row. Opening the plan screen did
-- that four times, and the gate before every AI call did it up to four times
-- while holding the lock that all students' AI calls wait on.
--
-- Now each way is looked up on its own, through an index that already exists,
-- and the results are put together. Which rows count, and that each counts
-- once, is exactly as before. The cost follows how much one student has used,
-- not how many students there are.
--
-- Deleting a rubric had the same shape of problem: Postgres looked through
-- every student's gradings for the ones made with it, and deleting an account
-- does that once per rubric. That needed an index.

begin;

-- ---------------------------------------------------------------------------
-- 1. One student's usage, found by index.
--
-- The only place that says which rows belong to a student. Two halves that can
-- never hold the same row:
--
--   * rows with the student's own id on them;
--   * rows reached through a purchase or the Apple ID, without the ones in the
--     first half. `union`, not `union all`: two purchases, or a purchase and
--     the Apple ID, can lead to the same row, and it still counts once.
--     `is distinct from`, not `<>`: a deleted account's rows have no owner, and
--     they are the reason the links exist.
--
-- With no student given, or no window, there are no rows, as before.

create function private.student_ai_usage(
  p_uid uuid,
  p_since interval
) returns table (
  kind                   text,
  attempt_state          text,
  created_at             timestamptz,
  reserved_cost_microusd integer,
  actual_cost_microusd   integer
)
language sql
stable
security definer
set search_path = ''
as $$
  select u.kind, u.attempt_state, u.created_at,
         u.reserved_cost_microusd, u.actual_cost_microusd
    from public.ai_usage u
   where u.user_id = p_uid
     and u.created_at > now() - p_since
  union all
  select u.kind, u.attempt_state, u.created_at,
         u.reserved_cost_microusd, u.actual_cost_microusd
    from (
      select l.usage_id
        from public.subscription_transactions s
        join private.ai_usage_purchases l
          on l.original_transaction_id = s.original_transaction_id
       where s.user_id = p_uid
      union
      select a.usage_id
        from private.ai_usage_apple_ids a
       where a.apple_hash = (select private.apple_id_hash(p_uid))
    ) linked
    join public.ai_usage u on u.id = linked.usage_id
   where u.user_id is distinct from p_uid
     and u.created_at > now() - p_since;
$$;

comment on function private.student_ai_usage(uuid, interval) is
  'Every AI usage row that counts for one student, each once: their own, those tied to a purchase they hold, and those of a deleted account with the same Apple ID. Only the counting functions call it.';

revoke all on function private.student_ai_usage(uuid, interval)
  from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. The four counts, on top of it.
--
-- As 20261126120000 left them, except where the rows come from.

create or replace function private.ai_account_cost(
  p_uid uuid,
  p_since interval
) returns bigint
language sql
stable
security definer
set search_path = ''
as $$
  -- A terminal call with provider usage pays its measured, server-priced cost.
  -- Anything unfinished or unknown keeps the conservative reservation. A
  -- crashed isolate therefore cannot turn an Anthropic call into free budget.
  select coalesce(sum(
    case
      when u.attempt_state = 'reserved' then u.reserved_cost_microusd
      when u.actual_cost_microusd is not null then u.actual_cost_microusd
      else u.reserved_cost_microusd
    end
  ), 0)::bigint
  from private.student_ai_usage(p_uid, p_since) u;
$$;

revoke all on function private.ai_account_cost(uuid, interval)
  from public, anon, authenticated;

create or replace function private.ai_attempt_count(
  p_uid uuid,
  p_kind text,
  p_since interval
) returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::integer
    from private.student_ai_usage(p_uid, p_since) u
   where u.kind = p_kind;
$$;

revoke all on function private.ai_attempt_count(uuid, text, interval)
  from public, anon, authenticated;

create or replace function public.ai_spend_count(
  p_uid uuid,
  p_kind text,
  p_since interval
) returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::integer
    from private.student_ai_usage(p_uid, p_since) u
   where u.kind = p_kind
     and (
          u.attempt_state = 'completed'
       or (u.attempt_state = 'reserved'
           and u.created_at > now() - interval '15 minutes')
     );
$$;

comment on function public.ai_spend_count(uuid, text, interval) is
  'Successful results plus genuinely in-flight reservations, including those of a deleted account with the same Apple ID. Failed attempts do not consume a purchased allowance.';

revoke all on function public.ai_spend_count(uuid, text, interval)
  from public, anon, authenticated;

create or replace function public.ai_window_resets_at(
  p_uid uuid,
  p_kind text,
  p_since interval
) returns timestamptz
language sql
stable
security definer
set search_path = ''
as $$
  select min(u.created_at) + p_since
    from private.student_ai_usage(p_uid, p_since) u
   where u.kind = p_kind
     and (
          u.attempt_state = 'completed'
       or (u.attempt_state = 'reserved'
           and u.created_at > now() - interval '15 minutes')
     );
$$;

revoke all on function public.ai_window_resets_at(uuid, text, interval)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. The gradings made with one rubric.
--
-- Deleting a rubric keeps its gradings and clears `rubric_id` on them, so
-- Postgres has to find them. Only gradings that have a rubric are in the index.

create index gradings_rubric_idx on public.gradings (rubric_id)
  where rubric_id is not null;

commit;
