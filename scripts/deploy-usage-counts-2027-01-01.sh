#!/usr/bin/env bash
# Felipe-run: puts the "counting one student's AI use reads only that
# student's" PR on the Albus project (1 Jan 2027). Run it only after that PR is
# merged, and before any other database change is.
# Preview: DRY_RUN=1 bash scripts/deploy-usage-counts-2027-01-01.sh
# Apply:   DRY_RUN=0 bash scripts/deploy-usage-counts-2027-01-01.sh
#
# To count one student's AI use, the database read every student's. Migration
# 20261231200000 adds one function that finds a student's rows by index,
# private.student_ai_usage, and makes the four counting functions use it. They
# give the same answers, and keep their names, their owner and who may call them.
#
# Only the database changes, and in it only those five functions: no table, no
# row, no setting. No Edge Function is deployed and no secret is set.
#
# Before anything, it checks that GitHub's main holds exactly what was
# reviewed, that the project lacks this one database change and no other, and
# that the code of the four functions is, to the letter, what this change was
# written against. After, one read-only query checks that all five are as
# reviewed, that counting works, and that nobody else can call them.
#
# It asks for the albus-setup access token (typing is hidden) instead of using
# the login saved on this Mac, which belongs to the OLD project, and refuses the
# old project. It needs Supabase CLI 2.117 or a later 2.x.
#
# Safe to run again: once the change is applied, it only checks.
# The way back is scripts/undo-usage-counts-2027-01-01.sql, which says how.
set -euo pipefail
REF=yqhzmgikkawxjzvdjvsf
OLD_REF=ssvehwhblgqtvqkfbkbj
CHANGE=20261231200000
# Every migration file's name and contents on main, as reviewed.
MIGRATIONS_DIGEST=9242306c409b42107a0198e1b65aac60a489072eec1aad570a404b8e31873bb9
DRY_RUN=${DRY_RUN:-1}
case "$DRY_RUN" in 0|1) ;; *) echo 'DRY_RUN must be 0 or 1'; exit 1;; esac
stop() { echo "STOPPED: $*; no later step ran." >&2; exit 1; }
TTY=${ALBUS_TTY:-/dev/tty}   # the tests point this at /dev/null; nothing else sets it
[ "$REF" != "$OLD_REF" ] || stop 'that is the old project, which this script must never touch'
for tool in git supabase python3 comm; do command -v "$tool" >/dev/null || stop "missing $tool"; done
# Only this run's token may steer the CLI. Any other SUPABASE_* setting left in
# the shell is dropped: SUPABASE_PROJECT_ID, for one, wins over the linked project.
for name in $(env | sed -n 's/^\(SUPABASE_[A-Za-z0-9_]*\)=.*/\1/p'); do
  [ "$name" = SUPABASE_ACCESS_TOKEN ] || unset "$name"
