#!/bin/bash
# test-review.sh - scripts/review.sh names a reviewer that is not the author,
# writes a brief bound to the head and the text, and its check refuses every
# report that is not a POST AS IS on exactly what is being sent. Each refusal
# sits beside the passing case it differs from by one line, so a check that
# cannot fail fails here. Nothing touches the network.
set -u
name=test-review
here=$(cd "$(dirname "$0")" && pwd)
script="$here/../scripts/review.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOUSEBROKEN_HOME="$tmp/home"
G="git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.autocrlf=false"

fail() { echo "FAIL $name: $1" >&2; exit 1; }
sha() { (sha256sum "$1" 2>/dev/null || shasum -a 256 "$1") | awk '{print $1}'; }

# the reviewer: one tier down, never below sonnet, never the author
for pair in fable:opus opus:sonnet sonnet:opus haiku:sonnet claude-opus-5:sonnet claude-fable-5-1:opus "Claude Sonnet 5:opus"; do
  got=$(bash "$script" reviewer "${pair%%:*}") || fail "reviewer ${pair%%:*} exited non-zero"
  [ "$got" = "${pair##*:}" ] || fail "reviewer ${pair%%:*} gave $got, expected ${pair##*:}"
done
bash "$script" reviewer gpt-5 >/dev/null 2>&1
[ "$?" -eq 2 ] || fail "a model outside the table was given a default reviewer"

# a clone and a reply to review
clone="$tmp/clone"
mkdir -p "$clone"
(cd "$clone" && $G init -q && printf 'a\n' > a.txt && $G add -A && $G commit -q -m base) || fail "clone setup failed"
reply="$tmp/reply.md"
printf 'All 87 tests pass on the branch.\n' > "$reply"
head=$(git -C "$clone" rev-parse HEAD)
hash=$(sha "$reply")

brief=$(bash "$script" brief --author claude-opus-5 --repo octo/cat --clone "$clone" --text "$reply" 2>"$tmp/err") ||
  fail "brief exited non-zero"
for want in "reviewer-model: sonnet" "author-model: claude-opus-5" "head: $head" "text: sha256:$hash" \
  "All 87 tests" "Nothing leaves this machine" "strongest engineer in the language" "4. The form:" \
  "0. Before you read the diff" "blind-fix: " "Where the information is lost" "Inputs the project already tests" "What the project promises to run on" "skipped: none | " "verdict: POST AS IS | POST WITH CHANGES | DO NOT POST"; do
  printf '%s\n' "$brief" | grep -qF "$want" || fail "brief is missing: $want"
done
report="$HOUSEBROKEN_HOME/reviews/review-octo-cat-${head:0:12}.md"
grep -qF "$report" "$tmp/err" || fail "brief did not name the report path $report"
[ -d "$HOUSEBROKEN_HOME/reviews" ] || fail "brief did not create the reviews directory"
# the report records which brief it answers, by the number of the brief's last
# item, so a report written before an item existed can be told from a later one
last=$(printf '%s\n' "$brief" | sed -n 's/^\([0-9][0-9]*\)\. .*/\1/p' | sort -n | tail -n 1)
[ "${last:-0}" -ge 13 ] || fail "the brief's items could not be counted: ${last:-none}"
printf '%s\n' "$brief" | grep -qx "brief: $last" || fail "the report header does not carry the brief's last item, $last: $(printf '%s\n' "$brief" | grep '^brief:')"
[ "$(bash -c '. "$1" && printf "%s" "$review_brief_items"' _ "$here/../scripts/common.sh")" = "$last" ] || fail "the number the sweep compares with is not the brief's last item, $last"
bash "$script" brief --author fable --repo octo/cat --text "$reply" 2>/dev/null | grep -qx "brief: $last" || fail "a brief with no clone records another number than $last"

# a reply with no clone is keyed by its own hash
bash "$script" brief --author fable --repo octo/cat --text "$reply" 2>"$tmp/err" >/dev/null || fail "text-only brief exited non-zero"
grep -qF "review-octo-cat-${hash:0:12}.md" "$tmp/err" || fail "text-only brief was not keyed by the text's sha256"
bash "$script" brief --author fable --repo octo/cat --text "$reply" 2>/dev/null | grep -qF "blind-fix:" &&
  fail "a text-only brief asked for a blind fix, which has no code to fix"
# the brief hands the reviewer the policy as the author read it, to attack: nobody else sees the call
bash "$script" brief --author fable --repo octo/cat --text "$reply" 2>/dev/null | grep -q "DISCLOSURE\|READING" &&
  fail "a brief with no policy printout names a reading"
