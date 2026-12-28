#!/usr/bin/env bash
# Exercise the owner's 27 Dec release script, preview and real run, with local
# doubles for git, curl, deno, sleep and the Supabase CLI; no network. The
# doubles keep state, so the migration list, the database, the function versions,
# the packages inside them and their answers change after each step, and stay so
# for a run after it. Each case checks what the script did, and what it refused
# to do after a failed safeguard. The cases are in parts, which run side by side;
# name some to run only those: bash scripts/tests/deploy-release-test.sh answers
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRIPT=deploy-release-2026-12-27.sh
CHANGE=20261227230000
CHANGE_FILE=${CHANGE}_plan_limits_and_rights.sql
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/albus-release-test.XXXXXX")
trap 'rm -rf "${TEST_DIR:?}"' EXIT
export ALBUS_TEST_CHANGE="$CHANGE" ALBUS_TTY=/dev/null
# A stand-in built at run time, so nothing token-shaped sits in the repository.
TOKEN="sbp_$(printf '%040d' 7)"
mkdir -p "$TEST_DIR/bin"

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
# A function's versions: how each answers, and which packages are inside. Version
# 12 is from before the release: the old code, built without the lock file. Each
# deploy that changes something adds a line, and with it a version.
newest() { echo $((12 + $(cat "$ALBUS_TEST_STATE/deployed-$1" 2>/dev/null | wc -l))); }
version() { # function, version
  if [ "$2" -gt 12 ]; then sed -n "$(($2 - 12))p" "$ALBUS_TEST_STATE/deployed-$1"
  else echo "${ALBUS_TEST_RUNS_BEFORE:-old} ${ALBUS_TEST_BUILT_BEFORE:-newest}"; fi
}
case "$url" in
  https://api.supabase.com/v1/projects/yqhzmgikkawxjzvdjvsf/functions/*/body)
    [[ " $* " == *" --config - "* && " $* " != *" -X "* && " $* " != *" -d "* ]] || { echo 'this address is only read, with the token on standard input' >&2; exit 89; }
    [ "$(cat)" = "header = \"Authorization: Bearer $SUPABASE_ACCESS_TOKEN\"" ] || { echo 'the token did not arrive on standard input' >&2; exit 88; }
    name=${url#*/functions/}; name=${name%/body}
    read -r _ kind _ <<<"$(version "$name" "$(newest "$name")")"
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
    # Passed on to the function's newest version. A "stuck" one never gets there,
    # and a "late" one not the first two times: the last one before it answers.
    number=$(newest "$name"); read -r kind _ <<<"$(version "$name" "$number")"
    if [ "$kind" = late ]; then
      echo >> "$ALBUS_TEST_STATE/asked-$name"
      if [ "$(wc -l < "$ALBUS_TEST_STATE/asked-$name")" -gt 2 ]; then kind=new; else kind=stuck; fi
    fi
    while [ "$kind" = stuck ]; do number=$((number - 1)); read -r kind _ <<<"$(version "$name" "$number")"; done
    fault() { # status, reason: what Supabase says for a function that can't run
      printf 'HTTP/2 %s \r\n' "$1" > "$head"; printf '{"code":"%s","message":"please check logs"}' "$2" > "$out"; printf '%s' "$1"
    }
    case "$kind" in
      new|old)
        printf 'HTTP/2 405 \r\ncontent-type: application/json\r\n' > "$head"
        [ "$kind" = old ] || printf 'x-function-version: %s\r\n' "$number" >> "$head"
        echo '{"error":"METHOD_NOT_ALLOWED","message":"METHOD_NOT_ALLOWED"}' > "$out"; printf 405 ;;
      broken) fault 503 BOOT_ERROR ;;
      crashing) fault 500 WORKER_ERROR ;;
      unloaded) # with its reason in a header only
        printf 'HTTP/2 500 \r\nsb-error-code: LOAD_FUNCTION_ERROR\r\n' > "$head"; : > "$out"; printf 500 ;;
      gateway) # answered on the way, so it says nothing about the function
        printf 'HTTP/2 405 \r\nx-function-version: %s\r\n' "$number" > "$head"; : > "$out"; printf 405 ;;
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
def deployed(n):
    try: return len(open(state+'/deployed-'+n).readlines())
    except FileNotFoundError: return 0
