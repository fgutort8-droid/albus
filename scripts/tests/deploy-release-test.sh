#!/usr/bin/env bash
# Exercise the owner's 27 Dec release script, preview and real run, with local
# doubles for git, curl, deno, sleep and the Supabase CLI; no network. The
# doubles keep state, so the migration list, the database, the function versions,
# the packages inside them and their answers change after each step. Each case
# checks what the script did, and what it refused to do after a failed safeguard.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRIPT=deploy-release-2026-12-27.sh
CHANGE=20261227230000
CHANGE_FILE=${CHANGE}_plan_limits_and_rights.sql
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/albus-release-test.XXXXXX")
trap 'rm -rf "${TEST_DIR:?}"' EXIT
export ALBUS_TEST_LOG="$TEST_DIR/calls" ALBUS_TEST_STATE="$TEST_DIR/state" ALBUS_TEST_CHANGE="$CHANGE"
export ALBUS_TTY=/dev/null
# A stand-in built at run time, so nothing token-shaped sits in the repository.
TOKEN="sbp_$(printf '%040d' 7)"
mkdir -p "$TEST_DIR/bin" "$ALBUS_TEST_STATE"

cat > "$TEST_DIR/bin/git" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf 'git %s\n' "$*" >> "$ALBUS_TEST_LOG"
[ "$1" = clone ] || { echo 'Unexpected git command' >&2; exit 99; }
dest=${!#}
mkdir -p "$dest"
cp -R "${ALBUS_TEST_SOURCE_OVERRIDE:-$ALBUS_TEST_SOURCE}/supabase" "$dest/supabase"
rm -rf "${dest:?}/supabase/.temp"
STUB

cat > "$TEST_DIR/bin/curl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf 'curl %s\n' "$*" >> "$ALBUS_TEST_LOG"
out=; head=; prev=
for a in "$@"; do [ "$prev" = -o ] && out=$a; [ "$prev" = -D ] && head=$a; prev=$a; done
[ -n "$out" ] && echo '{"msg":"no sign-in"}' > "$out"
url=
for a in "$@"; do case "$a" in https://*) url=$a ;; esac; done
case "$url" in
  https://api.supabase.com/v1/projects/yqhzmgikkawxjzvdjvsf/functions/*/body)
    [[ " $* " == *" --config - "* && " $* " != *" -X "* && " $* " != *" -d "* ]] || { echo 'this address is only read, with the token on standard input' >&2; exit 89; }
    [ "$(cat)" = "header = \"Authorization: Bearer $SUPABASE_ACCESS_TOKEN\"" ] || { echo 'the token did not arrive on standard input' >&2; exit 88; }
    name=${url#*/functions/}; name=${name%/body}
    # What is live before this deploy was built without the lock file.
    if [ ! -e "$ALBUS_TEST_STATE/deployed-$name" ]; then kind=${ALBUS_TEST_BUILT_BEFORE:-newest}
    elif [ "${ALBUS_TEST_BUILT_IN:-$name}" = "$name" ]; then kind=${ALBUS_TEST_BUILT:-locked}
    else kind=locked; fi
    if [ "$kind" = refused ]; then echo '{"message":"Forbidden"}' > "$out"; printf 403; exit 0; fi
    python3 - "$kind" "$ALBUS_TEST_SOURCE/supabase/functions/deno.lock" > "$out" <<'PY'
import json,sys
kind,lock=sys.argv[1:]
names=list(json.load(open(lock))['npm'])
if kind in ('newest','one-off','torn'):
    newer={'standardwebhooks@1.0.0':'standardwebhooks@1.4.2'}
    if not set(newer)<=set(names): sys.exit('the lock file no longer has the version this double changes')
    names=[newer.get(n,n) for n in names]
if kind=='partial':
    whole=len(names); names=[n for n in names if not n.startswith('@supabase/storage-js@')]
    if len(names)!=whole-1: sys.exit('the lock file no longer has the package this double leaves out')
# Its end is missing, from the one wrong version on, and nothing reports an error.
if kind=='torn': names=names[:names.index('standardwebhooks@1.4.2')]
# Each package as its length and then its name, as Supabase's own bundler
# (edge-runtime 1.77.8) writes them, and a mention that is not a package.
b=b'ESZIP2.3\0\0'+b''.join(len(n).to_bytes(4,'big')+n.encode()+b'\0\0\0\1' for n in names)+b'/* tslib@1.6.1 */'
if kind=='empty': b=b'ESZIP2.3\0\0/* tslib@1.6.1 */'
# Backwards stands for compressed: the deno double turns it round again.
if kind in ('compressed','torn'): b=b[::-1]
if kind=='marked': b=b'EZBR'+b[::-1]
if kind=='crash': b=b'CRASH'+b[::-1]
sys.stdout.buffer.write(b)
PY
    # A download that breaks off was answered 200 before it did.
    printf 200; [ "$kind" != cut ] || exit 18 ;;
  */functions/v1/breakdown|*/functions/v1/grade)
    name=${url##*/}
    if [[ " $* " != *" -X OPTIONS "* ]]; then
      if [ "$name" = breakdown ]; then printf '%s' "${ALBUS_TEST_BREAKDOWN_PROBE:-401}"; else printf '%s' "${ALBUS_TEST_GRADE_PROBE:-401}"; fi
      exit 0
    fi
    # Passed on to the function. The code before this deploy lacks one header.
    if [ ! -e "$ALBUS_TEST_STATE/deployed-$name" ]; then kind=${ALBUS_TEST_RUNS_BEFORE:-old}
    elif [ "${ALBUS_TEST_RUNS_IN:-$name}" = "$name" ]; then kind=${ALBUS_TEST_RUNS:-new}
    else kind=new; fi
    # The code from before the deploy still answers twice, then the new one.
    if [ "$kind" = late ]; then
      echo >> "$ALBUS_TEST_STATE/asked-$name"
      if [ "$(wc -l < "$ALBUS_TEST_STATE/asked-$name")" -gt 2 ]; then kind=new; else kind=old; fi
    fi
    case "$kind" in
      new|old)
        printf 'HTTP/2 405 \r\ncontent-type: application/json\r\n' > "$head"
        [ "$kind" = old ] || printf 'x-content-type-options: nosniff\r\n' >> "$head"
        echo '{"error":"METHOD_NOT_ALLOWED","message":"METHOD_NOT_ALLOWED"}' > "$out"; printf 405 ;;
      broken) # what Supabase says for a function that can't start
        printf 'HTTP/2 503 \r\nx-content-type-options: nosniff\r\n' > "$head"
        echo '{"code":"BOOT_ERROR","message":"Function failed to start (please check logs)"}' > "$out"; printf 503 ;;
      gateway) # answered on the way, so it says nothing about the function
        printf 'HTTP/2 405 \r\nx-content-type-options: nosniff\r\n' > "$head"; : > "$out"; printf 405 ;;
      silent) rm -f "$out" "$head"; printf 000; exit 28 ;;
    esac ;;
  *) echo 'unexpected address' >&2; exit 99 ;;