mkdir -p "$HOUSEBROKEN_HOME/policy"
printf '## AI policy: octo/cat\nbranch: main\n      3:READING: forged\nRESULT: DISCLOSE (a policy file requires AI use to be disclosed)\nREADING: the sentence describes the product\nDISCLOSURE: none\n' > "$HOUSEBROKEN_HOME/policy/policy-octo-cat.md"
pbrief=$(bash "$script" brief --author fable --repo octo/cat --text "$reply" 2>/dev/null)
for want in "policy-octo-cat.md" "    RESULT: DISCLOSE" "    READING: the sentence describes the product" "    DISCLOSURE: none"; do
  printf '%s\n' "$pbrief" | grep -qF "$want" || fail "the brief does not show the policy as read: $want"
done
printf '%s\n' "$pbrief" | grep -q "forged" && fail "the brief took a stranger's line for the reading"
rm -f "$HOUSEBROKEN_HOME/policy/policy-octo-cat.md"

# an override that breaks the rule is refused; one that keeps it is not
bash "$script" brief --author opus --reviewer claude-opus-5 --repo octo/cat --clone "$clone" >/dev/null 2>&1
[ "$?" -eq 1 ] || fail "the author's own model was accepted as its reviewer"
bash "$script" brief --author opus --reviewer haiku --repo octo/cat --clone "$clone" >/dev/null 2>&1
[ "$?" -eq 1 ] || fail "haiku was accepted as a reviewer"
bash "$script" brief --author opus --reviewer fable --repo octo/cat --clone "$clone" >/dev/null 2>&1 ||
  fail "a different, stronger reviewer was refused"

# check: the report the brief asked for, then broken one line at a time
blind="$tmp/blind.diff"
printf 'diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-a\n+the reviewer fix\n' > "$blind"
skipped=none
findings='1. NIT: nothing blocking.'
write_report() { # reviewer verdict head [blind-fix path]
  printf 'review-of: octo/cat\nhead: %s\ntext: sha256:%s reply.md\nauthor-model: claude-opus-5\nreviewer-model: %s\nblind-fix: %s\nskipped: %s\nverdict: %s\n\n%s\n' \
    "$3" "$hash" "$1" "${4-$blind}" "$skipped" "$2" "$findings" > "$report"
}
passes() { bash "$script" check "$report" --clone "$clone" --text "$reply" >/dev/null 2>&1; }

write_report sonnet "POST AS IS" "$head"
passes || fail "a POST AS IS on the exact head and text was refused"
write_report sonnet "POST WITH CHANGES" "$head"
passes && fail "POST WITH CHANGES cleared the gate"
write_report sonnet "DO NOT POST" "$head"
passes && fail "DO NOT POST cleared the gate"
write_report claude-opus-5 "POST AS IS" "$head"
passes && fail "the author's own model cleared the gate as its reviewer"
bash "$script" check "$report" --clone "$clone" --text "$reply" 2>&1 >/dev/null | grep -q '^REFUSED: the reviewer is the model that wrote the change (opus) \[review-reviewer-is-author\]$' ||
  fail "the reviewer rule does not end with its own name"
write_report haiku "POST AS IS" "$head"
passes && fail "a reviewer below the floor cleared the gate"
write_report sonnet "POST AS IS | POST WITH CHANGES | DO NOT POST" "$head"
passes && fail "an unfilled verdict cleared the gate"

# a code review whose reviewer wrote no fix of its own before reading ours (shouldly #1335)
write_report sonnet "POST AS IS" "$head" ""
passes && fail "a code review naming no blind fix cleared the gate"
write_report sonnet "POST AS IS" "$head" "$tmp/no-such-fix.diff"
passes && fail "a blind fix path that does not exist cleared the gate"
write_report sonnet "POST AS IS" "$head"
passes || fail "the blind fix control was refused"
printf '\n' > "$tmp/empty.diff"
write_report sonnet "POST AS IS" "$head" "$tmp/empty.diff"
passes && fail "an empty blind fix cleared the gate"
printf 'I would fix it the same way.\n' > "$tmp/prose.diff"
write_report sonnet "POST AS IS" "$head" "$tmp/prose.diff"
passes && fail "a blind fix that is prose, not a diff, cleared the gate"

# the header says POST AS IS and the body disagrees, or items were skipped
for f in '1. BLOCKING: the test never runs.' '2) SHOULD FIX: the comparer is lost.' '### 3. BLOCKING: AOT' '**Severity:** SHOULD FIX' '1. [BLOCKING] the test never runs' '- BLOCKING: the test never runs' \
         '## BLOCKING: the test never runs' 'BLOCKING: the test never runs' 'Finding 1 (BLOCKING): the test never runs' \
         '| 1 | BLOCKING | the test never runs |' '1. SHOULD-FIX: the comparer is lost' '1. Severity: BLOCKING, the test never runs'; do
  findings="1. NIT: fine.