rows=[]
for name in ('breakdown','grade','delete-account','apple-token','revenuecat-webhook'):
    if name==os.environ.get('ALBUS_TEST_FUNCTION_MISSING'): continue
    off=['revenuecat-webhook',os.environ.get('ALBUS_TEST_JWT_OFF')]
    if not deployed(name): off.append(os.environ.get('ALBUS_TEST_JWT_OFF_BEFORE'))
    status='THROTTLED' if name==os.environ.get('ALBUS_TEST_THROTTLED') and deployed(name) else 'ACTIVE'
    rows.append({'slug':name,'verify_jwt':name not in off,'status':status,'version':12+deployed(name)})
print(json.dumps(rows))
PY
    ;;
  'functions deploy')
    [[ " $* " == *" --use-api "* ]] || { echo 'deploy must bundle on the server' >&2; exit 91; }
    [[ " $* " != *" --no-verify-jwt "* ]] || { echo 'both functions keep their sign-in check' >&2; exit 90; }
    # A fault can be in every deploy of a function, or in the one with a number.
    this="$3 $(grep -c "^supabase functions deploy $3 " "$ALBUS_TEST_LOG")"
    case "${ALBUS_TEST_DEPLOY_FAILS:-}" in "$3"|"$this") exit 1 ;; esac
    # What goes live is the code on main, or that with a comment at its end.
    mine=supabase/functions/$3/index.ts; main=$ALBUS_TEST_SOURCE/$mine
    cmp -s "$mine" "$main" || { sed '$d' "$mine" | cmp -s - "$main" && [[ "$(tail -1 "$mine")" == '// '* ]]; } \
      || { echo 'this is not the code on main' >&2; exit 87; }
    # As CLI 2.122 does: one line on stderr for each file the settings name.
    sent=
    for file in deno.json deno.lock "$3/index.ts"; do
      if [ "${ALBUS_TEST_NOT_SENT:-}" = "$3 $file" ]; then echo "WARN: failed to read file: supabase/functions/$file" >&2
      else echo "Uploading asset ($3): supabase/functions/$file" >&2; sent="$sent+$(cksum < "supabase/functions/$file" | cut -d' ' -f1)"; fi
    done
    # The tool has been seen to end well without having deployed anything.
    case "${ALBUS_TEST_DEPLOY_LOST:-}" in "$3"|"$this") exit 0 ;; esac
    runs=${ALBUS_TEST_RUNS:-new}; [ "${ALBUS_TEST_RUNS_IN:-$3}" = "$3" ] || runs=new
    built=${ALBUS_TEST_BUILT:-locked}; [ "${ALBUS_TEST_BUILT_IN:-$3}" = "$3" ] || built=locked
    # Since 14 Dec 2026 Supabase keeps the version it has when the same files are
    # sent again, whatever that version is like.
    versions="$ALBUS_TEST_STATE/deployed-$3"
    # Only the first few builds can be wrong.
    [ "$(cat "$versions" 2>/dev/null | wc -l)" -lt "${ALBUS_TEST_WRONG_BUILDS:-99}" ] || { runs=new; built=locked; }
    [ "$(tail -1 "$versions" 2>/dev/null | cut -d' ' -f3)" = "$sent" ] \
      || { echo "$runs $built $sent" >> "$versions"; rm -f "$ALBUS_TEST_STATE/asked-$3"; } ;;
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