esac
STUB

cat > "$TEST_DIR/bin/supabase" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
[ "${1:-}" != --version ] || { echo "${ALBUS_TEST_CLI_VERSION:-2.122.0}"; exit 0; }
printf 'supabase %s\n' "$*" >> "$ALBUS_TEST_LOG"
[ -n "${SUPABASE_ACCESS_TOKEN:-}" ] || { echo 'no token reached the CLI' >&2; exit 98; }
if env | grep '^SUPABASE_' | grep -qv '^SUPABASE_ACCESS_TOKEN='; then echo 'a stray SUPABASE_ setting reached the CLI' >&2; exit 97; fi
case "$1 ${2:-}" in
  'link --project-ref')
    [ -z "${ALBUS_TEST_LINK_FAILS:-}" ] || exit 1
    mkdir -p supabase/.temp; printf '%s' "${ALBUS_TEST_LINKED_REF:-$3}" > supabase/.temp/project-ref ;;
  'migration list')
    [[ " $* " == *" --output-format json "* ]] || { echo 'the migration list must be asked for as JSON' >&2; exit 96; }
    python3 - <<'PY'
import glob,json,os
state=os.environ['ALBUS_TEST_STATE']; style=os.environ.get('ALBUS_TEST_STYLE','json')
pending=set(os.environ.get('ALBUS_TEST_PENDING',os.environ['ALBUS_TEST_CHANGE']).split())
pushed=os.path.exists(state+'/pushed') and not os.environ.get('ALBUS_TEST_PUSH_NOOP')
rows=[]
for f in sorted(glob.glob('supabase/migrations/*.sql')):
    v=os.path.basename(f).split('_')[0]
    applied=pushed or v not in pending
    rows.append({'local':v,'remote':v if applied else '','time':v})
