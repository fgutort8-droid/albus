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

# A dated script pins the database changes it was reviewed with. Once main
# moves on, the script refuses to run, and there is nothing left to test.
pinned=$(sed -n 's/^MIGRATIONS_DIGEST=//p' "$ROOT/scripts/$SCRIPT")
actual=$(cd "$ROOT" && python3 - <<'PY'
from pathlib import Path
import hashlib
h=hashlib.sha256()
for p in sorted(Path('supabase/migrations').glob('*.sql')): h.update(p.name.encode()+b'\0'+p.read_bytes()+b'\0')
print(h.hexdigest())
PY
)
if [ "$pinned" != "$actual" ]; then
  echo "SKIP $SCRIPT database check: the migrations have changed since this one-time change was reviewed"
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
# The fault runs first, its own output discarded, and the whole transaction is
# rolled back.
with() { { echo 'begin;'; echo 'set local client_min_messages = warning;'; echo '\o /dev/null'; printf '%s\n' "$1"; echo '\o'; printf '%s\n' "$SQL"; echo 'rollback;'; } | db | answers; }
expect() { # label, the answers, what they must be
  [ "$2" = "$3" ] || fail "$1: got '$2', expected '$3'"
  echo "PASS: $1"
}


UNDO=$(inside scripts/undo-usage-counts-2027-01-01.sql)
CHANGE=$(inside supabase/migrations/20261231200000_usage_counts_by_index.sql)
BEFORE='counting_works=t counts_as_before=t counts_as_reviewed=f others_can_reach=f reader_present=f server_can_count=t settings_kept=t'
AFTER='counting_works=t counts_as_before=f counts_as_reviewed=t others_can_reach=f reader_present=t server_can_count=t settings_kept=t'
expect 'the migrated database, with the exact query the script sends' "$(printf '%s\n' "$SQL" | db | answers)" "$AFTER"
expect 'the undo file puts back what was there before the change' "$(with "$UNDO")" "$BEFORE"
expect 'the change applies on top of that again' "$(with "$UNDO
$CHANGE")" "$AFTER"

expect 'one function with other code' \
  "$(with "create or replace function private.ai_attempt_count(p_uid uuid, p_kind text, p_since interval) returns integer language sql stable security definer set search_path = '' as 'select 0';")" \
  "${AFTER/counts_as_reviewed=t/counts_as_reviewed=f}"
expect 'before the change, one function with other code' \
  "$(with "$UNDO
create or replace function private.ai_attempt_count(p_uid uuid, p_kind text, p_since interval) returns integer language sql stable security definer set search_path = '' as 'select 0';")" \
  "${BEFORE/counts_as_before=t/counts_as_before=f}"
expect 'the new function without its closed search path' \
  "$(with 'alter function private.student_ai_usage(uuid, interval) reset search_path;')" "${AFTER/settings_kept=t/settings_kept=f}"
expect 'a function run with the rights of whoever calls it' \
  "$(with 'alter function public.ai_spend_count(uuid, text, interval) security invoker;')" "${AFTER/settings_kept=t/settings_kept=f}"
expect 'a function that may change what it reads' \
  "$(with 'alter function private.ai_account_cost(uuid, interval) volatile;')" "${AFTER/settings_kept=t/settings_kept=f}"
expect 'a count the server may no longer ask for' \
  "$(with 'revoke execute on function public.ai_spend_count(uuid, text, interval) from service_role;')" "${AFTER/server_can_count=t/server_can_count=f}"
expect 'a count open to signed-in students' \
  "$(with 'grant execute on function public.ai_window_resets_at(uuid, text, interval) to authenticated;')" "${AFTER/others_can_reach=f/others_can_reach=t}"
expect 'the new function open to the server' \
  "$(with 'grant execute on function private.student_ai_usage(uuid, interval) to service_role;')" "${AFTER/others_can_reach=f/others_can_reach=t}"
expect 'the database afterwards, unchanged by all this' "$(printf '%s\n' "$SQL" | db | answers)" "$AFTER"
echo "PASS: $SCRIPT database check and undo file, on a real database, with every fault caught."