run() { # DRY_RUN value; the project is as it is before the release
  find "${ALBUS_TEST_STATE:?}" -mindepth 1 -delete
  again "$1"
}
again() { # DRY_RUN value; the project stays as the last run left it
  : > "$ALBUS_TEST_LOG"
  set +e
  PATH="$TEST_DIR/bin:$PATH" DRY_RUN=$1 bash "$UNDER_TEST" > "$OUTPUT" 2>&1
  STATUS=$?
  set -e
  if grep -q "$TOKEN" "$OUTPUT" "$ALBUS_TEST_LOG"; then echo 'FAIL: the access token reached the output or a command line' >&2; exit 1; fi
}
heal() { # function; its newest version runs, and its packages can be read, from now on
  sed '$s/^[^ ]* [^ ]*/new locked/' "$ALBUS_TEST_STATE/deployed-$1" > "$ALBUS_TEST_STATE/healed"
  mv "$ALBUS_TEST_STATE/healed" "$ALBUS_TEST_STATE/deployed-$1"
}
fail() { cat "$OUTPUT" >&2; echo "--- calls:" >&2; cat "$ALBUS_TEST_LOG" >&2; echo "FAIL: $1" >&2; exit 1; }
called() { grep -q -- "$1" "$ALBUS_TEST_LOG"; }
# Every read and change it made on the project, in order.
steps() {
  sed -nE -e 's/^supabase migration list .*/list/p' -e 's/^supabase db push .*/push/p' -e 's/^supabase db query .*/check/p' \
    -e 's/^supabase functions list .*/functions/p' -e 's/^supabase functions deploy ([a-z]+) .*/deploy \1/p' \
    -e 's/^curl .* -X POST .*\/functions\/v1\/([a-z]+) .*/probe \1/p' -e 's/^curl .* -X OPTIONS .*\/functions\/v1\/([a-z]+)$/runs \1/p' \
    -e 's/^curl .*\/functions\/([a-z]+)\/body$/packages \1/p' \
    "$ALBUS_TEST_LOG" | paste -sd, -
}
shown() { grep -q -- "$1" "$OUTPUT"; }
# Whether a function's newest version was built from main's files, all of them.
from_main() {
  local file sent=
  for file in deno.json deno.lock "$1/index.ts"; do sent="$sent+$(cksum < "$FIXTURE/supabase/functions/$file" | cut -d' ' -f1)"; done
  [ "$(tail -1 "$ALBUS_TEST_STATE/deployed-$1" | cut -d' ' -f3)" = "$sent" ]
}
expect_pass() {
  [ "$STATUS" -eq 0 ] || fail "$1"
  shown "$2" || fail "$1 (no '$2')"
  [ "$2" != "$DONE" ] || { from_main breakdown && from_main grade; } || fail "$1: what is live was not built from main"
}
expect_stop() {
  [ "$STATUS" -ne 0 ] || fail "$1 did not stop"
  shown "$2" || fail "$1 stopped for the wrong reason (wanted '$2')"
  ! grep -q -E '^(DRY RUN FINISHED|DONE:)' "$OUTPUT" || fail "$1 finished anyway"
}
no_deploy() { ! called 'functions deploy' || fail "$1: a function was deployed"; }
untouched() { ! called 'db push' || fail "$1: the database was changed"; no_deploy "$1"; }
probed() { called "-X POST .*functions/v1/$1 "; }
# A fault in breakdown must leave grade as it was.
grade_waits() { # function with the fault, case
  [ "$1" = grade ] || ! called 'functions deploy grade' || fail "$2: grade was deployed all the same"
}
database_once() { ! called 'db push' || fail "$1: the database was changed again"; }
export SUPABASE_ACCESS_TOKEN=$TOKEN
DONE='DONE: the database change is in place, and plans and marking run the code on main.'
NO_VERSION='405 from code that names no version, like that before this release'
# The reads before any change, and what is done with one function after another.
FIRST='list,check,functions,runs breakdown,packages breakdown,functions,runs grade,packages grade'
checks() { echo "functions,probe $1,runs $1,packages $1"; }
EACH=
for name in breakdown grade; do EACH="$EACH,deploy $name,$(checks $name)"; done
# The same, with one function that is built again because of its packages.
built_again() { # function
  sed "s/,deploy $1,$(checks "$1")/&,deploy $1,deploy $1,$(checks "$1")/" <<<"$EACH"
}