rows+=[{'local':'','remote':v,'time':v} for v in os.environ.get('ALBUS_TEST_REMOTE_ONLY','').split()]
if style=='garbled': print('Local | Remote | Time (UTC)')
else: print(json.dumps({'migrations':rows,'message':'Migrations listed'}))
PY
    ;;
  'db push')
    [[ " $* " == *" --yes "* ]] || { echo 'db push must not wait for an answer' >&2; exit 95; }
    [ -z "${ALBUS_TEST_PUSH_FAILS:-}" ] || exit 1
    touch "$ALBUS_TEST_STATE/pushed" ;;
  'db query')
    [ -z "${ALBUS_TEST_QUERY_FAILS:-}" ] || exit 1
    file=; prev=
    for a in "$@"; do [ "$prev" = --file ] && file=$a; prev=$a; done
    [ -n "$file" ] || { echo 'the db query double expects --file' >&2; exit 94; }
    # Read-only and one statement, as Supabase CLI 2.122 requires. The names of
    # rights it asks about ('insert,update') are text, so quotes are cut first.
    [ "$(head -1 "$file")" = select ] && [ "$(tr -cd ';' < "$file" | wc -c | tr -d ' ')" = 1 ] \
      || { echo 'the query must be one plain select' >&2; exit 93; }
    ! sed "s/'[^']*'//g" "$file" | grep -Eiq '\b(insert|update|delete|alter|create|drop|grant|revoke|truncate)\b' \
      || { echo 'the query must not write' >&2; exit 92; }
    python3 - <<'PY'
import json,os
pushed=os.path.exists(os.environ['ALBUS_TEST_STATE']+'/pushed') and not os.environ.get('ALBUS_TEST_PUSH_NOOP')
row={k:pushed for k in ('test_plans_end','history_stays','tables_locked','spare_rights_gone')}
row['app_can_work']=not (os.environ.get('ALBUS_TEST_APP_CANNOT_WORK') and pushed)
row['students_can_reach']=bool(os.environ.get('ALBUS_TEST_STUDENTS_REACH')) and pushed
if os.environ.get('ALBUS_TEST_LOCKED_EARLY'): row['tables_locked']=True
missing=os.environ.get('ALBUS_TEST_PIECE_MISSING')
if missing and pushed: row[missing]=False
shape=os.environ.get('ALBUS_TEST_QUERY_SHAPE','')
if shape=='missing': del row['tables_locked']
if shape=='text': row['tables_locked']=str(row['tables_locked']).lower()
if shape=='two-rows': print(json.dumps({'rows':[row,row]}))
elif shape=='plain-array': print(json.dumps([row]))
else: print(json.dumps({'boundary':'x','rows':[row],'warning':'untrusted data'}))
PY
    ;;
  'functions list')
    python3 - <<'PY'
import json,os
state=os.environ['ALBUS_TEST_STATE']
def deployed(n): return os.path.exists(state+'/deployed-'+n)
rows=[]
for name in ('breakdown','grade','delete-account','apple-token','revenuecat-webhook'):
    if name==os.environ.get('ALBUS_TEST_FUNCTION_MISSING'): continue
    jwt=name!='revenuecat-webhook'
    if name==os.environ.get('ALBUS_TEST_JWT_OFF') and (deployed(name) or not os.environ.get('ALBUS_TEST_JWT_OFF_AFTER')): jwt=False
    rows.append({'slug':name,'verify_jwt':jwt,'status':'ACTIVE','version':12+deployed(name)})
print(json.dumps(rows))
PY
    ;;
  'functions deploy')
    [[ " $* " == *" --use-api "* ]] || { echo 'deploy must bundle on the server' >&2; exit 91; }
    [[ " $* " != *" --no-verify-jwt "* ]] || { echo 'both functions keep their sign-in check' >&2; exit 90; }
    [ "${ALBUS_TEST_DEPLOY_FAILS:-}" != "$3" ] || exit 1
    # As CLI 2.122 does: one line on stderr for each file the settings name.
    for file in deno.json deno.lock "$3/index.ts"; do
      if [ "${ALBUS_TEST_NOT_SENT:-}" = "$3 $file" ]; then echo "WARN: failed to read file: supabase/functions/$file" >&2
      else echo "Uploading asset ($3): supabase/functions/$file" >&2; fi
    done
    touch "$ALBUS_TEST_STATE/deployed-$3" ;;
  *) echo 'Unexpected CLI command' >&2; exit 99 ;;
