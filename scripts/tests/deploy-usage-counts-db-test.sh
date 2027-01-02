#!/usr/bin/env bash
# Run the 1 Jan 2027 usage-counts script's exact read-only query against a real
# database rebuilt from every migration (CI's local Supabase stack), and its
# undo file with it. The script's own test fakes the CLI, so only this proves
# the SQL itself. Everything sits in transactions that are rolled back, and each
# planted fault must change exactly its own answer.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRIPT=deploy-usage-counts-2027-01-01.sh
PROJECT=$(sed -nE 's/^project_id = "([^"]+)"/\1/p' "$ROOT/supabase/config.toml")
DB_CONTAINER=${ALBUS_DB_CONTAINER:-supabase_db_$PROJECT}
fail() { echo "FAIL: $1" >&2; exit 1; }

# A dated script pins the database changes it was reviewed with. The pin has to
# be that of the migrations up to its own, whatever came later. Once main moves
# on, the script refuses to run, and there is nothing left to test.
CHANGE_VERSION=$(sed -n 's/^CHANGE=//p' "$ROOT/scripts/$SCRIPT")
pinned=$(sed -n 's/^MIGRATIONS_DIGEST=//p' "$ROOT/scripts/$SCRIPT")
read -r actual later < <(cd "$ROOT" && python3 - "$CHANGE_VERSION" <<'PY'
from pathlib import Path
import hashlib,sys
h=hashlib.sha256(); later=0
for p in sorted(Path('supabase/migrations').glob('*.sql')):
    if p.name.split('_')[0]>sys.argv[1]: later+=1
    else: h.update(p.name.encode()+b'\0'+p.read_bytes()+b'\0')
print(h.hexdigest(),later)
PY
)
[ -n "$CHANGE_VERSION" ] && [ "$pinned" = "$actual" ] \
  || fail "the digest in $SCRIPT is not that of the migrations up to its own"
if [ "$later" != 0 ]; then
  echo "SKIP $SCRIPT database check: main has $later later migration(s), so the script no longer runs"
  exit 0
fi

SQL=$(sed -n '/^cat > "\$STAGE\/state.sql" <<.SQL.$/,/^SQL$/p' "$ROOT/scripts/$SCRIPT" | sed '1d;$d')
[ "$(head -1 <<<"$SQL")" = select ] && [ "$(tr -cd ';' <<<"$SQL" | wc -c | tr -d ' ')" = 1 ] \
  || fail "could not find the script's single select in $SCRIPT"
docker inspect "$DB_CONTAINER" >/dev/null 2>&1 || fail "no database container $DB_CONTAINER; run supabase start first"
db() { docker exec -i "$DB_CONTAINER" psql -U postgres -d postgres -X -q -A -t -x -F '=' -v ON_ERROR_STOP=1; }
answers() { grep -E '^[a-z_]+=(t|f)$' | sort | xargs; }
# A file without its own begin and commit, so that it can be rolled back here.
inside() { sed -e '/^begin;$/d' -e '/^commit;$/d' "$ROOT/$1"; }
# The script's query, alone or after a fault whose own output is discarded, with
# the whole transaction rolled back.
query() { printf '%s\n' "$SQL" | db | answers; }
with() { { echo 'begin;'; echo 'set local client_min_messages = warning;'; echo '\o /dev/null'; printf '%s\n' "$1"; echo '\o'; printf '%s\n' "$SQL"; echo "${END:-rollback;}"; } | db | answers; }
# The answers alone are not enough: psql has to finish without an error too.
expect() { # label, what the answers must be, the command that asks
  local label=$1 wanted=$2 got; shift 2
  got=$("$@") || fail "$label: the database stopped with an error, after '$got'"
  [ "$got" = "$wanted" ] || fail "$label: got '$got', expected '$wanted'"
  echo "PASS: $label"
}

UNDO=$(inside scripts/undo-usage-counts-2027-01-01.sql)
CHANGE=$(inside supabase/migrations/20261231200000_usage_counts_by_index.sql)
BEFORE='counting_works=t counts_as_before=t counts_as_reviewed=f others_can_reach=f reader_present=f server_can_count=t settings_kept=t'
AFTER='counting_works=t counts_as_before=f counts_as_reviewed=t others_can_reach=f reader_present=t server_can_count=t settings_kept=t'
# This test itself: right answers followed by an error must not pass.
late=$( (END='rollback; select 1/0;' expect 'an error after the answers' "$AFTER" with 'select 1;') 2>&1 || true)
grep -q '^FAIL: an error after the answers: the database stopped with an error' <<<"$late" \
  || fail 'an error after the right answers was not noticed'
expect 'the migrated database, with the exact query the script sends' "$AFTER" query
expect 'the undo file puts back what was there before the change' "$BEFORE" \
  with "$UNDO"
expect 'the change applies on top of that again' "$AFTER" \
  with "$UNDO
$CHANGE"

expect 'one function with other code' "${AFTER/counts_as_reviewed=t/counts_as_reviewed=f}" \
  with "create or replace function private.ai_attempt_count(p_uid uuid, p_kind text, p_since interval) returns integer language sql stable security definer set search_path = '' as 'select 0';"
expect 'before the change, one function with other code' "${BEFORE/counts_as_before=t/counts_as_before=f}" \
  with "$UNDO
create or replace function private.ai_attempt_count(p_uid uuid, p_kind text, p_since interval) returns integer language sql stable security definer set search_path = '' as 'select 0';"
expect 'the new function without its closed search path' "${AFTER/settings_kept=t/settings_kept=f}" \
  with 'alter function private.student_ai_usage(uuid, interval) reset search_path;'
expect 'a function run with the rights of whoever calls it' "${AFTER/settings_kept=t/settings_kept=f}" \
  with 'alter function public.ai_spend_count(uuid, text, interval) security invoker;'
expect 'a function that may change what it reads' "${AFTER/settings_kept=t/settings_kept=f}" \
  with 'alter function private.ai_account_cost(uuid, interval) volatile;'
expect 'a count the server may no longer ask for' "${AFTER/server_can_count=t/server_can_count=f}" \
  with 'revoke execute on function public.ai_spend_count(uuid, text, interval) from service_role;'
expect 'a count open to signed-in students' "${AFTER/others_can_reach=f/others_can_reach=t}" \
  with 'grant execute on function public.ai_window_resets_at(uuid, text, interval) to authenticated;'
expect 'the new function open to the server' "${AFTER/others_can_reach=f/others_can_reach=t}" \
  with 'grant execute on function private.student_ai_usage(uuid, interval) to service_role;'
expect 'the database afterwards, unchanged by all this' "$AFTER" query
echo "PASS: $SCRIPT database check and undo file, on a real database, with every fault caught."
