#!/usr/bin/env bash
# Felipe-run: puts the server side of the release PR on the Albus project
# (27 Dec 2026). Run it only after that PR is merged.
# Preview: DRY_RUN=1 bash scripts/deploy-release-2026-12-27.sh
# Apply:   DRY_RUN=0 bash scripts/deploy-release-2026-12-27.sh
#
# Two things, in this order:
#
#   1. One database change, 20261227230000: a test purchase keeps a plan for a
#      day at a time, an account keeps its own usage history when a purchase
#      moves to another account, every private table has row-level security,
#      and rights that nothing uses are taken back.
#   2. Two functions from main, breakdown (plans) and grade (marking), each
#      with the lock file that fixes the versions of the packages in it.
#
# Neither needs the other, so the apps already installed keep working before,
# between and after them. No secret and no setting is changed.
#
# Before anything, it checks that GitHub's main holds exactly what was
# reviewed, that the project lacks this one database change and no other, that
# both functions are live, and that it can ask them and read what is inside.
# After the database change, it checks with one read-only query that every piece
# of it is in place. Then it updates one function at a time: grade is not touched
# until breakdown has its sign-in check on, refuses a request with no sign-in,
# answers from the version just deployed, and holds the package versions in the
# lock file. If its version doesn't answer or holds other packages, Supabase
# builds it again, once. Then grade has to pass the same checks.
#
# It asks for the albus-setup access token (typing is hidden) instead of using
# the login saved on this Mac, which belongs to the OLD project, and refuses the
# old project. It needs Supabase CLI 2.117 or a later 2.x, and deno.
#
# Safe to run again, also after it stopped halfway: the database change is made
# once, and every run sends both functions, makes all the checks above, and
# replaces a version that doesn't pass them.
set -euo pipefail
REF=yqhzmgikkawxjzvdjvsf
OLD_REF=ssvehwhblgqtvqkfbkbj
URL="https://$REF.supabase.co"
CHANGE=20261227230000
FUNCTIONS='breakdown grade'
# Every migration file's name and contents on main, as reviewed.
MIGRATIONS_DIGEST=1b9184f9d13ba142525633b7ef826402762615fc4d603bf24ac945cee89b0fef
# config.toml and every function source file on main, as reviewed.
SOURCE_DIGEST=418ccc6304691e718ca3879a88d88d1f6b3588e1068f7741313e444c7a4d2864
DRY_RUN=${DRY_RUN:-1}
case "$DRY_RUN" in 0|1) ;; *) echo 'DRY_RUN must be 0 or 1'; exit 1;; esac
stop() { echo "STOPPED: $*; no later step ran." >&2; exit 1; }
TTY=${ALBUS_TTY:-/dev/tty}   # the tests point this at /dev/null; nothing else sets it
[ "$REF" != "$OLD_REF" ] || stop 'that is the old project, which this script must never touch'
for tool in git supabase python3 comm curl deno; do command -v "$tool" >/dev/null || stop "missing $tool"; done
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

STAGE=$(mktemp -d "${TMPDIR:-/tmp}/albus-release.XXXXXX")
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
root=Path('supabase')
h=hashlib.sha256()
for p in sorted((root/'migrations').glob('*.sql')): h.update(p.name.encode()+b'\0'+p.read_bytes()+b'\0')
print(h.hexdigest())
h=hashlib.sha256()
paths=sorted([root/'config.toml', *[p for p in (root/'functions').rglob('*')
    if p.is_file() and '_tests' not in p.parts and p.suffix in ('.ts','.json','.lock')]])
for p in paths: h.update(str(p.relative_to(root)).encode()+b'\0'+p.read_bytes()+b'\0')
print(h.hexdigest())
PY
)
[ "$(sed -n 1p <<<"$ACTUAL")" = "$MIGRATIONS_DIGEST" ] \
  || stop 'the database changes on main differ from what was reviewed; has the release PR been merged? If it has, ask Claude for a new script'
[ "$(sed -n 2p <<<"$ACTUAL")" = "$SOURCE_DIGEST" ] \
  || stop 'the function source on main differs from what was reviewed; has the release PR been merged? If it has, ask Claude for a new script'