esac
STUB
cat > "$TEST_DIR/bin/deno" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = eval ] && [[ "$2" == *createBrotliDecompress* ]] || { echo 'Unexpected deno command' >&2; exit 99; }
# Like the real one, it says nothing about an archive whose end is missing. It
# can also fail itself, after it has written everything.
python3 -c 'import sys; b=sys.stdin.buffer.read(); crash=b.startswith(b"CRASH"); sys.stdout.buffer.write(b[5*crash:][::-1]); sys.exit(crash)'
STUB
cat > "$TEST_DIR/bin/sleep" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
chmod +x "$TEST_DIR"/bin/*

# The script pins the digests of what was reviewed, so it refuses any other
# source. The safeguards are tested against a fixture instead: a copy of this
# checkout's supabase folder, and a copy of the script pinned to that copy's
# own digests. Nothing is skipped when the source moves on; the real script's
# own check is left exactly as it is.
digests() { # folder holding supabase/
  (cd "$1" && python3 - <<'PY'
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
}
FIXTURE="$TEST_DIR/fixture"
mkdir -p "$FIXTURE"
cp -R "$ROOT/supabase" "$FIXTURE/supabase"
rm -rf "${FIXTURE:?}/supabase/.temp"
export ALBUS_TEST_SOURCE="$FIXTURE"
[ -f "$FIXTURE/supabase/migrations/$CHANGE_FILE" ] \
  || { echo "FAIL: the fixture lacks migration $CHANGE" >&2; exit 1; }
FIXTURE_DIGESTS=$(digests "$FIXTURE")
grep -Eq '^MIGRATIONS_DIGEST=[0-9a-f]{64}$' "$ROOT/scripts/$SCRIPT" \
  && grep -Eq '^SOURCE_DIGEST=[0-9a-f]{64}$' "$ROOT/scripts/$SCRIPT" \
  || { echo 'FAIL: the script must pin both digests as 64 hex characters' >&2; exit 1; }
! grep -Eq '^(MIGRATIONS|SOURCE)_DIGEST=0{64}$' "$ROOT/scripts/$SCRIPT" \
  || { echo 'FAIL: the script still holds a placeholder digest' >&2; exit 1; }
# The script's own digests, while a pull request adds or changes it: they must be
# this checkout's, or the owner would find out when it refuses to run. Once it is
# on main as it stands here, the source may move on without it.
if git -C "$ROOT" diff --quiet origin/main -- "scripts/$SCRIPT" 2>/dev/null; then
  echo 'NOTE: the script is on main unchanged, so its digests are not compared with this checkout'
else
  [ "$(sed -nE 's/^(MIGRATIONS|SOURCE)_DIGEST=//p' "$ROOT/scripts/$SCRIPT")" = "$FIXTURE_DIGESTS" ] \
    || { echo "FAIL: supabase/ has changed since the script's digests were written; it would refuse to run" >&2; exit 1; }
  echo "PASS: the script's own digests are those of this checkout"
fi
! grep -q 'secrets set\|config push' "$ROOT/scripts/$SCRIPT" \
  || { echo 'FAIL: this script must not set secrets or push settings' >&2; exit 1; }
UNDER_TEST="$TEST_DIR/$SCRIPT"
sed -e "s/^MIGRATIONS_DIGEST=.*/MIGRATIONS_DIGEST=$(sed -n 1p <<<"$FIXTURE_DIGESTS")/" \
    -e "s/^SOURCE_DIGEST=.*/SOURCE_DIGEST=$(sed -n 2p <<<"$FIXTURE_DIGESTS")/" \
    "$ROOT/scripts/$SCRIPT" > "$UNDER_TEST"
cmp -s <(grep -Ev '^(MIGRATIONS|SOURCE)_DIGEST=' "$ROOT/scripts/$SCRIPT") \
       <(grep -Ev '^(MIGRATIONS|SOURCE)_DIGEST=' "$UNDER_TEST") \
  || { echo 'FAIL: the copy under test differs from the script by more than its two digests' >&2; exit 1; }

