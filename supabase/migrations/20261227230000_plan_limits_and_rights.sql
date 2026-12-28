-- 20261227230000_plan_limits_and_rights
--
-- Three small rules about plans and their limits, and rights nothing uses.
--
--   1. A test purchase keeps a plan for a day at a time.
--   2. When a purchase moves to another account, the account it leaves keeps
--      its own usage history. The account that receives it already counts that
--      usage through the purchase, so nothing it counts changes.
--   3. Every private table has row-level security, like every public one.
--   4. Rights that neither the app nor the functions use are taken back.

begin;

-- ---------------------------------------------------------------------------
-- 1. A test purchase keeps a plan for a day at a time.
--
-- Apple's test subscriptions renew every few minutes in the sandbox and every
-- day in TestFlight, trials included, and each renewal brings its own date. So
-- for a purchase that is really being tested this changes nothing, and any other
-- ends at most 25 hours after the last event that reported its state. A purchase
-- with no end date still grants nothing. Real purchases keep the date the store
-- gave them.

create or replace function public.apply_verified_subscription_state(
  p_original_transaction_id text, p_user_id uuid, p_latest_transaction_id text,
  p_product_id text, p_environment text, p_purchase_date timestamptz,
  p_expires_at timestamptz, p_revoked_at timestamptz, p_event_id text,
  p_event_at timestamptz, p_store text, p_app_id text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_store is null or p_app_id is null then return 'invalid'; end if;
  if p_environment = 'Sandbox' and p_expires_at is not null then
    p_expires_at := least(p_expires_at, p_event_at + interval '25 hours');
  end if;
  return private.apply_subscription_event(
    p_original_transaction_id, p_user_id, p_latest_transaction_id, p_product_id,
    p_environment, p_purchase_date, p_expires_at, p_revoked_at, p_event_id,
    p_event_at, p_store, p_app_id);
end;
$$;

revoke all on function public.apply_verified_subscription_state(
  text, uuid, text, text, text, timestamptz, timestamptz, timestamptz, text,
  timestamptz, text, text) from public, anon, authenticated;
grant execute on function public.apply_verified_subscription_state(
  text, uuid, text, text, text, timestamptz, timestamptz, timestamptz, text,
  timestamptz, text, text) to service_role;

-- ---------------------------------------------------------------------------
-- 2. Both accounts count what a moved purchase was used for.
--
-- As 20260925170000 left it, without the step that handed the giving account's
-- last 30 days of usage to the receiving one. Just before the owner changes,
-- the trigger `purchase_usage_before` ties that usage to the purchase, and
-- every count includes usage tied to a purchase the account holds.

create or replace function private.reconcile_subscription_ownership(p_original_id text)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.subscription_transactions%rowtype;
  e private.subscription_transfers%rowtype;
  v_owner uuid;
  v_materialized uuid;
  v_path uuid[];
  v_at timestamptz;
  v_user uuid;
begin
  select * into s from public.subscription_transactions where original_transaction_id=p_original_id;
  if not found then return 0; end if;
  if s.ownership_origin_user_id is null then
    if s.user_id is null then return 0; end if;
    s.ownership_origin_user_id := s.user_id;
    s.ownership_origin_at := coalesce(s.last_event_at,s.created_at);
    update public.subscription_transactions set ownership_origin_user_id=s.user_id,
      ownership_origin_at=s.ownership_origin_at where original_transaction_id=p_original_id;
  end if;
  v_owner := s.ownership_origin_user_id;
  v_path := array[v_owner];
  v_at := s.ownership_origin_at;
  for e in select * from private.subscription_transfers
    where event_at >= s.ownership_origin_at order by event_at,event_id
  loop
    if v_owner=any(e.source_ids)
      and (e.allowed_app_ids is null or (s.verified_app_id=any(e.allowed_app_ids) and s.verified_store in ('APP_STORE','MAC_APP_STORE')))
      and (e.app_id is null or e.app_id=s.verified_app_id)
      and (e.store is null or e.store=s.verified_store)
      and (e.environment is null or e.environment=s.environment) then
      v_owner := e.destination_id;
      v_at := e.event_at;
      v_path := array_append(v_path,v_owner);
    end if;
  end loop;
  -- NOWAIT yields to explicit deletion and permits webhook retry, avoiding a
  -- lock inversion with the auth cascade while preserving every live owner.
  perform 1 from auth.users where id in (s.user_id,v_owner) order by id for key share nowait;
  select id into v_materialized from auth.users where id=v_owner;
  if s.user_id is distinct from v_materialized then
    for v_user in select distinct u from unnest(array[s.user_id,v_materialized]) u where u is not null order by u loop
      perform pg_advisory_xact_lock(hashtextextended('albus:subscription-owner:'||v_user::text,0));
    end loop;
    update public.subscription_transactions set user_id=v_materialized,updated_at=now()
      where original_transaction_id=p_original_id;
    -- Neither account starts an AI call until its plan is settled below.
    if s.user_id is not null and v_materialized is not null then
      perform pg_advisory_xact_lock(hashtextextended('albus:ai_usage:global',0));
      for v_user in select distinct u from unnest(array[s.user_id,v_materialized]) u order by u loop
        perform pg_advisory_xact_lock(hashtextextended('albus:ai_usage:'||v_user::text,0));
      end loop;
    end if;
    perform private.recompute_entitlement(s.user_id);
    perform private.recompute_entitlement(v_materialized);
  end if;
  update public.subscription_transactions set ownership_path=v_path,ownership_event_at=v_at
    where original_transaction_id=p_original_id;
  return case when s.user_id is distinct from v_materialized then 1 else 0 end;
end;
$$;

revoke all on function private.reconcile_subscription_ownership(text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Row-level security on the last three private tables.
--
-- No client can enter this schema at all, and the functions that read these
-- tables run as their owner, which row-level security does not apply to. With
-- it on everywhere, one rule covers every table there is.

alter table private.ai_model_prices  enable row level security;
alter table private.ai_tier_budgets  enable row level security;
alter table private.api_rate_windows enable row level security;

-- ---------------------------------------------------------------------------
-- 4. Rights nothing uses.
--
-- The app has not written to a profile since the curriculum layer went, and
-- the Edge Functions read `plans` and record usage through
-- `check_and_record_ai_usage` and `finalize_ai_usage`, which run as the owner.

revoke insert, update on public.profiles from authenticated;
revoke insert, update, delete, truncate on public.plans, public.ai_usage from service_role;

commit;
