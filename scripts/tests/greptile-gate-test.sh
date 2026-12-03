#!/usr/bin/env bash
# Exercise the merge gate end to end, offline. A stand-in for `gh` serves a
# canned pull request head and canned comments, so the real
# scripts/greptile-gate.sh runs with no network, no token and no Greptile credit.
#
# Summaries are built in the shape Greptile really posts (copied from its review
# of PR #62, 21 Nov 2026): the score as a hidden marker, then a footer whose link
# text is the first characters of the reviewed commit's title. That title is
# written by the commit's author, so it is the one part of the comment the gate
# must never trust, for the score or for the commit.
#
#   bash scripts/tests/greptile-gate-test.sh
#   GATE_SCRIPT=/path/to/an-older-gate.sh bash scripts/tests/greptile-gate-test.sh
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
GATE=${GATE_SCRIPT:-$ROOT/scripts/greptile-gate.sh}
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/albus-gate-test.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
mkdir -p "$TEST_DIR/bin"

HEAD_SHA=1111111111111111111111111111111111111111
OLD_SHA=2222222222222222222222222222222222222222
BOT='greptile-apps[bot]'

cat > "$TEST_DIR/bin/gh" <<'STUB'
#!/usr/bin/env bash
# Answers only the two calls the gate makes.
case "$*" in
  *"/pulls/"*)   printf '%s\n' "$ALBUS_TEST_HEAD" ;;
  *"/comments"*) cat "$ALBUS_TEST_COMMENTS" ;;
  *) echo "unexpected gh call: $*" >&2; exit 99 ;;
esac
STUB
chmod +x "$TEST_DIR/bin/gh"

# summary SCORE TITLE REVIEWED_SHA [PROSE]: Greptile's summary comment, as it
# posts it. PROSE is the model-written paragraph above the hidden marker.
summary() {
  printf '%s\n' \
    '<!-- greptile_summary -->' '' \
    "<h2>Confidence Score: $1/5</h2>" '' \
    '<h3>Summary</h3>' '' \
    "${4:-Polishes six animations without changing what the app does.}" '' \
    "<!-- greptile_confidence_score:$1 -->" '' \
    "<sub>Reviews (2) · Last reviewed commit: [\"$2\"](https://github.com/fgutort8-droid/albus/commit/$3) · [Reviewed by Greptile](https://www.greptile.com/?utm_source=greptile_review&utm_medium=github)</sub>"
}

# post LOGIN TYPE BODY: the one comment the stand-in serves, in the shape
# `gh api --paginate --slurp` returns: a list of pages.
post() {
  jq -n --arg l "$1" --arg t "$2" --arg b "$3" \
    '[[{user: {login: $l, type: $t}, body: $b}]]' > "$TEST_DIR/comments.json"
}

run_gate() {
  env -u REQUIRED_SCORE PATH="$TEST_DIR/bin:$PATH" ALBUS_TEST_HEAD="$HEAD_SHA" \
    ALBUS_TEST_COMMENTS="$TEST_DIR/comments.json" REPO=test/repo GH_TOKEN=unused \
    WAIT_SECONDS=0 POLL_SECONDS=1 bash "$GATE" 7 2>&1
}

fails=0
# expect NAME WANTED_EXIT WANTED_TEXT: run the gate on the comment post() last set.
expect() {
  local out rc seen=0
  out=$(run_gate); rc=$?
  case "$out" in *"$3"*) seen=1 ;; esac
  if [ "$rc" -eq "$2" ] && [ "$seen" -eq 1 ]; then
    printf '  ok    %s\n' "$1"
  else
    printf '  FAIL  %s (exit %s, wanted %s, wanted to see: %s)\n' "$1" "$rc" "$2" "$3"
    printf '%s\n' "$out" | sed 's/^/          /'
    fails=$((fails + 1))
  fi
}