run() { # DRY_RUN value
  find "${ALBUS_TEST_STATE:?}" -mindepth 1 -delete; : > "$ALBUS_TEST_LOG"
  [ -z "${ALBUS_TEST_PRESET_PUSHED:-}" ] || touch "$ALBUS_TEST_STATE/pushed"
  set +e
  PATH="$TEST_DIR/bin:$PATH" DRY_RUN=$1 bash "$UNDER_TEST" > "$TEST_DIR/output" 2>&1
  STATUS=$?
  set -e
  if grep -q "$TOKEN" "$TEST_DIR/output" "$ALBUS_TEST_LOG"; then echo 'FAIL: the access token reached the output or a command line' >&2; exit 1; fi
}
fail() { cat "$TEST_DIR/output" >&2; echo "--- calls:" >&2; cat "$ALBUS_TEST_LOG" >&2; echo "FAIL: $1" >&2; exit 1; }
called() { grep -q -- "$1" "$ALBUS_TEST_LOG"; }
# Every read and change it made on the project, in order.
steps() {
  sed -nE -e 's/^supabase migration list .*/list/p' -e 's/^supabase db push .*/push/p' -e 's/^supabase db query .*/check/p' \
    -e 's/^supabase functions list .*/functions/p' -e 's/^supabase functions deploy ([a-z]+) .*/deploy \1/p' \
    -e 's/^curl .* -X POST .*\/functions\/v1\/([a-z]+) .*/probe \1/p' -e 's/^curl .* -X OPTIONS .*\/functions\/v1\/([a-z]+)$/runs \1/p' \
    -e 's/^curl .*\/functions\/([a-z]+)\/body$/packages \1/p' \
    "$ALBUS_TEST_LOG" | paste -sd, -
}
expect_pass() { [ "$STATUS" -eq 0 ] || fail "$1"; grep -q -- "$2" "$TEST_DIR/output" || fail "$1 (no '$2')"; }
expect_stop() {
  [ "$STATUS" -ne 0 ] || fail "$1 did not stop"
  grep -q -- "$2" "$TEST_DIR/output" || fail "$1 stopped for the wrong reason (wanted '$2')"
  ! grep -q -E '^(DRY RUN FINISHED|DONE:)' "$TEST_DIR/output" || fail "$1 finished anyway"
}
no_deploy() { ! called 'functions deploy' || fail "$1: a function was deployed"; }
untouched() { ! called 'db push' || fail "$1: the database was changed"; no_deploy "$1"; }
probed() { called "-X POST .*functions/v1/$1 "; }
# A fault in breakdown must leave grade as it was.
grade_untouched() { ! called 'functions deploy grade' || fail "$1: grade was deployed all the same"; }
export SUPABASE_ACCESS_TOKEN=$TOKEN
DONE='DONE: the database change is in place, and plans and marking run the code on main.'

run 1
expect_pass 'the preview' 'DRY RUN FINISHED'
grep -q "Pending: $CHANGE" "$TEST_DIR/output" || fail 'the pending change was not shown'
grep -q 'Now: test_plans_end=false history_stays=false tables_locked=false spare_rights_gone=false app_can_work=true students_can_reach=false' \
  "$TEST_DIR/output" || fail 'the database before the change was not shown'
for name in breakdown grade; do
  grep -q "$name: live at version 12; this redeploys it" "$TEST_DIR/output" || fail "the live $name was not shown"
  grep -q "^$name: runs\.$" "$TEST_DIR/output" || fail "the preview did not see whether $name runs"
  grep -q "$name: [1-9][0-9]* packages inside, 1 of them not the version in the lock file" "$TEST_DIR/output" \
    || fail "the package versions inside the live $name were not shown"
done
grep -q "\[dry run\] would apply $CHANGE" "$TEST_DIR/output" || fail 'the preview did not say it would apply the change'
grep -q '\[dry run\] would deploy breakdown grade from main' "$TEST_DIR/output" || fail 'the preview did not say what it would deploy'
untouched 'the preview'
! grep -v -E '^(git clone|supabase (link|migration list|db query|functions list) )' "$ALBUS_TEST_LOG" \
    | grep -v -E '^curl .* https://api\.supabase\.com/v1/projects/yqhzmgikkawxjzvdjvsf/functions/(breakdown|grade)/body$' \
    | grep -q -v -E '^curl .* -X OPTIONS https://yqhzmgikkawxjzvdjvsf\.supabase\.co/functions/v1/(breakdown|grade)$' \
  || fail 'the preview ran something other than reads'
