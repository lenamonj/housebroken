#!/bin/bash
# test-file-pr.sh - checks that scripts/file-pr.sh refuses. Every case here runs
# with FILE_PR_DRY=1 and every case exits before gh pr create, so nothing is
# ever filed.
set -u
name="file-pr.sh"
here=$(cd "$(dirname "$0")" && pwd)
export PATH="$here/stubs:$PATH"
script="$here/../scripts/file-pr.sh"
HOUSEBROKEN_HOME=$(mktemp -d)
export HOUSEBROKEN_HOME FILE_PR_DRY=1
trap 'cd / && rm -rf "$HOUSEBROKEN_HOME"' EXIT
G="git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false"

fail() { echo "FAIL $name: $1" >&2; exit 1; }
sha() { (sha256sum "$1" 2>/dev/null || shasum -a 256 "$1") | awk '{print $1}'; }

# a filing runs from the clone it files
clone="$HOUSEBROKEN_HOME/clone"
mkdir -p "$clone"
(cd "$clone" && $G init -q && $G commit -q --allow-empty -m base) || fail "clone setup failed"
cd "$clone" || fail "cannot enter the clone"
head=$(git rev-parse HEAD)

help=$(bash "$script" --help) || fail "--help exited non-zero"
printf '%s' "$help" | grep -q "usage: file-pr.sh" || fail "--help printed no usage line"