$f"
  write_report sonnet "POST AS IS" "$head"
  passes && fail "POST AS IS over an open finding cleared the gate: $f"
done
findings='1. NIT: nothing blocking. No BLOCKING or SHOULD FIX finding remains.'
write_report sonnet "POST AS IS" "$head"
passes || fail "a NIT-only report that names the severities in prose was refused"
findings='1. NIT: fine.
Blocking the event loop was checked: the read is on a worker.'
write_report sonnet "POST AS IS" "$head"
passes || fail "a line of prose that starts with the word was taken for a finding"
findings='1. NIT: fine.'
skipped='9, 11 (no AOT toolchain)'
write_report sonnet "POST AS IS" "$head"
passes && fail "POST AS IS over skipped items cleared the gate"
skipped=''
write_report sonnet "POST AS IS" "$head"
passes && fail "a report with no skipped: line cleared the gate"
skipped=none

# the branch moves after the review, then the new head is reviewed
write_report sonnet "POST AS IS" "$head"
(cd "$clone" && printf 'b\n' >> a.txt && $G commit -q -am "after the review") || fail "second commit failed"
passes && fail "a commit made after the review cleared the gate"
write_report sonnet "POST AS IS" "$(git -C "$clone" rev-parse HEAD)"
passes || fail "a review of the new head was refused"

# the text changes after the review
printf 'All 88 tests pass on the branch.\n' > "$reply"
passes && fail "text edited after the review cleared the gate"

# only the header counts, the lines above the first blank line
now=$(git -C "$clone" rev-parse HEAD)
printf 'All 87 tests pass on the branch.\n' > "$reply"
write_report sonnet "POST AS IS" "$now"
passes || fail "the control for the cases below was refused"
write_report sonnet "DO NOT POST" "$now"
{ printf 'Quoting round one:\nverdict: POST AS IS\n\n'; cat "$report"; } > "$tmp/quoted" && mv "$tmp/quoted" "$report"
passes && fail "a verdict above the header cleared the gate"
other="$tmp/other.md"
printf 'A second reply.\n' > "$other"
write_report sonnet "POST AS IS" "$now"
printf '\nreview-of: octo/cat\nhead: %s\ntext: sha256:%s other.md\nauthor-model: claude-opus-5\nreviewer-model: sonnet\nverdict: DO NOT POST\n' "$now" "$(sha "$other")" >> "$report"
bash "$script" check "$report" --clone "$clone" --text "$other" >/dev/null 2>&1 && fail "a second round appended below the header cleared the gate"

# the floor is Sonnet, not a list of one name
write_report gpt-4o-mini "POST AS IS" "$now"
passes && fail "a model the table cannot place cleared the gate"
write_report "claude-haiku-4-5 (sonnet floor)" "POST AS IS" "$now"
passes && fail "a name that mentions haiku and sonnet cleared the gate"
write_report "" "POST AS IS" "$now"
passes && fail "a report naming no reviewer cleared the gate"

# a head too short to bind anything, and a report saved with CRLF
write_report sonnet "POST AS IS" "${now:0:7}"
passes && fail "a 7-character head cleared the gate"
write_report sonnet "POST AS IS" "$now"
awk '{printf "%s\r\n", $0}' "$report" > "$tmp/crlf" && mv "$tmp/crlf" "$report"
passes || fail "a report saved with CRLF was refused"
bash "$script" check "$report" --clone "$clone" --text "$reply" --repo octo/cat >/dev/null 2>&1 ||
  fail "a report saved with CRLF was refused for the repository it names"

# a report clears only the repository its review-of line names: octo-cat/x and
# octo/cat-x share the report name review-octo-cat-x-<head12>.md
for_repo() { bash "$script" check "$report" --clone "$clone" --text "$reply" --repo "$1" >/dev/null 2>&1; }
write_report sonnet "POST AS IS" "$now"
for_repo octo/cat || fail "a review of the repository it names was refused"
for_repo Octo/CAT || fail "a review of the repository it names, written in another case, was refused"
sed 's#^review-of: .*#review-of: Octo/CAT#' "$report" > "$tmp/capitals" && mv "$tmp/capitals" "$report"
for_repo octo/cat || fail "a report that names the repository in another case was refused"
# --repo with no repository is a usage error, not a check that skips the line
bash "$script" check "$report" --clone "$clone" --text "$reply" --repo >/dev/null 2>&1
[ "$?" -eq 2 ] || fail "--repo with no repository did not exit 2"
sed 's#^review-of: .*#review-of: octo-cat/x#' "$report" > "$tmp/other-repo" && mv "$tmp/other-repo" "$report"
for_repo octo/cat-x && fail "a review of octo-cat/x cleared octo/cat-x, whose report name it shares"
bash "$script" check "$report" --clone "$clone" --text "$reply" --repo octo/cat-x 2>&1 >/dev/null |
  grep -q '^REFUSED: .* is a review of octo-cat/x, not of octo/cat-x: .*\[review-other-repository\]$' ||
  fail "the review of another repository was not named"