part_whole() {
  run 1
  expect_pass 'the preview' 'DRY RUN FINISHED'
  shown "Pending: $CHANGE" || fail 'the pending change was not shown'
  shown 'Now: test_plans_end=false history_stays=false tables_locked=false spare_rights_gone=false app_can_work=true students_can_reach=false' \
    || fail 'the database before the change was not shown'
  for name in breakdown grade; do
    shown "^$name: version 12 is live, sign-in check on\.$" || fail "the live $name was not shown"
    shown "^$name: asked for its own 405, it answers $NO_VERSION\.$" || fail "the preview did not ask $name"
    shown "$name: [1-9][0-9]* packages inside, 1 of them not the version in the lock file" \
      || fail "the package versions inside the live $name were not shown"
  done
  shown "\[dry run\] would apply $CHANGE" || fail 'the preview did not say it would apply the change'
  shown '\[dry run\] would send from main, one at a time: breakdown grade$' || fail 'the preview did not say what it would deploy'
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
  shown "Applied $CHANGE." || fail 'the change was not reported as applied'
  shown 'After: test_plans_end=true history_stays=true tables_locked=true spare_rights_gone=true app_can_work=true students_can_reach=false' \
    || fail 'the database was not checked after the change'
  for name in breakdown grade; do
    shown "^$name: version 13 is live, sign-in check on\.$" || fail "$name was not checked after its deploy"
    shown "$name: refuses a request with no sign-in (401)" || fail "$name was not probed"
    called "functions deploy $name --project-ref yqhzmgikkawxjzvdjvsf" || fail "$name was not deployed to the project"
    called "curl .*-X POST https://yqhzmgikkawxjzvdjvsf.supabase.co/functions/v1/$name " || fail "the $name probe went somewhere else"
    shown "^$name: version 13 answers\.$" || fail "it did not see whether the new $name answers"
    shown "$name: [1-9][0-9]* packages inside, each the version in the lock file" || fail "the package versions inside $name were not read back"
  done
  [ "$(steps)" = "$FIRST,push,list,check$EACH" ] || fail "wrong order: $(steps)"
  ! called 'secrets' || fail 'it touched the secrets'
  echo 'PASS: the real run applies and checks the change, then deploys and checks one function at a time'

  again 1
  expect_pass 'a preview once everything is in place' 'DRY RUN FINISHED'
  ! shown 'would apply' || fail 'it did not see that the database change is there'
  shown '^breakdown: asked for its own 405, it answers 405 from version 13\.$' || fail 'it did not show which version answers'
  untouched 'a preview once everything is in place'
  again 0
  expect_pass 'a second run' "$DONE"
  shown "The change $CHANGE is already applied." || fail 'a second run did not see the change applied'
  database_once 'a second run'
  [ "$(steps)" = "$FIRST,check$EACH" ] || fail "a second run did not send and check everything again: $(steps)"
  shown '^grade: version 13 answers\.$' || fail 'a second run did not take the version that Supabase kept'
  echo 'PASS: running it again leaves the database alone, and sends and checks both functions again'
}

part_refusals() {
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
  shown 'has the release PR been merged' || fail 'the refusal did not say what to check first'
  echo 'PASS: a changed migration or function source on main stops it before anything is touched'
}

part_database() {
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
}