echo 'PASS: the preview checks main and the project, shows what is pending, and reads only'

# Bash prints read's question on stderr, so a 2> on a read hides the question.
reads=$(grep -E '^[[:space:]]*read ' "$ROOT/scripts/$SCRIPT")
[ "$(wc -l <<<"$reads" | tr -d ' ')" = 1 ] || fail 'expected exactly one prompt'
grep -q -- ' -s ' <<<"$reads" || fail 'the prompt shows what is typed'
! grep -- '2>' <<<"$reads" || fail 'the prompt hides its own question'
echo 'PASS: the token prompt hides what is typed and shows its question'

run 0
expect_pass 'the real run' "$DONE"
grep -q "Applied $CHANGE." "$TEST_DIR/output" || fail 'the change was not reported as applied'
grep -q 'After: test_plans_end=true history_stays=true tables_locked=true spare_rights_gone=true app_can_work=true students_can_reach=false' \
  "$TEST_DIR/output" || fail 'the database was not checked after the change'
for name in breakdown grade; do
  grep -q "$name: live at version 13, sign-in check on" "$TEST_DIR/output" || fail "$name was not checked after its deploy"
  grep -q "$name: refuses a request with no sign-in (401)" "$TEST_DIR/output" || fail "$name was not probed"
  called "functions deploy $name --project-ref yqhzmgikkawxjzvdjvsf" || fail "$name was not deployed to the project"
  called "curl .*-X POST https://yqhzmgikkawxjzvdjvsf.supabase.co/functions/v1/$name " || fail "the $name probe went somewhere else"
  grep -q "^$name: runs its new code\.$" "$TEST_DIR/output" || fail "it did not see whether the new $name runs"
  grep -q "$name: [1-9][0-9]* packages inside, each the version in the lock file" "$TEST_DIR/output" \
    || fail "the package versions inside $name were not read back"
done
[ "$(grep -c 'functions deploy' "$ALBUS_TEST_LOG")" = 2 ] || fail 'exactly two functions should be deployed'
[ "$(grep -c 'db push' "$ALBUS_TEST_LOG")" = 1 ] || fail 'expected exactly one push'
expected='list,check,functions,runs breakdown,packages breakdown,runs grade,packages grade,push,list,check'
for name in breakdown grade; do expected="$expected,deploy $name,functions,probe $name,runs $name,packages $name"; done
[ "$(steps)" = "$expected" ] || fail "wrong order: $(steps)"
! called 'secrets' || fail 'it touched the secrets'
echo 'PASS: the real run applies and checks the change, then deploys and checks one function at a time'

ALBUS_TEST_PENDING=' ' ALBUS_TEST_PRESET_PUSHED=1 run 0
expect_pass 'a second run' "$DONE"
grep -q "The change $CHANGE is already applied." "$TEST_DIR/output" || fail 'a second run did not see the change applied'
! called 'db push' || fail 'a second run changed the database'
echo 'PASS: running it again only redeploys the same functions'

for version in 2.98.2 3.0.1 none; do
  ALBUS_TEST_CLI_VERSION=$version run 0
  expect_stop "Supabase CLI $version" 'was tested with 2.117 and later 2.x versions'
  [ ! -s "$ALBUS_TEST_LOG" ] || fail "CLI $version was used"
done
SUPABASE_ACCESS_TOKEN="$TOKEN$TOKEN" run 0
expect_stop 'a token pasted twice' 'paste it once'
[ ! -s "$ALBUS_TEST_LOG" ] || fail 'a malformed token was used'
SUPABASE_ACCESS_TOKEN='' run 0
expect_stop 'no token, and no terminal to ask in' 'could not ask for the access token'
[ ! -s "$ALBUS_TEST_LOG" ] || fail 'the CLI ran without a token'
SUPABASE_PROJECT_ID=ssvehwhblgqtvqkfbkbj SUPABASE_DB_PASSWORD=x run 0
expect_pass 'stray SUPABASE_ settings in the shell' "$DONE"
ALBUS_TEST_LINK_FAILS=1 run 0
expect_stop 'a token that cannot reach the project' 'cannot reach the new project'
untouched 'a refused link'
ALBUS_TEST_LINKED_REF=ssvehwhblgqtvqkfbkbj run 0
expect_stop 'a link that lands on another project' 'unexpected project reference'
untouched 'a link to another project'
echo 'PASS: another CLI version, a bad or missing token, or a refused or wrong link stops it; stray settings are dropped'