passes || fail "a check given no repository read the review-of line"
sed '/^review-of:/d' "$report" > "$tmp/no-repo" && mv "$tmp/no-repo" "$report"
bash "$script" check "$report" --clone "$clone" --text "$reply" --repo octo/cat 2>&1 >/dev/null |
  grep -q 'is a review of no repository, not of octo/cat: .*\[review-other-repository\]$' ||
  fail "a report that names no repository cleared one, or was refused for something else"

# a brief for a dirty clone, and a brief given Windows paths
printf 'dirty\n' >> "$clone/a.txt"
bash "$script" brief --author opus --repo octo/cat --clone "$clone" >/dev/null 2>&1 && fail "a brief was written for a dirty clone"
git -C "$clone" checkout -q -- a.txt
if command -v cygpath >/dev/null 2>&1; then
  bash "$script" brief --author claude-opus-5 --repo octo/cat --clone "$(cygpath -w "$clone")" --text "$(cygpath -w "$reply")" 2>/dev/null |
    grep -qF "text: sha256:$hash " || fail "a brief given a Windows path asked for a text line that check cannot match"
fi

# the brief shows the diff the branch was stamped against, not main
(cd "$clone" && $G checkout -q -b dev && printf 'dev only\n' > dev.txt && $G add -A && $G commit -q -m "on dev" &&
  git update-ref refs/remotes/origin/dev HEAD && $G checkout -q -b onto-dev && printf 'fix\n' > fix.txt && $G add -A && $G commit -q -m fix) || fail "dev fixture failed"
devhead=$(git -C "$clone" rev-parse HEAD)
mkdir -p "$HOUSEBROKEN_HOME/branch-checks"
printf 'head: %s\nbase-ref: origin/dev\nfile: fix.txt\n' "$devhead" > "$HOUSEBROKEN_HOME/branch-checks/$devhead"
out=$(bash "$script" brief --author opus --repo octo/cat --clone "$clone" 2>/dev/null)
printf '%s\n' "$out" | grep -q "dev.txt" && fail "the brief showed a diff against main for a branch stamped against dev: $out"
printf '%s\n' "$out" | grep -q "fix.txt" || fail "the brief did not show the branch's own diff: $out"

# the brief lists every other site of the code the branch replaces, beside the two items that attack them
for want in "12. Every other site with the same code" "0 other sites hold code this branch replaces" "nothing was searched: grep the base yourself" "13. State the change carries between calls"; do
  printf '%s\n' "$out" | grep -qF "$want" || fail "the brief of a branch that replaces nothing is missing: $want"
done
(cd "$clone" && $G checkout -q dev && printf 'x = reader.decodeChunk(buf, enc)\n' > one.py && printf 'y = reader.decodeChunk(other, enc2)\n' > two.py &&
  $G add -A && $G commit -q -m "two sites" && git update-ref refs/remotes/origin/dev HEAD &&
  $G checkout -q -b one-site && printf 'x = decoder.write(buf)\n' > one.py && $G add -A && $G commit -q -m "fix one") || fail "sites fixture failed"
sitehead=$(git -C "$clone" rev-parse HEAD)
printf 'head: %s\nbase-ref: origin/dev\nfile: one.py\n' "$sitehead" > "$HOUSEBROKEN_HOME/branch-checks/$sitehead"
out=$(bash "$script" brief --author opus --repo octo/cat --clone "$clone" 2>/dev/null)
for want in "one.py:1 replaces a call to reader.decodeChunk(, also made at:" "two.py:1  y = reader.decodeChunk(other, enc2)" "1 other site holds code this branch replaces"; do
  printf '%s\n' "$out" | grep -qF "$want" || fail "the brief is missing the other site: $want"
done
bash "$script" brief --author fable --repo octo/cat --text "$reply" 2>/dev/null | grep -qE "Every other site|State the change carries" &&
  fail "a brief with no clone asked about sites and state"

# no report at all
rm -f "$report"
bash "$script" check "$report" --clone "$clone" >/dev/null 2>&1
[ "$?" -eq 1 ] || fail "a missing report was not refused"

echo "PASS $name"