echo "Verified database changes SHA-256: $MIGRATIONS_DIGEST"
echo "Verified function source SHA-256: $SOURCE_DIGEST"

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
# single prepared statement, which refuses several. The first four are false
# before the change and true after it; the last two never change.
cat > "$STAGE/state.sql" <<'SQL'
select
 position('25 hours' in pg_get_functiondef('public.apply_verified_subscription_state(text,uuid,text,text,text,timestamptz,timestamptz,timestamptz,text,timestamptz,text,text)'::regprocedure)) > 0 as test_plans_end,
 position('public.ai_usage' in pg_get_functiondef('private.reconcile_subscription_ownership(text)'::regprocedure)) = 0 as history_stays,
 not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
            where n.nspname in ('public','private') and c.relkind in ('r','p') and not c.relrowsecurity) as tables_locked,
 not (has_any_column_privilege('authenticated','public.profiles','insert,update')
   or has_any_column_privilege('service_role','public.plans','insert,update')
   or has_any_column_privilege('service_role','public.ai_usage','insert,update')
   or has_table_privilege('service_role','public.plans','delete,truncate')
   or has_table_privilege('service_role','public.ai_usage','delete,truncate')) as spare_rights_gone,
 has_function_privilege('service_role','public.apply_verified_subscription_state(text,uuid,text,text,text,timestamptz,timestamptz,timestamptz,text,timestamptz,text,text)','execute')
   and has_function_privilege('service_role','public.check_and_record_ai_usage(uuid,text,text)','execute')
   and has_table_privilege('service_role','public.plans','select')
   and has_table_privilege('authenticated','public.profiles','select') as app_can_work,
 has_function_privilege('authenticated','public.apply_verified_subscription_state(text,uuid,text,text,text,timestamptz,timestamptz,timestamptz,text,timestamptz,text,text)','execute')
   or has_function_privilege('anon','public.apply_verified_subscription_state(text,uuid,text,text,text,timestamptz,timestamptz,timestamptz,text,timestamptz,text,text)','execute')
   or has_function_privilege('authenticated','private.reconcile_subscription_ownership(text)','execute')
   or has_function_privilege('anon','private.reconcile_subscription_ownership(text)','execute') as students_can_reach;
SQL
# Sets STATE to "test_plans_end=… … students_can_reach=…", or stops with the
# reason given.
read_state() {
  supabase db query --linked --file "$STAGE/state.sql" --output json > "$STAGE/state.json" </dev/null \
    || stop "$1"
  STATE=$(python3 - "$STAGE/state.json" <<'PY'
import json,sys
j=json.load(open(sys.argv[1])); r=j.get('rows') if isinstance(j,dict) else j
keys=('test_plans_end','history_stays','tables_locked','spare_rights_gone','app_can_work','students_can_reach')
if not (isinstance(r,list) and len(r)==1 and isinstance(r[0],dict) and set(r[0])==set(keys)
        and all(type(r[0][k]) is bool for k in keys)): sys.exit(1)
print(' '.join(k+'='+str(r[0][k]).lower() for k in keys))
PY
) || stop "$1"
}
BEFORE_STATE='test_plans_end=false history_stays=false tables_locked=false spare_rights_gone=false app_can_work=true students_can_reach=false'
AFTER_STATE='test_plans_end=true history_stays=true tables_locked=true spare_rights_gone=true app_can_work=true students_can_reach=false'

# Sets LISTED to the version of a function that Supabase lists as deployed.
# Before its deploy a function only has to be there, because the deploy also
# turns the gateway's sign-in check on; after it, that check has to be on.
live_version() { # before|after, function
  supabase functions list --project-ref "$REF" --output json > "$STAGE/functions.json" </dev/null \
    || stop 'could not read the live functions; tell Claude'
  LISTED=$(python3 - "$STAGE/functions.json" "$@" <<'PY'
import json,sys
when,name=sys.argv[2:]
rows=json.load(open(sys.argv[1])) or []
rows=rows.get('functions',rows.get('rows',[])) if isinstance(rows,dict) else rows
if not isinstance(rows,list) or not all(isinstance(r,dict) for r in rows): sys.exit('could not read the list of live functions')
m=[r for r in rows if r.get('slug',r.get('name'))==name]
if len(m)!=1 or type(m[0].get('version')) is not int: sys.exit(name+' is not live on the project; this script only updates it')
if when=='after' and (m[0].get('verify_jwt') is not True or m[0].get('status','ACTIVE')!='ACTIVE'):
 sys.exit(name+' is not live with its sign-in check on')
print(m[0]['version'],'on' if m[0].get('verify_jwt') is True else 'OFF')
PY
) || stop "$2 is not as it should be $1 its deploy; tell Claude"
  echo "$2: version ${LISTED% *} is live, sign-in check ${LISTED#* }."
  LISTED=${LISTED% *}
}

