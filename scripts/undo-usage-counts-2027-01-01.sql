-- The way back from 20261231200000_usage_counts_by_index, should its counts
-- turn out wrong or slow after scripts/deploy-usage-counts-2027-01-01.sh.
--
-- It puts the four counting functions back as 20261126120000 wrote them, word
-- for word, and removes the function they used. All of it or nothing: one
-- transaction, and it locks and changes no table.
--
-- To use it: paste all of this into the SQL editor of the Albus project in
-- Supabase and press Run. Then tell Claude: the project's list of changes still
-- names 20261231200000, so main needs a new migration that does the same, and
-- until then the deploy script stops with "not as reviewed".

begin;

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
  from public.ai_usage u
  where (u.user_id = p_uid or exists (
       select 1 from private.ai_usage_purchases l
       join public.subscription_transactions s on s.original_transaction_id=l.original_transaction_id
       where l.usage_id=u.id and s.user_id=p_uid) or exists (
       select 1 from private.ai_usage_apple_ids a
       where a.usage_id=u.id and a.apple_hash=(select private.apple_id_hash(p_uid))))
    and u.created_at > now() - p_since;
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
    from public.ai_usage u
   where (u.user_id = p_uid or exists (
       select 1 from private.ai_usage_purchases l
       join public.subscription_transactions s on s.original_transaction_id=l.original_transaction_id
       where l.usage_id=u.id and s.user_id=p_uid) or exists (
       select 1 from private.ai_usage_apple_ids a
       where a.usage_id=u.id and a.apple_hash=(select private.apple_id_hash(p_uid))))
     and u.kind = p_kind
     and u.created_at > now() - p_since;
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
    from public.ai_usage u
   where (u.user_id = p_uid or exists (
       select 1 from private.ai_usage_purchases l
       join public.subscription_transactions s on s.original_transaction_id=l.original_transaction_id
       where l.usage_id=u.id and s.user_id=p_uid) or exists (
       select 1 from private.ai_usage_apple_ids a
       where a.usage_id=u.id and a.apple_hash=(select private.apple_id_hash(p_uid))))
     and u.kind = p_kind
     and u.created_at > now() - p_since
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
    from public.ai_usage u
   where (u.user_id = p_uid or exists (
       select 1 from private.ai_usage_purchases l
       join public.subscription_transactions s on s.original_transaction_id=l.original_transaction_id
       where l.usage_id=u.id and s.user_id=p_uid) or exists (
       select 1 from private.ai_usage_apple_ids a
       where a.usage_id=u.id and a.apple_hash=(select private.apple_id_hash(p_uid))))
     and u.kind = p_kind
     and u.created_at > now() - p_since
     and (
          u.attempt_state = 'completed'
       or (u.attempt_state = 'reserved'
           and u.created_at > now() - interval '15 minutes')
     );
$$;

revoke all on function public.ai_window_resets_at(uuid, text, interval)
  from public, anon, authenticated;

drop function private.student_ai_usage(uuid, interval);

commit;