part_before() {
  for name in breakdown grade; do
    ALBUS_TEST_FUNCTION_MISSING=$name run 0
    expect_stop "$name not live" "$name is not live on the project"
    untouched "$name not live"
  done
  for kind in gateway silent; do
    ALBUS_TEST_RUNS_BEFORE=$kind run 0
    expect_stop "a live function that can't be asked ($kind)" \
      'could not ask breakdown which version of it answers: its own answer would be 405, the last one was [0-9]*;'
    untouched "a live function that can't be asked ($kind)"
  done
  for kind in refused empty cut crash partial; do
    ALBUS_TEST_BUILT_BEFORE=$kind run 0
    expect_stop "a live function whose packages cannot be read ($kind)" 'could not read the package versions inside breakdown'
    untouched "a live function whose packages cannot be read ($kind)"
  done
  echo 'PASS: a function that is missing, gives no clear answer or has unreadable packages stops it before any change'

  for kind in broken unloaded crashing; do
    ALBUS_TEST_RUNS_BEFORE=$kind ALBUS_TEST_BUILT_BEFORE=empty run 0
    expect_pass "a live function that can't run ($kind)" "$DONE"
    [ "$(steps)" = 'list,check,functions,runs breakdown,functions,runs grade,push,list,check'"$EACH" ] || fail "a live function that can't run ($kind): $(steps)"
  done
  ALBUS_TEST_JWT_OFF_BEFORE=grade run 0
  expect_pass 'grade live without its sign-in check' "$DONE"
  shown '^grade: version 12 is live, sign-in check OFF\.$' || fail 'it did not show that the sign-in check was off'
  ALBUS_TEST_RUNS_BEFORE=new ALBUS_TEST_BUILT_BEFORE=one-off run 0
  expect_pass 'this code live before the database change, with another package version' "$DONE"
  echo "PASS: a live function that can't run, lacks its sign-in check or holds other packages is replaced"
}

part_deploys() {
  for name in breakdown grade; do
    ALBUS_TEST_DEPLOY_FAILS=$name run 0
    expect_stop "$name failing to deploy" "$name did not deploy"
    ! probed "$name" || fail "it went on after $name failed to deploy"
    grade_waits "$name" "$name failing to deploy"
    again 0
    expect_pass "a run after $name failed to deploy" "$DONE"
    database_once "a run after $name failed to deploy"
    for file in deno.json deno.lock; do
      # The packages inside are the right ones, by chance. That is not enough, in
      # the next run either.
      for time in run again; do
        ALBUS_TEST_NOT_SENT="$name $file" $time 0
        expect_stop "$name deployed without $file ($time)" "$name was deployed without $file"
        ! probed "$name" || fail "it went on after $name was deployed without $file"
        grade_waits "$name" "$name deployed without $file"
      done
      again 0
      expect_pass "a run that does send $file" "$DONE"
      shown "^$name: version 14 answers\.$" || fail "$name was not replaced by one deployed with $file"
    done
    ALBUS_TEST_JWT_OFF=$name run 0
    expect_stop "$name live without its check after the deploy" "$name is not live with its sign-in check on"
    ! probed "$name" || fail "it probed $name, which failed its check"
    grade_waits "$name" "$name live without its check after the deploy"
    ALBUS_TEST_THROTTLED=$name run 0
    expect_stop "$name throttled after the deploy" "$name is not live with its sign-in check on"
  done
  for time in run again; do
    ALBUS_TEST_BREAKDOWN_PROBE=200 $time 0
    expect_stop "breakdown answering a request with no sign-in ($time)" 'breakdown answered 200 to a request with no sign-in'
    grade_waits breakdown 'breakdown answering a request with no sign-in'
  done
  ALBUS_TEST_GRADE_PROBE=500 run 0
  expect_stop 'grade failing on a request with no sign-in' 'grade answered 500 to a request with no sign-in'
  echo 'PASS: a failed deploy, a file not sent, a function without its check, or a wrong answer stops it there, in the next run too'
}