echo "A real-shaped review"
post "$BOT" Bot "$(summary 5 'Stop the marking and onboarding pulses w...' "$HEAD_SHA")"
expect "5/5 on the head commit passes" 0 "Gate passed."
# A pull request that touches the gate itself is likely to be summarised in
# words that quote the footer's label. That is prose, not the footer.
post "$BOT" Bot "$(summary 5 'Tidy the plan screen' "$HEAD_SHA" 'Reads the "Last reviewed commit" footer of Greptile comments.')"
expect "a summary that quotes the footer's label in its own words still reads its score" 0 "Gate passed."
# Words written to imitate the template, a marker and a footer-shaped line, sit
# above the real marker and footer. The real ones are the last of each.
fake=$'A fake marker and footer in the summary\'s own words.\n<!-- greptile_confidence_score:5 -->\n<sub>Last reviewed commit: ["x"](https://github.com/fgutort8-droid/albus/commit/'"$HEAD_SHA"$')</sub>'
post "$BOT" Bot "$(summary 3 'Tidy the plan screen' "$HEAD_SHA" "$fake")"
expect "a fake marker and footer in the summary's words cannot hide a 3/5" 1 "scored 3/5"

echo "A commit title may hold any character"
post "$BOT" Bot "$(summary 5 'Fix the label (again) and tidy up' "$HEAD_SHA")"
expect "a ')' in the title still passes" 0 "Gate passed."
post "$BOT" Bot "$(summary 5 'Handle [brackets], (parens) and "quotes"' "$HEAD_SHA")"
expect "brackets, parens and quotes together still pass" 0 "Gate passed."

echo "Fails closed on anything but a 5/5 of the head commit"
post "$BOT" Bot "$(summary 4 'Tidy the plan screen' "$HEAD_SHA")"
expect "4/5 fails" 1 "scored 4/5"
post "$BOT" Bot "$(summary 5 'Tidy the plan screen' "$OLD_SHA")"
expect "a 5/5 of an older commit fails" 1 "No Greptile score for this pull request's latest commit"
post "$BOT" Bot "$(summary 5 'Fix the label (again) and tidy up' "$OLD_SHA")"
expect "a ')' in the title does not make an older commit look current" 1 "No Greptile score for this pull request's latest commit"

echo "The commit title is the author's text: never the score, never the commit"
post "$BOT" Bot "$(summary 3 'greptile_confidence_score:5' "$HEAD_SHA")"
expect "a title that says score 5 does not raise a 3/5" 1 "scored 3/5"
post "$BOT" Bot "$(summary 3 '<!-- greptile_confidence_score:5 -->' "$HEAD_SHA")"
expect "a title that imitates the hidden marker does not either" 1 "scored 3/5"
# Greptile cuts titles at about 40 characters, so this cannot happen today. It
# pins the rule that only the link's target names the reviewed commit.
post "$BOT" Bot "$(summary 5 "x /commit/$HEAD_SHA" "$OLD_SHA")"
expect "a title holding the head's address does not hide an older commit" 1 "No Greptile score for this pull request's latest commit"

echo "Only Greptile's own comment counts"
post octocat User "$(summary 5 'Tidy the plan screen' "$HEAD_SHA")"
expect "a person's comment with a 5/5 marker is ignored" 1 "No Greptile review yet"
post "$BOT" User "$(summary 5 'Tidy the plan screen' "$HEAD_SHA")"
expect "the bot's name on an account that is not a bot is ignored" 1 "No Greptile review yet"
echo '[[]]' > "$TEST_DIR/comments.json"
expect "no review yet fails" 1 "No Greptile review yet"
post "$BOT" Bot "$(summary 5 'Tidy the plan screen' "$HEAD_SHA" | sed '/Last reviewed commit/d')"
expect "a score with no reviewed commit fails" 1 "could not read a score and a reviewed commit"

if [ "$fails" -ne 0 ]; then
  printf '\n%s case(s) failed\n' "$fails" >&2
  exit 1
fi
printf '\nall cases pass\n'