# Which version of a function answers. The 401 for a request with no sign-in
# comes from Supabase before the function starts, so one that can't start gives
# it too. An OPTIONS request, the question a browser asks in advance, is passed
# on without a sign-in, and each function answers it itself: 405, it only takes
# POST. From this release on, that answer names the version it comes from. For a
# function that can't be loaded, started or run, Supabase answers with an error
# of its own. Asks until the version wanted answers or, before the deploys,
# until an answer shows that asking works. Sets SAID to the last answer.
who_answers() { # function, seconds to wait before each try, a version or "any"
  local name=$1 waits=$2 wanted=$3 wait version reason
  for wait in $waits; do
    sleep "$wait"
    rm -f "${STAGE:?}/answer.json" "${STAGE:?}/answer.head"
    SAID=$(curl -s -D "$STAGE/answer.head" -o "$STAGE/answer.json" -w '%{http_code}' --max-time 30 \
      -X OPTIONS "$URL/functions/v1/$name" || true)
    version=
    if [ "$SAID" = 405 ] && grep -qs METHOD_NOT_ALLOWED "$STAGE/answer.json"; then
      version=$(grep -i '^x-function-version:' "$STAGE/answer.head" | tr -dc '0-9' || true)
      SAID="405 from ${version:+version }${version:-code that names no version, like that before this release}"
      [ "$wanted" != any ] || return 0
    else
      reason=$(cat "$STAGE/answer.head" "$STAGE/answer.json" 2>/dev/null \
        | grep -Eo 'BOOT_ERROR|LOAD_FUNCTION_[A-Z_]+|WORKER_[A-Z_]+' | head -1 || true)
      if [ -n "$reason" ]; then
        SAID="$SAID, Supabase's $reason: it can't run"
        [ "$wanted" != any ] || return 0
      fi
    fi
    [ "$version" != "$wanted" ] || return 0
  done
  return 1
}

# The versions of the packages inside a function, read back from what Supabase
# built. Sending the lock file doesn't prove that it was used; this does. Part of
# an answer could hide a wrong version, so the download and the unpacking must
# not fail, and after a deploy the packages must be the lock file's, all of them
# and no other: deno unpacks a file whose end is missing without a word. Before
# it, this only shows that they can be read, so any version will do.
packages_state() { # before|after, function
  local status
  rm -f "${STAGE:?}/built"
  # The token goes in on standard input, so it is on no command line. A download
  # cut short has already been answered 200; only curl's own result tells.
  status=$(printf 'header = "Authorization: Bearer %s"\n' "$SUPABASE_ACCESS_TOKEN" \
    | curl -s --max-time 90 --config - -H 'Accept: */*' -o "$STAGE/built" -w '%{http_code}' \
        "https://api.supabase.com/v1/projects/$REF/functions/$2/body") \
    || { echo "the download of what Supabase built for $2 failed or was cut short" >&2; return 1; }
  [ "$status" = 200 ] || { echo "Supabase answered $status when asked what it built for $2" >&2; return 1; }
  python3 -I - "$1" "$2" "$STAGE/built" supabase/functions/deno.lock <<'PY'
import json,re,subprocess,sys
when,name,built,lock=sys.argv[1:]
body=open(built,'rb').read()
if not body.startswith(b'ESZIP'): # compressed with Brotli, which Python can't open
 unpack='import{pipeline}from"node:stream/promises";import{createBrotliDecompress}from"node:zlib";import p from"node:process";await pipeline(p.stdin,createBrotliDecompress(),p.stdout)'
 unpacked=subprocess.run(['deno','eval',unpack],input=body[4:] if body[:4]==b'EZBR' else body,capture_output=True)
 if unpacked.returncode: sys.exit('what Supabase built for '+name+' could not be unpacked')
 body=unpacked.stdout
lock=json.load(open(lock)); locked=set(lock['npm'])
# Each package's name is stored with its length in front, so text that only
# mentions a package is not counted.
found={m.group(0).decode() for m in re.finditer(rb'(?:@[a-z0-9._-]+/)?[a-z0-9._-]+@\d+\.\d+\.\d+[\w.+-]*',body)
       if m.start()>3 and int.from_bytes(body[m.start()-4:m.start()],'big')==len(m.group(0))}
if not found: sys.exit('no package versions could be read in what Supabase built for '+name)
imported={s[4:].rpartition('@')[0] for s in lock['specifiers'] if s.startswith('npm:')}
absent=sorted(imported-{f.rpartition('@')[0] for f in found} if when=='before' else locked-found)
odd=sorted(found-locked)
if odd and when=='after': sys.exit(name+' holds package versions that are not in the lock file: '+', '.join(odd))
if absent: sys.exit('some packages could not be found in what Supabase built for '+name+': '+', '.join(absent))
print(name+': '+str(len(found))+' packages inside, '+(str(len(odd))+' of them not the version in the lock file' if odd else 'each the version in the lock file'))
PY
}

compare
read_state 'could not read the database'
echo "Now: $STATE"
if [ -z "$PENDING" ]; then
  [ "$STATE" = "$AFTER_STATE" ] || stop "the change $CHANGE is recorded as applied, but the database is not as reviewed; tell Claude"
  echo "The change $CHANGE is already applied."