part_answers() {
  for name in breakdown grade; do
    # It can't be loaded, started or run, says nothing, is answered for on the
    # way there, or the version before it goes on answering.
    for kind in broken unloaded crashing silent gateway stuck; do
      case "$kind" in
        broken) said="503, Supabase's BOOT_ERROR: it can't run" ;;
        unloaded) said="500, Supabase's LOAD_FUNCTION_ERROR: it can't run" ;;
        crashing) said="500, Supabase's WORKER_ERROR: it can't run" ;;
        silent) said=000 ;;
        gateway) said=405 ;;
        stuck) said=$NO_VERSION ;;
      esac
      ALBUS_TEST_RUNS=$kind ALBUS_TEST_RUNS_IN=$name run 0
      shown "^Not right yet: version 13 of $name does not answer: asked for its own 405, the last answer was $said\. Supabase builds it again now" \
        || fail "the new $name not answering ($kind) was not built again"
      expect_stop "$name not answering, built twice ($kind)" \
        "STOPPED: version 15 of $name does not answer: asked for its own 405, the last answer was $said, also after it was built again;"
      grade_waits "$name" "$name not answering, built twice ($kind)"
    done
    # Still so in the next run; then not, though nothing new was built.
    ALBUS_TEST_RUNS=stuck ALBUS_TEST_RUNS_IN=$name again 0
    expect_stop "$name still not answering" "STOPPED: version 17 of $name does not answer"
    grade_waits "$name" "$name still not answering"
    heal "$name"
    again 0
    expect_pass "a run once version 17 of $name answers" "$DONE"
    database_once "a run once version 17 of $name answers"
    shown "^$name: version 17 answers\.$" || fail "$name was built again without need"
    # It may be only the first build that doesn't answer.
    for kind in broken stuck; do
      ALBUS_TEST_RUNS=$kind ALBUS_TEST_RUNS_IN=$name ALBUS_TEST_WRONG_BUILDS=1 run 0
      expect_pass "$name answering once it is built again ($kind)" "$DONE"
      shown "^$name: version 15 answers\.$" || fail "$name was not built again ($kind)"
    done
    # The version before it can be this same release: deployed without the lock
    # file, and then with it.
    ALBUS_TEST_NOT_SENT="$name deno.lock" run 0
    expect_stop "$name deployed without the lock file" "$name was deployed without deno.lock"
    ALBUS_TEST_RUNS=stuck ALBUS_TEST_RUNS_IN=$name again 0
    expect_stop "an earlier $name of this release answering" "version 16 of $name does not answer: asked for its own 405, the last answer was 405 from version 13, also"
    grade_waits "$name" "an earlier $name of this release answering"
    ALBUS_TEST_DEPLOY_LOST=$name run 0
    expect_stop "$name never deployed, though the tool ended well" "version 12 of $name does not answer: asked for its own 405, the last answer was $NO_VERSION, also"
    grade_waits "$name" "$name never deployed, though the tool ended well"
    ALBUS_TEST_DEPLOY_LOST="$name 1" run 0
    expect_pass "$name not deployed the first time, though the tool ended well" "$DONE"
  done
  ALBUS_TEST_RUNS=late run 0
  expect_pass 'a new version that takes a moment to answer' "$DONE"
  [ "$(steps | grep -o 'runs breakdown' | wc -l | tr -d ' ')" = 4 ] || fail 'it did not wait for the new version'
  ! shown '^Not right yet' || fail 'it did not wait before building again'
  echo 'PASS: the version just deployed has to answer before the next function is touched; it gets a moment, and then one new build'
}