# gate one: no prior art on disk
out=$(bash "$script" octocat/Hello-World --title t --body ok 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "missing prior art exited $rc, expected 2"
printf '%s' "$out" | grep -q "REFUSED: no prior art" || fail "missing prior art printed no refusal"

# satisfy gate one so the later gates are what is left
mkdir -p "$HOUSEBROKEN_HOME/prior-art"
printf '## Prior art: octocat/Hello-World\n\n### x.c\n\n### README\n' > "$HOUSEBROKEN_HOME/prior-art/prior-art-octocat-Hello-World.md"

# gate two: no policy printout, then a ban, then a disclosure requirement the body ignores
policyfile="$HOUSEBROKEN_HOME/policy/policy-octocat-Hello-World.md"
out=$(bash "$script" octocat/Hello-World --title t --body ok 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "missing policy printout exited $rc, expected 2"
printf '%s' "$out" | grep -q "REFUSED: no policy printout" || fail "missing policy printout printed no refusal"
mkdir -p "$HOUSEBROKEN_HOME/policy"
policy() { printf '## AI policy: octocat/Hello-World\nbranch: main\nRESULT: %s\n' "$1" > "$policyfile"; }
policy "BAN (a policy file forbids AI-written contributions)"
out=$(bash "$script" octocat/Hello-World --title t --body ok 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a BAN policy exited $rc, expected 2"
printf '%s' "$out" | grep -q "forbids AI-written contributions" || fail "a BAN policy printed no refusal"
policy "CLEAN (no policy file names AI)"

# gate two: an em dash in the body
body="fixes the parser $(printf '\xe2\x80\x94') one line"
out=$(bash "$script" octocat/Hello-World --title t --body "$body" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "em dash body exited $rc, expected 2"
printf '%s' "$out" | grep -q "REFUSED" || fail "em dash body printed no refusal"

# gate two: an em dash in a body file
bodyfile="$HOUSEBROKEN_HOME/body.md"
printf 'fixes the parser \xe2\x80\x94 one line\n' > "$bodyfile"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$bodyfile" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "em dash body file exited $rc, expected 2"
printf '%s' "$out" | grep -q "REFUSED" || fail "em dash body file printed no refusal"

clean="$HOUSEBROKEN_HOME/clean.md"
printf 'one finding, one test\n' > "$clean"

# under Git Bash a title that starts with a slash reaches gh rewritten into a
# path under the Git directory: refused there, as typed or as it arrives, and
# nowhere else
plat() { # name uname-output: a directory whose uname and cygpath say where this runs
  mkdir -p "$HOUSEBROKEN_HOME/$1"
  printf '#!/bin/sh\necho %s\n' "$2" > "$HOUSEBROKEN_HOME/$1/uname"
  printf '#!/bin/sh\necho "C:/Program Files/Git/"\n' > "$HOUSEBROKEN_HOME/$1/cygpath"
  chmod +x "$HOUSEBROKEN_HOME/$1/uname" "$HOUSEBROKEN_HOME/$1/cygpath"
}
plat win MINGW64_NT-10.0
plat lin Linux
for t in '/healthz returns 500 on an empty page' 'C:/Program Files/Git/healthz returns 500 on an empty page'; do
  out=$(PATH="$HOUSEBROKEN_HOME/win:$PATH" bash "$script" octocat/Hello-World --title "$t" --body-file "$clean" 2>&1); rc=$?
  [ "$rc" -eq 2 ] || fail "under Git Bash the title '$t' exited $rc, expected 2"
  printf '%s' "$out" | grep -q ' \[common-title-leading-slash\]$' || fail "the rewritten title was not named: $out"
done
out=$(PATH="$HOUSEBROKEN_HOME/win:$PATH" bash "$script" octocat/Hello-World --title 'Fix /healthz on an empty page' --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q 'common-title-leading-slash' && fail "under Git Bash a slash inside the title was refused: $out"
out=$(PATH="$HOUSEBROKEN_HOME/lin:$PATH" bash "$script" octocat/Hello-World --title '/healthz returns 500 on an empty page' --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q 'common-title-leading-slash' && fail "off Windows a title that starts with a slash was refused: $out"
# a label, a milestone or a project is rewritten the same way
slashed() { # gh-args...
  out=$(PATH="$HOUSEBROKEN_HOME/win:$PATH" bash "$script" octocat/Hello-World --title t "$@" --body-file "$clean" 2>&1); rc=$?
  [ "$rc" -eq 2 ] || fail "under Git Bash '$*' exited $rc, expected 2: $out"
  printf '%s' "$out" | grep -q ' \[common-value-leading-slash\]$' || fail "under Git Bash '$*' was not named: $out"
}
slashed --label /triage
slashed --label=/triage
slashed -l 'C:/Program Files/Git/triage'
slashed --milestone /v2
slashed --milestone=/v2
slashed -p /roadmap
out=$(PATH="$HOUSEBROKEN_HOME/win:$PATH" bash "$script" octocat/Hello-World --title t --label 'area/api' --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q 'common-value-leading-slash' && fail "under Git Bash a slash inside a label was refused: $out"
out=$(PATH="$HOUSEBROKEN_HOME/lin:$PATH" bash "$script" octocat/Hello-World --title t --label /triage --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q 'common-value-leading-slash' && fail "off Windows a label that starts with a slash was refused: $out"

# gate two, disclosure: a DISCLOSE policy is held until a reading of its lines is
# recorded, then refuses a body that says nothing about AI and accepts one that does
policy "DISCLOSE (a policy file requires AI use to be disclosed)"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a DISCLOSE policy with no reading exited $rc, expected 2"
printf '%s' "$out" | grep -q "names AI without a recorded reading" || fail "a DISCLOSE policy with no reading was not held: $out"
printf '%s' "$out" | grep -q "requires AI use to be disclosed" && fail "the body was judged before the lines were read: $out"
printf 'READING: say which tool wrote it; nothing else is asked\n' >> "$policyfile"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a reading with no disclosure call exited $rc, expected 2"
printf '%s' "$out" | grep -q "does not say whether a disclosure is owed.* \[common-policy-no-disclosure-call\]" || fail "a reading with no disclosure call was not held: $out"
printf 'DISCLOSURE: none\n' >> "$policyfile"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "requires AI use to be disclosed\|disclosure is owed" && fail "a DISCLOSE read as not owed held a silent body: $out"
policy "MENTION (a policy file names AI)"
printf 'READING: asks for a note on AI use\nDISCLOSURE: owed\n' >> "$policyfile"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a MENTION read as owed with a silent body exited $rc, expected 2"
printf '%s' "$out" | grep -q "requires AI use to be disclosed.* \[file-pr-disclosure-missing\]" || fail "a MENTION read as owed passed a silent body: $out"
policy "DISCLOSE (a policy file requires AI use to be disclosed)"
printf 'READING: say which tool wrote it; nothing else is asked\nDISCLOSURE: owed\n' >> "$policyfile"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a DISCLOSE policy with a silent body exited $rc, expected 2"
printf '%s' "$out" | grep -q "requires AI use to be disclosed" || fail "a DISCLOSE policy printed no refusal"
disclosed="$HOUSEBROKEN_HOME/disclosed.md"
printf 'one finding, one test\n\nThe patch and this description were written with Claude.\n' > "$disclosed"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$disclosed" 2>&1); rc=$?
printf '%s' "$out" | grep -q "requires AI use to be disclosed" && fail "a disclosed body was refused by the DISCLOSE gate"
# an unanswered template question, or a word with "assist" in it, discloses nothing
undisclosed() { out=$(bash "$script" octocat/Hello-World --title t --body-file "$1" 2>&1)
  printf '%s' "$out" | grep -q "requires AI use to be disclosed" || fail "$2 passed the DISCLOSE gate: $out"; }
# a disclosure passes the gate and is stopped by the next one, so a refusal
# before the disclosure gate cannot read as a pass
said() { out=$(bash "$script" octocat/Hello-World --title t --body-file "$1" 2>&1)
  printf '%s' "$out" | grep -q "requires AI use to be disclosed" && fail "$2 was refused by the DISCLOSE gate: $out"
  printf '%s' "$out" | grep -q "file-pr-head-not-stamped" || fail "$2 did not reach the gate after the DISCLOSE gate: $out"; }
b="$HOUSEBROKEN_HOME/d.md"
printf -- '- [ ] I used AI to create any part of this pull request.\n\none finding, one test\n' > "$b"
undisclosed "$b" "an unticked box"
printf 'The Home Assistant loader drops the last field.\n' > "$b"
undisclosed "$b" "the word Assistant"
printf -- '- [x] I used AI to create any part of this pull request.\n\none finding, one test\n' > "$b"
said "$b" "a ticked box"
printf 'Copilot wrote the first draft of the test.\n' > "$b"
said "$b" "a named tool"
printf -- '- [ ] Which AI tool was used?\n' > "$HOUSEBROKEN_HOME/policy/template-octocat-Hello-World.md"
printf -- '- [ ] Which AI tool was used?\n\none finding, one test\n' > "$b"
undisclosed "$b" "a template question left as it was"
# A tool's name is not a disclosure: a cursor is a database's, a client or an
# adapter is the code's subject, and code, a quoted line, a comment over several
# lines and a ticked box that only says the policy was read are not the body
# saying a tool was used. Each says nothing, and is held.
printf 'one finding, one test\n' > "$HOUSEBROKEN_HOME/policy/template-octocat-Hello-World.md"
nosay() { printf 'one finding, one test\n\n%s\n' "$1" > "$b"; undisclosed "$b" "$2"; }
nosay 'The cursor is left open when the query fails.' "the word cursor"
nosay 'The Cursor class leaks its handle, and precursor rows are dropped.' "Cursor as a class name"
nosay 'Fixes the retry loop of the LLM client.' "an LLM client"
nosay 'Fixes streaming in the Gemini adapter.' "a Gemini adapter"
nosay 'The codex of error names misses one, in src/ai/client.py.' "codex and a path with ai/"
nosay '- [x] I have read the AI policy.' "a ticked box that only read the policy"
nosay '> was this written with AI?' "a quoted question"
# shellcheck disable=SC2016  # the backticks are markdown, matched literally
printf 'one finding, one test\n\n```\n# written with Claude\n```\n' > "$b"; undisclosed "$b" "a fenced block"
# shellcheck disable=SC2016  # the backticks are markdown, matched literally
nosay 'Renames the `used Copilot` option.' "a code span"
printf 'one finding, one test\n\n<!--\nWritten with AI? Say so.\n-->\n' > "$b"; undisclosed "$b" "a comment over three lines"
nosay 'Moves the cursor to the end of the row.' "a cursor that moves"
nosay 'Fixes the Gemini protocol client.' "a Gemini protocol client"
nosay 'The LLM client retries on 429.' "an LLM client that retries"
# A label the projects ask for, and a tool named in parentheses, say it too.
say() { printf 'one finding, one test\n\n%s\n' "$1" > "$b"; said "$b" "$2"; }
say 'AI disclosure: Claude Code.' "a disclosure label"
say 'Tool used: Claude' "a tool-used label"
say 'Assisted-by: Claude' "an Assisted-by line"
say 'An AI tool (Claude) helped write the test.' "a tool named in parentheses"
# What does say it passes: a tool named beside its use, and a tool named in
# answer to the template's own AI line.
printf 'one finding, one test\n\nThe test is AI-generated; Claude Code drafted the patch.\n' > "$b"
said "$b" "a tool beside its use"
printf 'one finding, one test\nAI tool used:\n' > "$HOUSEBROKEN_HOME/policy/template-octocat-Hello-World.md"
printf 'one finding, one test\nAI tool used: Claude Code\n' > "$b"
said "$b" "a tool named after the template's AI line"
printf 'one finding, one test\nAI tool used:\nClaude Code\n' > "$b"
said "$b" "a tool named under the template's AI line"
rm -f "$HOUSEBROKEN_HOME/policy/template-octocat-Hello-World.md"
policy "CLEAN (no policy file names AI)"

# printouts over a day old stop the filing
touch -t 202001010000 "$policyfile"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "an old policy printout exited $rc, expected 2"
printf '%s' "$out" | grep -q "h old - rerun check-ai-policy" || fail "an old policy printout was not refused: $out"
touch "$policyfile"
touch -t 202001010000 "$HOUSEBROKEN_HOME/prior-art/prior-art-octocat-Hello-World.md"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "an old prior art printout exited $rc, expected 2"
printf '%s' "$out" | grep -q "h old - rerun prior-art" || fail "an old prior art printout was not refused: $out"
touch "$HOUSEBROKEN_HOME/prior-art/prior-art-octocat-Hello-World.md"

# gate four: branch-check has not stamped this head
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "no branch stamp exited $rc, expected 2"
printf '%s' "$out" | grep -q "REFUSED: branch-check.sh has not passed head" || fail "a missing branch stamp printed no refusal"
# the stub gh serves master and test as the live upstream
master_sha=7fd1a60b01f91b314f59955a4e4d4e80d8edf11d
test_sha=b3cbd5bbd7e81436d2eee04537ea2b4c0cad4cdf
stamp() { mkdir -p "$HOUSEBROKEN_HOME/branch-checks"
  printf 'head: %s\nbase: %s\nbase-ref: %s\nfile: %s\n' "$1" "${3:-$master_sha}" "${2:-origin/master}" "${4:-src/x.c}" > "$HOUSEBROKEN_HOME/branch-checks/$1"; }
proof() { mkdir -p "$HOUSEBROKEN_HOME/proofs"; printf 'head: %s\nbase: %s\nproof: red-green\n' "$head" "${1:-$master_sha}" > "$HOUSEBROKEN_HOME/proofs/$head"; }
stamp "$head"

# gate five: no proof, then no adversarial review; the proof and the declaration come first
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "no proof exited $rc, expected 2"
printf '%s' "$out" | grep -q "REFUSED: no proof for head" || fail "a missing proof printed no refusal: $out"

report="$HOUSEBROKEN_HOME/reviews/review-octocat-Hello-World-${head:0:12}.md"
mkdir -p "$HOUSEBROKEN_HOME/reviews"
blind="$HOUSEBROKEN_HOME/reviews/blind.diff"
decl="$HOUSEBROKEN_HOME/declarations/$head.md"
mkdir -p "$HOUSEBROKEN_HOME/declarations" "$HOUSEBROKEN_HOME/proofs"
printf 'head: %s\n\nnot-tested:\n- the Windows leg\n\nassumptions:\n- callers pass one byte | if wrong: a split rune | checked by: grep, one call site\n' "$head" > "$decl"
printf 'head: %s\nbase: %s\nproof: red-green\n' "$head" "$master_sha" > "$HOUSEBROKEN_HOME/proofs/$head"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "no review exited $rc, expected 2"
printf '%s' "$out" | grep -q "REFUSED: no adversarial review" || fail "a missing review printed no refusal: $out"
review() { # reviewer verdict
  printf 'review-of: octocat/Hello-World\nhead: %s\ntext: sha256:%s clean.md\ntext: sha256:%s decl.md\nauthor-model: opus\nreviewer-model: %s\nblind-fix: %s\nskipped: none\nverdict: %s\n' \
    "$head" "$(sha "$clean")" "$(sha "$decl")" "$1" "$blind" "$2" > "$report"
}

review sonnet "POST AS IS"
bash "$script" octocat/Hello-World --title t --body-file "$clean" >/dev/null 2>&1
[ "$?" -eq 2 ] || fail "a review whose blind fix was never written did not stop the filing"
printf 'diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+b\n' > "$blind"

review sonnet "DO NOT POST"
bash "$script" octocat/Hello-World --title t --body-file "$clean" >/dev/null 2>&1
[ "$?" -eq 2 ] || fail "a DO NOT POST review did not stop the filing"
review opus "POST AS IS"
bash "$script" octocat/Hello-World --title t --body-file "$clean" >/dev/null 2>&1
[ "$?" -eq 2 ] || fail "the author reviewing its own work did not stop the filing"

# a clean body, reviewed by a different model on this head, stops at the dry run
review sonnet "POST AS IS"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 0 ] || fail "a reviewed clean dry run exited $rc, expected 0: $out"
printf '%s' "$out" | grep -q "DRY RUN, not filed" || fail "clean dry run did not print the command"
# octocat-Hello/World shares this report name: its review does not clear octocat/Hello-World
sed 's#^review-of: .*#review-of: octocat-Hello/World#' "$report" > "$report.other" && mv "$report.other" "$report"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a review of the repository that shares the report name exited $rc, expected 2: $out"
printf '%s' "$out" | grep -q '\[review-other-repository\]' || fail "the review of another repository was not named: $out"
review sonnet "POST AS IS"

# no proof, a declaration that does not pass, or a review that never read the
# declaration each stop the filing
mv "$HOUSEBROKEN_HOME/proofs/$head" "$HOUSEBROKEN_HOME/proof.keep"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "REFUSED: no proof for head" || fail "a filing without a proof was not refused: $out"
mv "$HOUSEBROKEN_HOME/proof.keep" "$HOUSEBROKEN_HOME/proofs/$head"
cp "$decl" "$decl.keep"
printf 'head: %s\n\nnot-tested:\n- none\n\nassumptions:\n- x | if wrong: y | checked by: z\n' "$head" > "$decl"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "not-tested: says none" || fail "a declaration saying none was not refused: $out"
mv "$decl.keep" "$decl"
printf '\n' >> "$decl"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "DRY RUN" && fail "a declaration edited after the review cleared the filing"
review sonnet "POST AS IS"
printf 'head: %s\nproof: none\nreason: docs only\n' "$head" > "$HOUSEBROKEN_HOME/proofs/$head"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "REFUSED: the proof for .* is none (docs only) and the declaration does not say so" || fail "a --none proof the declaration never mentions passed: $out"
cp "$decl" "$decl.orig"
printf 'head: %s\n\nnot-tested:\n- the Windows leg\n- no red-green proof: docs only\n\nassumptions:\n- callers pass one byte | if wrong: a split rune | checked by: grep, one call site\n' "$head" > "$decl"
review sonnet "POST AS IS"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "no red-green proof for .*docs only" || fail "a declared --none proof was not printed: $out"
printf 'head: %s\nbase: 0000000000000000000000000000000000000000\nproof: red-green\n' "$head" > "$HOUSEBROKEN_HOME/proofs/$head"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "REFUSED: the proof for .* ran against base 000000000000, branch-check measured" || fail "a proof against another base passed: $out"
mv "$decl.orig" "$decl"
review sonnet "POST AS IS"
printf 'head: %s\nbase: %s\nproof: red-green\n' "$head" "$master_sha" > "$HOUSEBROKEN_HOME/proofs/$head"

# prior art run for another change does not cover this one
art="$HOUSEBROKEN_HOME/prior-art/prior-art-octocat-Hello-World.md"
cp "$art" "$art.keep"
printf '## Prior art: octocat/Hello-World\n\n### foo\n' > "$art"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "never searched files this branch changes: src/x.c" || fail "prior art for other terms cleared the filing: $out"
# a file is exempt for being a test, not for having the letters in its name
stamp "$head" origin/master "$master_sha" src/latest.c
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "never searched files this branch changes: src/latest.c" || fail "src/latest.c was taken for a test: $out"
stamp "$head" origin/master "$master_sha" tests/a_test.c
bash "$script" octocat/Hello-World --title t --body-file "$clean" >/dev/null 2>&1 || fail "a test file needed a prior art term"
stamp "$head"
mv "$art.keep" "$art"

# three open pull requests on the repository, or one filed under ten minutes
# ago, stop the filing; gh is wrapped so pr list answers from STUB_PRS
realgh=$(command -v gh)
mkdir -p "$HOUSEBROKEN_HOME/bin"
# shellcheck disable=SC2016  # the stub's own $* and $@, written literally
printf '#!/bin/bash\ncase "$*" in "pr list"*) printf "%%s\\n" "$STUB_PRS" | jq "[.[].createdAt] | sort" ;; *) exec "%s" "$@" ;; esac\n' "$realgh" > "$HOUSEBROKEN_HOME/bin/gh"
chmod +x "$HOUSEBROKEN_HOME/bin/gh"
old='{"createdAt":"2026-01-01T00:00:00Z"}'
recent="{\"createdAt\":\"$(date -u -d '-3 minutes' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-3M +%Y-%m-%dT%H:%M:%SZ)\"}"
capped() { PATH="$HOUSEBROKEN_HOME/bin:$PATH" STUB_PRS="$1" bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1; }
capped "[$old,$old,$old]" | grep -q "three is the most" || fail "a fourth open pull request was not refused"
capped "[$old,$recent]" | grep -q "wait until ten minutes" || fail "a filing three minutes after the last was not refused"
capped "[$old,$old]" | grep -q "DRY RUN, not filed" || fail "two old open pull requests stopped the filing"
# a list whose times cannot be read is no count, and passes neither rule
out=$(capped '[{"createdAt":"yesterday"}]'); rc=$?
[ "$rc" -eq 2 ] || fail "an open pull request list that is not a list of times exited $rc: $out"
printf '%s' "$out" | grep -q "file-pr-open-prs-not-a-list" || fail "an open pull request list that is not a list of times was not named: $out"

# Without jq the count and the times read as nothing, and nothing is not under
# the cap: the filing stops and says why. gh answers with its own --jq.
nojq="$HOUSEBROKEN_HOME/nojq"
mkdir -p "$nojq"
# shellcheck disable=SC2016  # the stub's own $* and $@, written literally
printf '#!/bin/bash\ncase "$*" in "pr list"*) printf "%%s\\n" "$STUB_LIST" ;; *) exec "%s" "$@" ;; esac\n' "$realgh" > "$nojq/gh"
chmod +x "$nojq/gh"
IFS=: read -r -a dirs <<< "$PATH"
for d in "${dirs[@]}"; do
  for x in "$d"/*; do
    n=${x##*/}
    [ "${n%.exe}" = jq ] || [ -e "$nojq/$n" ] || [ ! -x "$x" ] || ln -s "$x" "$nojq/$n"
  done
done
out=$(PATH="$nojq" STUB_LIST='["2026-01-01T00:00:00Z","2026-01-01T00:00:00Z","2026-01-01T00:00:00Z"]' bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "three open pull requests without jq exited $rc, expected 2: $out"
printf '%s' "$out" | grep -q "jq is not on PATH" || fail "a missing jq was not named: $out"

# the branch was checked against a different base from the one it is filed into
# (Tencent/MMKV takes pull requests on dev; a branch checked against master
# would have had every diff gate read the wrong diff)
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" --base test 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a branch checked against master and filed into test exited $rc, expected 2"
printf '%s' "$out" | grep -q "REFUSED: branch-check.sh measured this head against origin/master" || fail "a base mismatch printed no refusal: $out"
stamp "$head" origin/test "$test_sha"; proof "$test_sha"
bash "$script" octocat/Hello-World --title t --body-file "$clean" --base test >/dev/null 2>&1 || fail "a branch checked against test and filed into test was refused"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a branch checked against test and filed into the default branch exited $rc, expected 2"

# the upstream moved since the check: two commits on master after 553c207
# changed README, so a branch changing README is refused and one changing
# src/x.c is only told; a checked base that is not upstream at all is refused
stamp "$head" origin/master 553c2077f0edc3d5dc5d17262f6aa498e69d6f8e README
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a base moved under the branch's own file exited $rc, expected 2"
printf '%s' "$out" | grep -q "changed files this branch changes" || fail "a moved base printed no refusal: $out"
stamp "$head" origin/master 553c2077f0edc3d5dc5d17262f6aa498e69d6f8e src/x.c; proof 553c2077f0edc3d5dc5d17262f6aa498e69d6f8e
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "none of its new commits touch" || fail "a base moved elsewhere was not reported: $out"
printf '%s' "$out" | grep -q "REFUSED" && fail "a base moved elsewhere was refused: $out"
stamp "$head" origin/master 0000000000000000000000000000000000000001
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "is not on octocat/Hello-World master" || fail "a base unknown upstream was not refused: $out"
# a checked base the upstream does not contain, a rewind, a rename on either
# side, and a compare that lists no files; gh is wrapped so compare answers from
# STUB_COMPARE
stamp "$head" origin/master 553c2077f0edc3d5dc5d17262f6aa498e69d6f8e src/x.c; proof 553c2077f0edc3d5dc5d17262f6aa498e69d6f8e
# shellcheck disable=SC2016  # the stub's own $* and $@, written literally
printf '#!/bin/bash\ncase "$*" in *compare/*) printf "%%s\\n" "$STUB_COMPARE" ;; *) exec "%s" "$@" ;; esac\n' "$realgh" > "$HOUSEBROKEN_HOME/bin/gh"
compared() { PATH="$HOUSEBROKEN_HOME/bin:$PATH" STUB_COMPARE="$1" bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1; }
compared '{"status":"diverged","files":[]}' | grep -q "is not on octocat/Hello-World master (compare reads diverged)" || fail "a diverged base was not refused"
compared '{"status":"behind","files":[]}' | grep -q "compare reads behind" || fail "a rewound upstream was not refused"
compared '{"status":"ahead"}' | grep -q "listed no files" || fail "a compare with no file list was not refused"
compared "$(jq -n '{status: "ahead", files: [range(0; 300) | {filename: "f\(.)"}]}')" | grep -q "moved by 300 files or more" || fail "a move past GitHub's file limit was not refused"
compared '{"status":"ahead","files":[{"filename":"README"}]}' | grep -q "none of its new commits touch" || fail "a move elsewhere was refused"
compared '{"status":"ahead","files":[{"filename":"src/new.c","previous_filename":"src/x.c"}]}' | grep -q "changed files this branch changes" || fail "an upstream rename of our file was not refused"
printf 'from: src/old.c\n' >> "$HOUSEBROKEN_HOME/branch-checks/$head"
compared '{"status":"ahead","files":[{"filename":"src/old.c"}]}' | grep -q "changed files this branch changes" || fail "an upstream change to a path this branch renames was not refused"
# restore the wrapper the capped cases use, then the plain stamp
stamp "$head"; proof

# a body over 120 words is refused
long="$HOUSEBROKEN_HOME/long.md"
for _ in $(seq 1 121); do printf 'word '; done > "$long"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$long" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a 121-word body exited $rc, expected 2"
printf '%s' "$out" | grep -q "REFUSED: the body is 121 words" || fail "a long body printed no refusal: $out"

# the project's template is not counted: a 300-word template kept verbatim, a
# ticked box and an HTML comment, plus a 100-word body of ours, files; 121
# words of ours beside the same template are still refused
template="$HOUSEBROKEN_HOME/policy/template-octocat-Hello-World.md"
{ printf '<!-- Licensed to the Apache Software Foundation under one or more\ncontributor license agreements -->\n'
  for _ in $(seq 1 30); do printf 'Before you push a pull request, review this list of ten words.\n'; done
  printf -- '- [ ] Read the contributing guidelines.\n'; } > "$template"
templated="$HOUSEBROKEN_HOME/templated.md"
{ cat "$template"; printf -- '- [x] Read the contributing guidelines.\n'
  for _ in $(seq 1 100); do printf 'word '; done; printf '\n'; } > "$templated"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$templated" 2>&1)
printf '%s' "$out" | grep -q "REFUSED: the body is" && fail "template text was counted against the body: $out"
{ cat "$template"; cat "$long"; printf '\n'; } > "$templated"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$templated" 2>&1)
printf '%s' "$out" | grep -q "REFUSED: the body is 121 words outside the project's template" || fail "121 words of ours beside a template were not refused: $out"

# the answer to the template's own AI question is the project's requirement,
# not ours: 110 words plus a 30-word answer files; a 51-word answer is refused
printf -- '- [ ] I used AI to create any part of this pull request. Which AI tool was used?\n' >> "$template"
answer() { { printf -- '- [x] Read the contributing guidelines.\n- [x] I used AI to create any part of this pull request. Which AI tool was used? '
  for _ in $(seq 1 "$1"); do printf 'answer '; done; printf '\n'
  for _ in $(seq 1 110); do printf 'word '; done; printf '\n'; } > "$templated"; }
answer 30
out=$(bash "$script" octocat/Hello-World --title t --body-file "$templated" 2>&1)
printf '%s' "$out" | grep -q "REFUSED: the body is" && fail "the answer to the template's AI question was counted against the body: $out"
answer 51
out=$(bash "$script" octocat/Hello-World --title t --body-file "$templated" 2>&1)
printf '%s' "$out" | grep -q "REFUSED: the answer to the template's AI question is 51 words" || fail "a 51-word AI answer was not refused: $out"
# an answer written under a template heading about AI counts the same way
rm -f "$template"
printf '## Summary\n\n## AI usage\n' > "$template"
{ printf '## Summary\n\n'; for _ in $(seq 1 100); do printf 'word '; done; printf '\n\n## AI usage\n\n'
  for _ in $(seq 1 30); do printf 'answer '; done; printf '\n'; } > "$templated"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$templated" 2>&1)
printf '%s' "$out" | grep -q "REFUSED: the body is" && fail "an AI answer under a heading was counted against the body: $out"

# a body that replaces the template is refused; comments in it need not be kept
printf -- '<!-- delete this comment -->\n- [ ] I signed the CLA.\n- [ ] I ran the tests.\n' > "$template"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "REFUSED: the body keeps none of" || fail "a body dropping the template was not refused: $out"
printf -- '- [x] I ran the tests.\n\none finding, one test\n' > "$templated"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$templated" 2>&1)
printf '%s' "$out" | grep -q "keeps none of" && fail "a body keeping one template line was refused: $out"
printf -- '<!-- only a comment -->\n' > "$template"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1)
printf '%s' "$out" | grep -q "keeps none of" && fail "a comment-only template was required: $out"

# each checkbox line the template ships is kept, ticked or not (#11); a box
# inside a comment is not required, and a reworded box is not the template's
printf -- '## Checklist\n<!--\n- [ ] Hidden box.\n-->\n- [ ] I signed the CLA.\n* [ ] I ran the tests.\n' > "$template"
boxes() { printf '## Checklist\n%s\n%s\n\none finding, one test\n' "$1" "$2" > "$templated"
  out=$(bash "$script" octocat/Hello-World --title t --body-file "$templated" 2>&1); }
boxes '- [ ] I signed the CLA.' '* [ ] I ran the tests.'
printf '%s' "$out" | grep -q "template-checkbox-missing" && fail "a body keeping every box unticked was refused: $out"
boxes '- [x] I signed the CLA.' '* [X] I ran the tests.'
printf '%s' "$out" | grep -q "template-checkbox-missing" && fail "a body ticking every box was refused: $out"
boxes '- [x] I signed the CLA. Signed today.' '* [x] I ran the tests.'
printf '%s' "$out" | grep -q "template-checkbox-missing" && fail "a box with its answer after it was refused: $out"
boxes '- [x] I signed the CLA.' ''
printf '%s' "$out" | grep -q "\[common-template-checkbox-missing\]" || fail "a dropped box was not refused: $out"
printf '%s' "$out" | grep -qF '    * [ ] I ran the tests.' || fail "the dropped box was not named: $out"
printf '%s' "$out" | grep -qF 'I signed the CLA.' && fail "a kept box was named as dropped: $out"
printf '%s' "$out" | grep -q "Hidden box" && fail "a box inside a comment was required: $out"
boxes '- [x] I signed the CLA.' '- [x] I ran all the tests.'
printf '%s' "$out" | grep -q "\[common-template-checkbox-missing\]" || fail "a reworded box was not refused: $out"
printf -- '## Summary\n\n## Testing\n' > "$template"
boxes '## Summary' 'one finding'
printf '%s' "$out" | grep -q "template-checkbox-missing" && fail "a template with no boxes required one: $out"
# tb TEMPLATE BODY: printf formats; the result is in $out
# shellcheck disable=SC2059
tb() { printf -- "$1" > "$template"; printf -- "$2" > "$templated"
  out=$(bash "$script" octocat/Hello-World --title t --body-file "$templated" 2>&1); }
dropped() { printf '%s' "$out" | grep -q "\[common-template-checkbox-missing\]"; }
tb '- [ ] I added tests <!-- if applicable -->\n- [ ] I signed the CLA.\n' '- [x] I signed the CLA.\nfix\n'
dropped || fail "a box carrying a comment was not required: $out"
tb '- [ ] I added tests <!-- if applicable -->\n' '- [x] I added tests\nfix\n'
dropped && fail "a box kept without its comment was refused: $out"
tb '- [ ] A\n+ [ ] B\n1. [ ] C\n' '- [x] A\n+ [x] B\nfix\n'
dropped || fail "a dropped ordered box was not refused: $out"
printf '%s' "$out" | grep -qF '    1. [ ] C' || fail "the ordered box was not named: $out"
printf '%s' "$out" | grep -qF '+ [ ] B' && fail "a kept + box was named as dropped: $out"
tb '## One\n- [ ] Yes\n## Two\n- [ ] Yes\n' '## One\n- [x] Yes\nfix\n'
dropped || fail "a box the template carries twice was counted once: $out"
tb '- [ ] Yes\n' '- [x] Yesterday I ran it\nfix\n'
dropped || fail "a box was matched inside a longer word: $out"
tb '- [ ] I signed the CLA.\n' '<!--\n- [x] I signed the CLA.\n-->\nfix\n'
dropped || fail "a box kept only inside a comment was taken as kept: $out"
tb '- [ ] A\r\n- [ ] B\r\n' '- [x] A\r\n- [ ] B\r\nfix\r\n'
dropped && fail "a CRLF body keeping every box was refused: $out"
tb '## Type\nPlease delete options that are not relevant.\n- [ ] Bug fix\n- [ ] New feature\n## Checklist\n- [ ] I ran the tests\n' \
   '## Type\n- [x] Bug fix\n## Checklist\n- [x] I ran the tests\nfix\n'
dropped && fail "a box the template says to delete was required: $out"
tb '## Type\nPlease delete options that are not relevant.\n- [ ] Bug fix\n## Checklist\n- [ ] I ran the tests\n' '## Type\n- [x] Bug fix\nfix\n'
dropped || fail "a box after the next heading was taken as deletable: $out"
rm -f "$template"

# the body file may be named either way gh reads it
bash "$script" octocat/Hello-World --title t -F "$clean" >/dev/null 2>&1 || fail "-F FILE was refused"
bash "$script" octocat/Hello-World --title t "--body-file=$clean" >/dev/null 2>&1 || fail "--body-file=FILE was refused"

# every other route to a body, a branch or a repository is refused
evil="$HOUSEBROKEN_HOME/evil.md"
printf 'unreviewed %s body\n' "$(printf '\xe2\x80\x94')" > "$evil"
for extra in "-F$evil" "-F=$evil" "-dF $evil" "-bunreviewed" "--fill" "--head other" "-R victim/repo" "--repo=victim/repo" "--template $evil" "--web"; do
  # shellcheck disable=SC2086
  bash "$script" octocat/Hello-World --title t --body-file "$clean" $extra >/dev/null 2>&1
  [ "$?" -eq 2 ] || fail "file-pr.sh let $extra through to gh pr create"
done

# gate two reads GitHub's own spelling of the trailer, and the title
lc="$HOUSEBROKEN_HOME/lc.md"
printf 'one finding\n\nCo-authored-by: Claude <noreply@anthropic.com>\n' > "$lc"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$lc" 2>&1)
printf '%s' "$out" | grep -qi "contains 'co-authored-by" || fail "a body with Co-authored-by passed the prose gate: $out"
out=$(bash "$script" octocat/Hello-World --title "fix $(printf '\xe2\x80\x94') parser" --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a title with an em dash exited $rc, expected 2"

# a body that names something that does not exist
printf 'Fixes #99999999.\n' > "$HOUSEBROKEN_HOME/nothing.md"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$HOUSEBROKEN_HOME/nothing.md" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a body naming nothing exited $rc, expected 2"
printf '%s' "$out" | grep -q "NOT FOUND  #99999999" || fail "the missing reference was not named: $out"

# an inline body cannot be bound to the review
out=$(bash "$script" octocat/Hello-World --title t --body "one finding, one test" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "an inline body exited $rc, expected 2"
printf '%s' "$out" | grep -q "body-file" || fail "an inline body printed no reason"

# the body changes after the review
printf 'one finding, two tests\n' > "$clean"
bash "$script" octocat/Hello-World --title t --body-file "$clean" >/dev/null 2>&1
[ "$?" -eq 2 ] || fail "a body edited after the review did not stop the filing"

# the branch moves after the branch check and the review
printf 'one finding, one test\n' > "$clean"
$G commit -q --allow-empty -m "after the review" || fail "second commit failed"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a commit made after the review exited $rc, expected 2"
printf '%s' "$out" | grep -q "REFUSED: branch-check.sh has not passed head" || fail "a moved branch printed no branch refusal"
stamp "$(git rev-parse HEAD)"
out=$(bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a commit made after the review, stamped, exited $rc, expected 2"
printf '%s' "$out" | grep -q "REFUSED: no proof for head" || fail "a moved branch printed no proof refusal"

# a real filing runs gh pr create, keeps the copy, and starts the ten minutes;
# the stub writes only to this log
stamp "$(git rev-parse HEAD)"
$G commit -q --amend --allow-empty -m "after the review"
head=$(git rev-parse HEAD); stamp "$head"
cp "$decl" "$HOUSEBROKEN_HOME/declarations/$head.md"; decl="$HOUSEBROKEN_HOME/declarations/$head.md"
sed -i.bak "1s/.*/head: $head/" "$decl"; rm -f "$decl.bak"
proof
report="$HOUSEBROKEN_HOME/reviews/review-octocat-Hello-World-${head:0:12}.md"
review sonnet "POST AS IS"
writes="$HOUSEBROKEN_HOME/writes.log"
out=$(FILE_PR_DRY=0 STUB_WRITES="$writes" bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 0 ] || fail "a real filing exited $rc: $out"
grep -q "^pr create -R octocat/Hello-World" "$writes" || fail "no gh pr create ran: $out"
[ -f "$HOUSEBROKEN_HOME/filed/octocat-Hello-World-$head.md" ] || fail "the filed copy was not kept"
out=$(FILE_PR_DRY=0 STUB_WRITES="$writes" bash "$script" octocat/Hello-World --title t --body-file "$clean" 2>&1); rc=$?
[ "$rc" -eq 2 ] || fail "a second filing inside ten minutes exited $rc: $out"
printf '%s' "$out" | grep -q "wait until ten minutes" || fail "the spacing was not named: $out"
[ "$(grep -c '^pr create' "$writes")" = "1" ] || fail "a second filing reached gh"

echo "PASS $name"