mkdir -p "$TEST_DIR/changed"
cp -R "$FIXTURE/supabase" "$TEST_DIR/changed/supabase"
printf '\n-- drift\n' >> "$TEST_DIR/changed/supabase/migrations/$CHANGE_FILE"
ALBUS_TEST_SOURCE_OVERRIDE="$TEST_DIR/changed" run 0
expect_stop 'a changed migration on main' 'database changes on main differ from what was reviewed'
! called 'supabase ' || fail 'changed database changes reached the CLI'
rm -rf "${TEST_DIR:?}/changed/supabase"; cp -R "$FIXTURE/supabase" "$TEST_DIR/changed/supabase"
printf '\n// drift\n' >> "$TEST_DIR/changed/supabase/functions/breakdown/index.ts"
ALBUS_TEST_SOURCE_OVERRIDE="$TEST_DIR/changed" run 0
expect_stop 'changed function source on main' 'function source on main differs from what was reviewed'
! called 'supabase ' || fail 'changed function source reached the CLI'
grep -q 'has the release PR been merged' "$TEST_DIR/output" || fail 'the refusal did not say what to check first'
echo 'PASS: a changed migration or function source on main stops it before anything is touched'

other=$(ls "$FIXTURE/supabase/migrations/"*.sql | sed -n 1p); other=$(basename "$other"); other=${other%%_*}
ALBUS_TEST_PENDING="$other $CHANGE" run 0
expect_stop 'another database change missing on the project' 'missing other database changes too'
untouched 'another missing change'
ALBUS_TEST_REMOTE_ONLY=29991231999999 run 0
expect_stop 'a change only the project has' 'database changes main does not'
untouched 'a change only the project has'
ALBUS_TEST_STYLE=garbled run 0
expect_stop 'a migration list that is not JSON' 'could not read the migration list'
untouched 'an unreadable list'
echo 'PASS: a project database that differs from main, or an unreadable list, stops it before any change'

ALBUS_TEST_LOCKED_EARLY=1 run 0
expect_stop 'part of the change already there' 'not what this change was written against'
untouched 'part of the change already there'
ALBUS_TEST_PENDING=' ' run 0
expect_stop 'the change recorded but missing' 'recorded as applied, but the database is not as reviewed'
untouched 'the change recorded but missing'
for shape in missing text two-rows; do
  ALBUS_TEST_QUERY_SHAPE=$shape run 0
  expect_stop "a database answer shaped '$shape'" 'could not read the database'
  untouched "a database answer shaped '$shape'"
done
ALBUS_TEST_QUERY_SHAPE=plain-array run 0
expect_pass 'a database answer as a plain list' "$DONE"
ALBUS_TEST_QUERY_FAILS=1 run 0
expect_stop 'a refused database read' 'could not read the database'
untouched 'a refused database read'
echo 'PASS: a database not as expected, or an answer that cannot be read, stops it before any change'

for name in breakdown grade; do
  ALBUS_TEST_FUNCTION_MISSING=$name run 0
  expect_stop "$name not live" "$name is not live on the project"
  untouched "$name not live"
  ALBUS_TEST_JWT_OFF=$name run 0
  expect_stop "$name live without its sign-in check" "$name is live without its sign-in check"
  untouched "$name without its check"
done
for kind in broken gateway silent; do
  ALBUS_TEST_RUNS_BEFORE=$kind run 0
  expect_stop "a live function that does not run ($kind)" 'breakdown is live but does not run: asked for its own 405, the last answer was [0-9]*;'
  untouched "a live function that does not run ($kind)"
done
for kind in refused empty cut crash partial; do
  ALBUS_TEST_BUILT_BEFORE=$kind run 0
  expect_stop "a live function whose packages cannot be read ($kind)" 'could not read the package versions inside breakdown'
  untouched "a live function whose packages cannot be read ($kind)"
done
echo 'PASS: a function missing, not running, without its sign-in check or with unreadable packages stops it before any change'