done
CLI_VERSION=$(supabase --version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
IFS=. read -r cli_major cli_minor _ <<<"${CLI_VERSION:-0.0.0}"
[ "$cli_major" -eq 2 ] && [ "$cli_minor" -ge 117 ] \
  || stop "the Supabase tool here is version ${CLI_VERSION:-unknown}, and this was tested with 2.117 and later 2.x versions; tell Claude"

if [ -z "${SUPABASE_ACCESS_TOKEN:-}" ]; then
  read -r -s -p 'Paste the albus-setup access token (typing is hidden), then press Enter: ' SUPABASE_ACCESS_TOKEN <"$TTY" \
    || stop 'could not ask for the access token; run this in a Terminal tab'
  echo
fi
[[ "$SUPABASE_ACCESS_TOKEN" =~ ^sbp_([a-z][a-z0-9]{0,7}_)?[a-f0-9]{40}$ ]] \
  || stop 'that does not look like a Supabase access token (sbp_ and 40 more letters and digits); if you pasted it twice, run this again and paste it once'
export SUPABASE_ACCESS_TOKEN

STAGE=$(mktemp -d "${TMPDIR:-/tmp}/albus-usage-counts.XXXXXX")
trap 'rm -rf "${STAGE:?}"' EXIT
if [ "$DRY_RUN" = 1 ] && [ -n "${ALBUS_SOURCE:-}" ]; then
  echo 'Previewing supplied candidate source; this does not establish that it is merged.'
  mkdir -p "$STAGE/repo"
  cp -R "$ALBUS_SOURCE/supabase" "$STAGE/repo/supabase"
  rm -rf "${STAGE:?}/repo/supabase/.temp"
else
  echo 'Reading a fresh copy of GitHub main.'
  git clone --quiet --depth 1 --branch main https://github.com/fgutort8-droid/albus.git "$STAGE/repo"
fi
cd "$STAGE/repo"
ACTUAL=$(python3 - <<'PY'
from pathlib import Path
import hashlib
h=hashlib.sha256()
for p in sorted(Path('supabase/migrations').glob('*.sql')): h.update(p.name.encode()+b'\0'+p.read_bytes()+b'\0')
print(h.hexdigest())
PY
)
[ "$ACTUAL" = "$MIGRATIONS_DIGEST" ] \
  || stop 'the database changes on main differ from what was reviewed; has the PR been merged? If it has, another database change came after it: ask Claude for a new script'
echo "Verified database changes SHA-256: $MIGRATIONS_DIGEST"

supabase link --project-ref "$REF" </dev/null >/dev/null \
  || stop 'this access token cannot reach the new project; make it in the account that owns the project'
[ "$(cat supabase/.temp/project-ref)" = "$REF" ] || stop 'unexpected project reference'
echo "Linked to the new project $REF."

lines() { tr ' ' '\n' <<<"$1" | sed '/^$/d' | sort; }
# Sets PENDING. Stops unless the list names exactly the files on main, the
# project holds nothing else, and nothing but this one change is missing: an
# unreadable list must never look like "nothing pending".
compare() {
  local parsed files local_list remote_list remote_only
  supabase migration list --linked --output-format json > "$STAGE/migrations.json" </dev/null \
    || stop 'could not read migration history'
  parsed=$(python3 - "$STAGE/migrations.json" <<'PY'
import json,sys
rows=None
for line in open(sys.argv[1]):
 try: d=json.loads(line)
 except ValueError: continue
 if isinstance(d,dict) and isinstance(d.get('migrations'),list): rows=d['migrations']
if rows is None or not all(isinstance(r,dict) for r in rows): sys.exit(1)
for side in ('local','remote'):
 print(' '.join(v for v in (r.get(side) for r in rows) if isinstance(v,str) and v.isdigit()))
PY
) || stop 'could not read the migration list; stopping rather than guessing'
  local_list=$(lines "$(sed -n 1p <<<"$parsed")" | xargs)
  remote_list=$(lines "$(sed -n 2p <<<"$parsed")" | xargs)
  files=$(for f in supabase/migrations/*.sql; do v=$(basename "$f"); echo "${v%%_*}"; done | sort | xargs)
  [ -n "$local_list" ] && [ "$local_list" = "$files" ] \
    || stop 'could not read the migration list, or it does not match main; stopping rather than guessing'
  remote_only=$(comm -13 <(lines "$local_list") <(lines "$remote_list") | xargs)
  [ -z "$remote_only" ] || stop "the project has database changes main does not: $remote_only"
  PENDING=$(comm -23 <(lines "$local_list") <(lines "$remote_list") | xargs)
  [ -z "$PENDING" ] || [ "$PENDING" = "$CHANGE" ] \
    || stop "the project is missing other database changes too ($PENDING); this script applies only $CHANGE"
}

# Reads, never writes. One plain select: Supabase CLI 2.122 sends the file as a
# single prepared statement, which refuses several. Each function's code is
# compared by its MD5, comments included, with the file it came from: the old
# ones with 20261126120000, the new ones with this change. The last line counts
# for a student who doesn't exist, which runs all of it and reads no one's use.
cat > "$STAGE/state.sql" <<'SQL'
select
 to_regprocedure('private.student_ai_usage(uuid,interval)') is not null as reader_present,
 (select count(*) from (values
   ('private.ai_account_cost(uuid,interval)','d229955cdac2ed8c0b85af526744a430'),
   ('private.ai_attempt_count(uuid,text,interval)','0c48d19f44c9a9802ed5066996d7e478'),
   ('public.ai_spend_count(uuid,text,interval)','36e6dabb726e15a54749aaa43d4abf85'),
   ('public.ai_window_resets_at(uuid,text,interval)','3d60b8aa7f322b7c86a48c0aa8a51314')
  ) old(name,code) join pg_proc p on p.oid=to_regprocedure(old.name) and md5(p.prosrc)=old.code) = 4 as counts_as_before,
 (select count(*) from (values
   ('private.student_ai_usage(uuid,interval)','99b2156f1a2be16682e4895808629462'),
   ('private.ai_account_cost(uuid,interval)','71647af5c806c412e80a9409a9ff86d2'),
   ('private.ai_attempt_count(uuid,text,interval)','7dfeabbd4febb0bfad99ec25f972cdc7'),
   ('public.ai_spend_count(uuid,text,interval)','d3b783541db4b6558d1f79b539ad4184'),
   ('public.ai_window_resets_at(uuid,text,interval)','d0378fc87abeca6562136bf5be04f616')
  ) new(name,code) join pg_proc p on p.oid=to_regprocedure(new.name) and md5(p.prosrc)=new.code) = 5 as counts_as_reviewed,
 (select bool_and(pg_get_userbyid(p.proowner)='postgres' and p.prosecdef and p.provolatile='s'
                  and p.proconfig is not distinct from array['search_path=""'])
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname||'.'||p.proname in ('private.student_ai_usage','private.ai_account_cost',
         'private.ai_attempt_count','public.ai_spend_count','public.ai_window_resets_at')) as settings_kept,
 has_function_privilege('service_role','public.ai_spend_count(uuid,text,interval)','execute')
   and has_function_privilege('service_role','public.ai_window_resets_at(uuid,text,interval)','execute') as server_can_count,
 (select bool_or(has_function_privilege('anon',p.oid,'execute')
                 or has_function_privilege('authenticated',p.oid,'execute')
                 or (n.nspname='private' and has_function_privilege('service_role',p.oid,'execute')))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname||'.'||p.proname in ('private.student_ai_usage','private.ai_account_cost',
         'private.ai_attempt_count','public.ai_spend_count','public.ai_window_resets_at')) as others_can_reach,
 private.ai_account_cost('00000000-0000-0000-0000-000000000000','30 days')=0
   and private.ai_attempt_count('00000000-0000-0000-0000-000000000000','breakdown','30 days')=0
   and public.ai_spend_count('00000000-0000-0000-0000-000000000000','breakdown','30 days')=0
   and public.ai_window_resets_at('00000000-0000-0000-0000-000000000000','breakdown','30 days') is null as counting_works;
SQL
# Sets STATE to "reader_present=… … counting_works=…", or stops with the
# reason given.
read_state() {
  supabase db query --linked --file "$STAGE/state.sql" --output json > "$STAGE/state.json" </dev/null \
    || stop "$1"
  STATE=$(python3 - "$STAGE/state.json" <<'PY'
import json,sys
j=json.load(open(sys.argv[1])); r=j.get('rows') if isinstance(j,dict) else j
keys=('reader_present','counts_as_before','counts_as_reviewed','settings_kept','server_can_count','others_can_reach','counting_works')
if not (isinstance(r,list) and len(r)==1 and isinstance(r[0],dict) and set(r[0])==set(keys)
        and all(type(r[0][k]) is bool for k in keys)): sys.exit(1)
print(' '.join(k+'='+str(r[0][k]).lower() for k in keys))
PY
) || stop "$1"
}
BEFORE_STATE='reader_present=false counts_as_before=true counts_as_reviewed=false settings_kept=true server_can_count=true others_can_reach=false counting_works=true'
AFTER_STATE='reader_present=true counts_as_before=false counts_as_reviewed=true settings_kept=true server_can_count=true others_can_reach=false counting_works=true'

compare
read_state 'could not read the database'
echo "Now: $STATE"
if [ -z "$PENDING" ]; then
  [ "$STATE" = "$AFTER_STATE" ] || stop "the change $CHANGE is recorded as applied, but the database is not as reviewed; tell Claude"
  echo "The change $CHANGE is already applied."
else
  # The change and its line in the project's list are saved one after the other,
  # so a connection lost between them leaves this. Applying it again would fail.
  [ "$STATE" != "$AFTER_STATE" ] \
    || stop "the change $CHANGE is in the database and works, but the project's list does not show it; only the list needs correcting, so don't undo anything; tell Claude"
  [ "$STATE" = "$BEFORE_STATE" ] || stop 'the database is not what this change was written against; tell Claude'
  echo "Pending: $CHANGE (counting one student's AI use reads only that student's)."
fi

if [ "$DRY_RUN" = 1 ]; then
  [ -z "$PENDING" ] || echo "[dry run] would apply $CHANGE, then check the database with a read-only query"
  echo 'DRY RUN FINISHED: nothing was changed.'
  exit 0
fi

if [ -n "$PENDING" ]; then
  supabase db push --yes </dev/null \
    || stop 'Supabase reported an error applying the change; run the preview to see what is there now, then tell Claude'
  compare
  [ -z "$PENDING" ] || stop 'the change is still pending after the push; tell Claude'
  echo "Applied $CHANGE."
fi
read_state 'the change is applied, but the check could not run; tell Claude'
echo "After: $STATE"
[ "$STATE" = "$AFTER_STATE" ] || stop 'the change is applied, but the database is not as reviewed; tell Claude'
echo "DONE: counting one student's AI use now reads only that student's. Nothing else changed."
echo 'Next: bash ~/Developer/albus-checkup/check-live-server.sh'