part_packages() {
  for name in breakdown grade; do
    # The first build has another package version in it, the next ones have not.
    ALBUS_TEST_BUILT=one-off ALBUS_TEST_BUILT_IN=$name ALBUS_TEST_WRONG_BUILDS=1 run 0
    expect_pass "$name built right the second time" "$DONE"
    shown "^Not right yet: version 13 of $name answers, but the package versions inside it are not confirmed\. Supabase builds it again now" \
      || fail "it did not say why $name is built again"
    shown "^$name: version 15 answers\.$" || fail "$name was not built again"
    [ "$(steps)" = "$FIRST,push,list,check$(built_again "$name")" ] || fail "$name built right the second time: $(steps)"
    # Wrong every time, it stops there. Another run replaces that version, even
    # though the files from main are the ones it was built from.
    ALBUS_TEST_BUILT=one-off ALBUS_TEST_BUILT_IN=$name run 0
    expect_stop "$name built with another package version, twice" \
      "STOPPED: version 15 of $name answers, but the package versions inside it are not confirmed, also after it was built again;"
    shown "$name holds package versions that are not in the lock file: standardwebhooks@1.4.2" || fail 'it did not name the package'
    from_main "$name" || fail "$name was left as it was built with a comment added"
    grade_waits "$name" "$name built with another package version, twice"
    again 0
    expect_pass "a run after $name was built with another package version" "$DONE"
    database_once "a run after $name was built with another package version"
    shown "^$name: version 17 answers\.$" || fail "the wrong $name was not replaced"
    [ "$(steps)" = "$FIRST,check$(built_again "$name")" ] || fail "a run after $name was built with another package version: $(steps)"
    # Building it again can break off. The wrong version is then still there, or
    # the one with a comment added is. The next run replaces either.
    for deploy in 2 3; do
      ALBUS_TEST_BUILT=one-off ALBUS_TEST_BUILT_IN=$name ALBUS_TEST_WRONG_BUILDS=1 ALBUS_TEST_DEPLOY_FAILS="$name $deploy" run 0
      expect_stop "$name breaking off in deploy $deploy" "$name did not deploy"
      [ "$deploy" = 2 ] || ! from_main "$name" || fail 'the case did not break off where it should'
      grade_waits "$name" "$name breaking off in deploy $deploy"
      again 0
      expect_pass "a run after $name broke off in deploy $deploy" "$DONE"
    done
  done
  for kind in refused empty cut crash partial torn; do
    ALBUS_TEST_BUILT=$kind run 0
    expect_stop "a deployed function whose packages cannot be read ($kind)" \
      'STOPPED: version 15 of breakdown answers, but the package versions inside it are not confirmed, also after it was built again;'
    grade_waits breakdown "a deployed function whose packages cannot be read ($kind)"
  done
  for kind in compressed marked; do
    ALBUS_TEST_BUILT=$kind run 0
    expect_pass "a function Supabase returns $kind" "$DONE"
  done
  echo 'PASS: both functions have to hold the packages in the lock file, all of them; one that does not is built again, in the next run too'
}

# Side by side, each part with its own project, calls and output.
PARTS=${*:-whole refusals database before deploys answers packages}
for part in $PARTS; do
  declare -F "part_$part" >/dev/null || { echo "FAIL: there is no part called $part" >&2; exit 1; }
  mkdir -p "$TEST_DIR/$part/state"
  (
    trap - EXIT
    export ALBUS_TEST_LOG="$TEST_DIR/$part/calls" ALBUS_TEST_STATE="$TEST_DIR/$part/state"
    OUTPUT="$TEST_DIR/$part/output"
    "part_$part"
    echo finished > "$TEST_DIR/$part/finished"
  ) > "$TEST_DIR/$part/said" 2>&1 &
done
wait
failed=
for part in $PARTS; do
  cat "$TEST_DIR/$part/said"
  [ -f "$TEST_DIR/$part/finished" ] || failed="$failed $part"
done
[ -z "$failed" ] || { echo "FAIL: these parts did not pass:$failed" >&2; exit 1; }
if [ $# -gt 0 ]; then echo "PASS: only these parts of the test were run: $PARTS"
else echo "PASS: $SCRIPT preview and real run, with every safeguard failing in turn."; fi