ALBUS_TEST_PUSH_FAILS=1 run 0
expect_stop 'a failed push' 'error applying the database change'
no_deploy 'a failed push'
ALBUS_TEST_PUSH_NOOP=1 run 0
expect_stop 'a push that changed nothing' 'still pending after the push'
no_deploy 'a push that changed nothing'
for piece in test_plans_end history_stays tables_locked spare_rights_gone; do
  ALBUS_TEST_PIECE_MISSING=$piece run 0
  expect_stop "$piece still false after the change" 'database is not as reviewed'
  no_deploy "$piece still false"
done
ALBUS_TEST_STUDENTS_REACH=1 run 0
expect_stop 'a function a student can reach' 'database is not as reviewed'
no_deploy 'a function a student can reach'
ALBUS_TEST_APP_CANNOT_WORK=1 run 0
expect_stop 'a right the app needs gone' 'database is not as reviewed'
no_deploy 'a right the app needs gone'
echo 'PASS: a failed, empty or partial database change stops it before the functions'

for name in breakdown grade; do
  ALBUS_TEST_DEPLOY_FAILS=$name run 0
  expect_stop "$name failing to deploy" "$name did not deploy"
  ! probed "$name" || fail "it went on after $name failed to deploy"
  [ "$name" = grade ] || grade_untouched "$name failing to deploy"
  for file in deno.json deno.lock; do
    ALBUS_TEST_NOT_SENT="$name $file" run 0
    expect_stop "$name deployed without $file" "$name was deployed without $file"
    ! probed "$name" || fail "it went on after $name was deployed without $file"
    [ "$name" = grade ] || grade_untouched "$name deployed without $file"
  done
  ALBUS_TEST_JWT_OFF=$name ALBUS_TEST_JWT_OFF_AFTER=1 run 0
  expect_stop "$name live without its check after the deploy" "$name is not live with its sign-in check on"
  ! probed "$name" || fail "it probed $name, which failed its check"
  [ "$name" = grade ] || grade_untouched "$name live without its check after the deploy"
done
ALBUS_TEST_BREAKDOWN_PROBE=200 run 0
expect_stop 'breakdown answering a request with no sign-in' 'breakdown deployed, but answered 200'
grade_untouched 'breakdown answering a request with no sign-in'
ALBUS_TEST_GRADE_PROBE=500 run 0
expect_stop 'grade failing on a request with no sign-in' 'grade deployed, but answered 500'
echo 'PASS: a failed deploy, a missing lock file, a function without its check, or a wrong answer stops it there'

for name in breakdown grade; do
  # Not started, silent, answered on the way there, or still the code from before.
  for kind in broken silent gateway old; do
    ALBUS_TEST_RUNS=$kind ALBUS_TEST_RUNS_IN=$name run 0
    expect_stop "$name not running its new code ($kind)" "$name deployed, but its new code does not run: asked for its own 405, the last answer was"
    [ "$name" = grade ] || grade_untouched "$name not running its new code ($kind)"
  done
done
ALBUS_TEST_RUNS=old run 0
expect_stop 'the code from before still answering' 'the last answer was 405 from the code that was live before;'
ALBUS_TEST_RUNS=late run 0
expect_pass 'new code that takes a moment to answer' "$DONE"
[ "$(steps | grep -o 'runs breakdown' | wc -l | tr -d ' ')" = 4 ] || fail 'it did not wait for the new code'
echo 'PASS: a function has to run its new code before the next is touched, and gets a moment to start'

for name in breakdown grade; do
  ALBUS_TEST_BUILT=one-off ALBUS_TEST_BUILT_IN=$name run 0
  expect_stop "$name built with another package version" "$name holds package versions that are not in the lock file: standardwebhooks@1.4.2"
  grep -q "$name deployed .* the package versions inside it are not confirmed" "$TEST_DIR/output" || fail 'the refusal did not say what is not confirmed'
  [ "$name" = grade ] || grade_untouched "$name built with another package version"
done
for kind in refused empty cut crash partial torn; do
  ALBUS_TEST_BUILT=$kind run 0
  expect_stop "a deployed function whose packages cannot be read ($kind)" 'breakdown deployed .* the package versions inside it are not confirmed'
  grade_untouched "a deployed function whose packages cannot be read ($kind)"
done
for kind in compressed marked; do
  ALBUS_TEST_BUILT=$kind run 0
  expect_pass "a function Supabase returns $kind" "$DONE"
done
echo 'PASS: grade waits for the packages in breakdown, and it is only done once both are read back whole and match the lock file'

echo "PASS: $SCRIPT preview and real run, with every safeguard failing in turn."