else
  [ "$STATE" = "$BEFORE_STATE" ] || stop 'the database is not what this change was written against; tell Claude'
  echo "Pending: $CHANGE (test plans, usage history, table security and unused rights)."
fi
# The deploys below are checked with the list, a function's own answer and the
# packages inside it. All three are tried now, before any change, so that one
# that can't be had doesn't turn up halfway. What is live is not judged here,
# because it is replaced; one that can't run is not read either.
for name in $FUNCTIONS; do
  live_version before "$name"
  who_answers "$name" '0 2 3 5 10' any \
    || stop "could not ask $name which version of it answers: its own answer would be 405, the last one was $SAID; tell Claude"
  echo "$name: asked for its own 405, it answers $SAID."
  case "$SAID" in 405*) packages_state before "$name" || stop "could not read the package versions inside $name; tell Claude" ;; esac
done

if [ "$DRY_RUN" = 1 ]; then
  [ -z "$PENDING" ] || echo "[dry run] would apply $CHANGE, then check the database with a read-only query"
  echo "[dry run] would send from main, one at a time: $FUNCTIONS"
  echo '[dry run] would check that each has its sign-in check on, refuses a request with no sign-in, answers from the version just deployed, and holds the package versions in the lock file; one that does not answer or holds other packages would be built again, once'
  echo 'DRY RUN FINISHED: nothing was changed.'
  exit 0
fi

if [ -n "$PENDING" ]; then
  supabase db push --yes </dev/null \
    || stop 'Supabase reported an error applying the database change; tell Claude'
  compare
  [ -z "$PENDING" ] || stop 'the database change is still pending after the push; tell Claude'
  echo "Applied $CHANGE."
fi
read_state 'the database change is applied, but the check could not run; tell Claude'
echo "After: $STATE"
[ "$STATE" = "$AFTER_STATE" ] || stop 'the database change is applied, but the database is not as reviewed; tell Claude'

# Sends a function, together with the two files that fix its packages.
send() { # function
  local file
  supabase functions deploy "$1" --project-ref "$REF" --use-api </dev/null 2>&1 | tee "$STAGE/deploy.log" \
    || stop "$1 did not deploy; everything before it is in place and checked, and running this again is safe"
  # The tool only warns when it cannot send one of these.
  for file in deno.json deno.lock; do
    grep -qxF "Uploading asset ($1): supabase/functions/$file" "$STAGE/deploy.log" \
      || stop "$1 was deployed without $file, so its package versions are not the reviewed ones; tell Claude before anything else"
  done
}

# Checks what is live after a deploy. Fails, with the reason in WHY, if that
# version doesn't answer or holds other packages: a new build can mend that. It
# can't mend a sign-in check that is off, so there the script stops.
passes() { # function
  live_version after "$1"
  rm -f "${STAGE:?}/answer.json"
  STATUS=$(curl -s -o "$STAGE/answer.json" -w '%{http_code}' --max-time 30 -X POST "$URL/functions/v1/$1" \
    -H 'Content-Type: application/json' -d '{}' || true)
  [ "$STATUS" = 401 ] \
    || stop "$1 answered $STATUS to a request with no sign-in (expected 401); tell Claude before anything else"
  echo "$1: refuses a request with no sign-in (401), as it should."
  # Up to two minutes: Supabase may need a moment to switch to it everywhere.
  who_answers "$1" '0 2 3 5 10 10 15 15 30 30' "$LISTED" \
    || { WHY="version $LISTED of $1 does not answer: asked for its own 405, the last answer was $SAID"; return 1; }
  echo "$1: version $LISTED answers."
  packages_state after "$1" \
    || { WHY="version $LISTED of $1 answers, but the package versions inside it are not confirmed"; return 1; }
}

# One function from start to finish before the next: a fault found in the first
# leaves the other as it was.
for name in $FUNCTIONS; do
  send "$name"
  if passes "$name"; then continue; fi
  # Supabase keeps the version it has when the same files are sent again, also
  # one that it built wrongly. With a comment added, the files are new to it and
  # are built again, and so are the files from main after them.
  echo "Not right yet: $WHY. Supabase builds it again now, first with a comment added, then from the files on main."
  cp "supabase/functions/$name/index.ts" "$STAGE/index.ts"
  echo '// Added for a moment, so that Supabase builds this function again.' >> "supabase/functions/$name/index.ts"
  send "$name"
  cp "$STAGE/index.ts" "supabase/functions/$name/index.ts"
  send "$name"
  passes "$name" || stop "$WHY, also after it was built again; tell Claude before anything else"
done
echo 'DONE: the database change is in place, and plans and marking run the code on main.'
echo 'Next: bash ~/Developer/albus-checkup/check-live-server.sh'
