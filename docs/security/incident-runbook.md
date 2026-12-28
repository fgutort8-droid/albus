# If something goes wrong

What to do when a key leaks, the AI bill climbs, or someone reaches data they
should not. Written for the owner. Work from the top: stop the harm, change the
key, find out what happened, then tell people.

## 1. Stop the harm

**Stop all AI spending.** Supabase → SQL Editor:

```sql
insert into public.app_config (key, int_value) values ('ai_emergency_stop', 1)
on conflict (key) do update set int_value = 1, updated_at = now()
returning key, int_value;
```

One row showing `1` means it is on, and no new call is let in. Calls let in
before that still run and are still billed. Albus waits at most 140 seconds for
each answer, but Anthropic may finish, and charge for, one it had begun.
Students keep the plans their phone makes, and marking says Albus is at capacity.
Run it again with `0` in both places to undo it.

**If the Anthropic key itself leaked, that is not enough**, because whoever has
it does not go through our server. Delete the key at
platform.claude.com/settings/keys, then give the server a new one (below).

**Stop new accounts.** Supabase → Authentication → Sign In / Providers → switch
"Allow new users to sign up" off. Students who already have an account are not
affected.

**Take one function down.** Supabase → Edge Functions → the function → Delete.
It stays gone until it is deployed again.

Leave RevenueCat's webhook on. While it is off, purchases are not reported at
all; while our server is down, RevenueCat keeps trying for about 80 minutes, and
after that each failed event can be sent again from the webhook's page.

## 2. Change the key

The server reads a new secret at once. No deploy is needed. The secrets are in
Supabase → Edge Functions → Secrets.

| Key | Make the new one | Save it as | Take care |
|---|---|---|---|
| Anthropic | platform.claude.com/settings/keys → Create Key | `ANTHROPIC_API_KEY` | Delete the old key afterwards. |
| RevenueCat webhook | RevenueCat → Integrations → Webhooks: a new Authorization value, and "Rotate secret" | `REVENUECAT_WEBHOOK_SECRET`, `REVENUECAT_WEBHOOK_SIGNING_SECRET` | The old signing secret stops at once, so save the new one straight away, then send any failed event again. |
| Sign in with Apple (`.p8`) | developer.apple.com → Keys | `bash scripts/set-apple-secrets.sh <the .p8 file>` | Make the new key before revoking the old one. Signing in does not depend on it; stopping Sign in with Apple at deletion does. |
| Supabase secret key | Supabase → Project Settings → API Keys | `ALBUS_SUPABASE_SECRET_KEY` | Save this **before** deleting the old key, and wait until the function logs say `override`. The functions look for a key named `default`, and deleting that one first stops them all. |
| Supabase access token | Supabase → Account → Access Tokens | nowhere | Delete any you do not recognise. |

Never send a `.env` file to the live server: a placeholder in it would replace a
real key.

## 3. Find out what happened

Do this before deleting anything. Supabase → SQL Editor:

```sql
-- AI calls and cost, hour by hour
select date_trunc('hour', created_at) as hour, kind, count(*) as calls, count(distinct user_id) as accounts,
       round(sum(coalesce(actual_cost_microusd, reserved_cost_microusd)) / 1e6, 2) as dollars
  from public.ai_usage where created_at > now() - interval '2 days' group by 1, 2 order by 1 desc;

-- what the server refused
select kind, severity, detail->>'code' as code, count(*)
  from public.security_events where at > now() - interval '2 days' group by 1, 2, 3 order by 4 desc;

-- plans, payments or limits changed by anything other than a payment event
select occurred_at, actor, action, reason, changes
  from private.financial_audit where reason not in ('verified_provider_event', 'baseline_free_entitlement')
 order by occurred_at desc limit 50;
```

Then read the function logs in Supabase, Anthropic's usage page, and
github.com/settings/security-log. A stuck payment is covered in
[the payment runbook](financial-security-runbook.md).

## 4. Tell people

If anyone's personal data was seen, changed or lost by someone who should not
have been able to:

- **The data protection authority**, within 72 hours of knowing about it, unless
  it is unlikely to put anyone at risk. In Spain that is the AEPD, through its
  Sede Electrónica, which needs a digital certificate or Cl@ve. A first notice
  can be completed later. The one who files is the controller: the seller named
  on the App Store page.
- **The students**, without delay, if the risk to them is high.

> On [date] we found that [what happened]. It affected [which data]. It did not
> affect [which data]. We have [what we did]. You should [what to do, or
> nothing]. Questions: fgutort8@gmail.com.

Keep a note of what happened, when it was noticed, and what was done, even if
nobody has to be told.
