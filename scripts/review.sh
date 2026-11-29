#!/bin/bash
# review.sh - the adversarial review: a different model attacks the change
# before it leaves the machine, and the filing is held to exactly what it read.
#
# The gates before this one read code and count prose. None of them asks
# whether the idea of the patch was complete, or whether a sentence is true,
# and those are the defects that get furthest, because the author has decided
# the patch is good before writing the sentence. So the reviewer is never the
# model that wrote the change. It is one tier down by default, which costs
# less and still brings different blind spots, and never below Sonnet, because
# a review has to be able to check a standard citation or a CI matrix: Fable's
# work goes to Opus, Opus's to Sonnet, Sonnet's to Opus.
#
# A review that passed is not a proof. The author still re-reads every claim
# the reviewer did not re-derive.
#
# The report is bound to what it read. Its header records the head it attacked
# and the sha256 of every text, and check refuses when the branch or the text
# has moved since, or when the verdict is anything but POST AS IS: a fix the
# reviewer asked for is a new head, and a new head is reviewed again. The
# header also records the brief it answers, by the number of the last item in
# a code review's brief, and `housebroken sweep` counts every open pull request
# whose head was never read under the current one; `sweep --all` names them.
#
# Usage:
#   bash review.sh reviewer MODEL
#   bash review.sh brief --author MODEL --repo owner/repo [--reviewer MODEL]
#                        [--clone DIR [--base REF]] [--text FILE]...
#                        [--context FILE]...
#   bash review.sh check REPORT [--clone DIR] [--text FILE]... [--repo owner/repo]
#   bash review.sh --help
#
# reviewer  prints the model that reviews work written by MODEL.
# brief     prints on stdout the brief to hand a fresh session running the
#           reviewer model, and on stderr who that is and where its report
#           goes: $HOUSEBROKEN_HOME/reviews/review-<owner>-<repo>-<key>.md,
#           keyed by the clone's head, or by the first text's sha256 when there
#           is no clone.
# check     exits 0 when REPORT may gate a filing or a reply, 1 when it may
#           not, with the reason on stderr, and 2 on a usage error. With
#           --repo, the report's review-of line must name that repository.
#
# Environment:
#   HOUSEBROKEN_HOME  work directory, default $HOME/.housebroken.
#
# Assumes git, and sha256sum or shasum.
set -u
# shellcheck source=scripts/refuse.sh
. "$(cd "$(dirname "$0")" && pwd)/refuse.sh"

usage() { awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"; }
refuse() { refused "$1" "$2" >&2; exit 1; }
bad_usage() { echo "review.sh: $1" >&2; exit 2; }

home="${HOUSEBROKEN_HOME:-$HOME/.housebroken}"
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=scripts/common.sh
. "$here/common.sh"

# A name that mentions two families, such as "claude-haiku-4-5 (sonnet
# floor)", belongs to neither, so it cannot pass as the one named second.
family() {
  local m f="" n=0 x
  m=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
  for x in fable opus sonnet haiku; do
    case "$m" in *"$x"*) f=$x; n=$((n + 1)) ;; esac
  done
  if [ "$n" -eq 1 ]; then echo "$f"; else printf '%s\n' "$m"; fi
}

# One tier down, never below sonnet. A family not listed has no default.
default_reviewer() {
  case "$1" in
    fable) echo opus ;;
    opus) echo sonnet ;;
    sonnet) echo opus ;;
    haiku) echo sonnet ;;
  esac
}

# Prints why REVIEWER may not review AUTHOR's work, or nothing when it may.
objection() {
  if [ -z "$2" ]; then
    reason review-no-reviewer-named "no reviewer model named"
  elif [ "$2" = "$1" ]; then
    reason review-reviewer-is-author "the reviewer is the model that wrote the change ($1)"
  elif [ "$2" = haiku ]; then
    reason review-reviewer-below-floor "haiku is below the floor: a reviewer has to be able to check a standard citation or a CI matrix"
  elif [ "$2" != fable ] && [ "$2" != opus ] && [ "$2" != sonnet ]; then
    reason review-reviewer-unplaced "'$2' cannot be placed against the Sonnet floor: name a fable, opus or sonnet model"
  fi
}

# Hash stdin, not the path: sha256sum puts a backslash in front of the digest
# when the file name holds one, as every Windows path does.
sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum < "$1" | awk '{print $1}'
  else
    shasum -a 256 < "$1" | awk '{print $1}'
  fi
}

cmd_reviewer() {
  [ "$#" -eq 1 ] || bad_usage "reviewer takes one model name"
  local r
  r=$(default_reviewer "$(family "$1")")
  [ -n "$r" ] || bad_usage "no default reviewer for '$1'; name one with brief --reviewer: a fable, opus or sonnet model other than the author's"
  echo "$r"
}

cmd_brief() {
  local author="" repo="" reviewer="" clone="" base="" head="" key="" mb="" t
  local texts=() contexts=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --author) author="${2:-}"; shift ;;
      --repo) repo="${2:-}"; shift ;;
      --reviewer) reviewer="${2:-}"; shift ;;
      --clone) clone="${2:-}"; shift ;;
      --base) base="${2:-}"; shift ;;
      --text) texts+=("${2:-}"); shift ;;
      --context) contexts+=("${2:-}"); shift ;;
      *) bad_usage "unknown argument: $1" ;;
    esac
    shift
  done
  [ -n "$author" ] || bad_usage "brief needs --author, the model that wrote the change"
  case "$repo" in */*) : ;; *) bad_usage "brief needs --repo owner/repo" ;; esac
  local ntext=${#texts[@]}
  [ -n "$clone" ] || [ "$ntext" -gt 0 ] || bad_usage "brief needs --clone, --text, or both"
  for t in ${texts[@]+"${texts[@]}"} ${contexts[@]+"${contexts[@]}"}; do
    [ -f "$t" ] || bad_usage "$t does not exist"
  done

  local fa fr why
  fa=$(family "$author")
  if [ -n "$reviewer" ]; then fr=$(family "$reviewer"); else fr=$(default_reviewer "$fa"); fi
  [ -n "$fr" ] || refuse review-no-default-reviewer "no default reviewer for '$author'; name one with --reviewer"
  why=$(objection "$fa" "$fr")
  [ -z "$why" ] || { refused_reason "$why" >&2; exit 1; }
  reviewer="${reviewer:-$fr}"

  if [ -n "$clone" ]; then
    head=$(git -C "$clone" rev-parse HEAD 2>/dev/null) || bad_usage "$clone is not a git clone"
    [ -z "$(git -C "$clone" status --porcelain)" ] ||
      refuse review-tree-dirty "$clone has uncommitted changes, so the reviewer would read files that are not in ${head:0:12}: commit or stash them first"
    # The base the branch was measured against, so the reviewer reads the diff the
    # maintainer will: a project may take pull requests on dev.
    [ -n "$base" ] || base=$(sed -n 's/^base-ref: //p' "$home/branch-checks/$head" 2>/dev/null | tr -d '\r')
    if [ -z "$base" ]; then
      for t in upstream/main upstream/master origin/main origin/master; do
        if git -C "$clone" rev-parse --verify --quiet "$t" >/dev/null; then base="$t"; break; fi
      done
    fi
    [ -n "$base" ] && mb=$(git -C "$clone" merge-base "$base" HEAD 2>/dev/null)
    key="${head:0:12}"
  else
    key=$(sha256 "${texts[0]}" | cut -c1-12)
  fi
  local report="$home/reviews/review-${repo%%/*}-${repo##*/}-$key.md"
  mkdir -p "$home/reviews"
  echo "housebroken review: hand the brief below to a fresh session running $reviewer; its report goes to $report" >&2

  printf 'ADVERSARIAL REVIEW BRIEF\n\n'
  printf 'You are the reviewer. The change below was written by %s. You are %s, chosen because you did not write it. ' "$author" "$reviewer"
  cat <<'EOF'
Review it as the strongest engineer in the language of the changed files, the one the maintainers ask when a diff looks fine and they want to know what is wrong with it. Find what is wrong with it before a maintainer does. Assume there is at least one defect and hunt for it. A finding needs evidence you produced yourself: a command and its output, a quoted line of code, a quoted document. An impression is not a finding.

Hard limits
- Nothing leaves this machine: no git push; no gh pr create, comment, review or merge; no gh api call with -X POST, PATCH, PUT or DELETE, or with -f or -F fields. Read-only gh calls are fine.
- Do not edit, commit in, or check out branches in the clone. To experiment, copy it and work in the copy. A copied build directory still points at the tree it was configured in, so reconfigure the build in the copy and make every arm's build log name the file that arm changed.
- Do not edit the text under review. Write only your report.

Under review
EOF
  printf -- '- repository: %s\n' "$repo"
  if [ -n "$clone" ]; then
    printf -- '- clone: %s at %s, the branch exactly as it will be filed\n' "$clone" "$head"
    if [ -n "$mb" ]; then
      printf -- '- what the maintainer sees: git -C %s diff %s..%s\n' "$clone" "$mb" "$head"
      git -C "$clone" diff --stat "$mb..HEAD" | sed 's/^/    /'
    else
      printf -- '- no upstream base found in the clone: ask which ref the branch is filed against\n'
    fi
  fi
  for t in ${texts[@]+"${texts[@]}"}; do
    printf -- '- text: %s (sha256 %s)\n' "$t" "$(sha256 "$t")"
  done
  for t in ${contexts[@]+"${contexts[@]}"}; do
    printf -- '- context from the author, to attack rather than trust: %s\n' "$t"
  done
  # The author's reading of the project's AI policy decides whether the body
  # owes a disclosure, and no gate can tell a right call from a wrong one.
  local printout="$home/policy/policy-${repo%%/*}-${repo##*/}.md"
  if [ -f "$printout" ] && grep -qE '^RESULT: (DISCLOSE|MENTION)' "$printout"; then
    printf -- "- the project's AI policy as the author read it, to attack rather than trust: read the sentences in %s yourself and say whether they ask for AI use to be disclosed\n" "$printout"
    awk '{ sub(/\r$/, "") }
      !r && /^RESULT: / { r = NR; print "    " $0; next }
      r && NR == r + 1 && /^READING: / { print "    " $0; next }
      r && NR == r + 2 && /^DISCLOSURE: / { print "    " $0 }
      r { exit }' "$printout"
  fi

  local blind="$home/reviews/blind-${repo%%/*}-${repo##*/}-$key.diff"
  if [ -n "$clone" ]; then
    printf '\n0. Before you read the diff, fix it yourself.\n'
    printf '   Read only the problem: the issue or the description of the bug, and the code at %s. In a copy of the clone at that commit, write the fix you would send, with its test, and save it as a diff to %s. Only then read the change under review and compare. A design that differs from yours in where it fixes the problem, what it recomputes or what it can break is a finding: SHOULD FIX when yours is better, with both versions side by side. The point is the design you reach without the author'"'"'s anchoring it; a maintainer reads the bug, not our diff, and writes their own.\n' "${mb:-the base}" "$blind"
  fi
  printf '\nAttack at least\n'
  printf '1. Every claim the text makes, re-derived now against the exact revision it names.\n'
  for t in ${texts[@]+"${texts[@]}"}; do
    printf '   %s:\n' "$t"
    bash "$here/claim-check.sh" "$t" | awk 'NF == 0 {exit} {print "   " $0}'
  done
  cat <<'EOF'
2. The proof: the new test fails on the base and passes with the change. Swap file content with git show <base>:<path> rather than switching branches, compare hashes, and make sure the two arms differ. Ask what each step would print if it did nothing.
EOF
  if [ -n "$clone" ]; then
    if [ -f "$home/proofs/$head" ]; then
      printf '   The author'"'"'s run, stamped by proof.sh; rerun it. A base arm that never ran the test (nothing collected, a file missing, a build that did not happen), or a swapped file the test needed for a reason other than the fix, is a finding:\n'
      sed 's/^/     /' "$home/proofs/$head"
    else
      printf '   No proof stamp exists for this head: the author has not run proof.sh. Say so.\n'
    fi
  fi
  cat <<'EOF'
3. The project's own CI, read from its workflow files: tests, lint, format, API and mutation checks, run on the change. A claim about how its CI is triggered is read from those files and from the run objects (run_started_at, triggering_actor, run_attempt), never inferred from comment timing.
4. The form: write the changed block the way the best engineer in this language would, in this repository's own idioms and at the language version its manifest names, then measure the diff against it. Fewer moving parts, no state the loop already carries, no extra pass, no extra allocation, no counter beside a cursor that could be bounded itself. When yours is smaller or clearer, the finding is SHOULD FIX with your version in full; when the diff is already that form, say which alternatives you tried and why each is worse. A maintainer who asks for a rework is a review round you could have spent on the merge.
5. Scope: every changed line is needed for what was asked, nothing is unrequested, no comment appears where the surrounding code has none, and documentation, README and CHANGELOG that describe the changed behaviour change with it.
6. Prior art: nothing duplicates an open pull request or argues with a ruling in a closed issue.
7. The text: it leads with the fact; no verdict on the reviewer, no thanks, apology or offer of help; a reply runs one to three sentences and a body stays within 120 words; no footer, trailer or typographic dash; every sentence is true as literally worded. A reply answers a question: list every condition the maintainer's question names, write under each the evidence the reply carries for it, and a condition with none is a finding.
8. Anything else that would embarrass the author in front of this maintainer. When a text is the author's declaration (not-tested and assumptions), rerun every "checked by", and test the assumptions marked unchecked yourself: a false assumption is a finding, and so is one the change rests on that the declaration leaves out. A "checked by" that cannot be rerun as written, because it names no command or no result, is a finding too.
EOF
  if [ -n "$clone" ]; then
    cat <<'EOF'
9. Where the information is lost: trace every value the change uses back to the last place its type, comparer or source was known. A change that recomputes what a caller already had (a second lookup, a second enumeration, reflection to recover a type the generic code knew, a default comparer standing in for the caller's) fixes the symptom where it surfaced, not where it began. That is SHOULD FIX, with the version that carries the caller's result forward.
10. Inputs the project already tests: list the input shapes the test files beside the changed code use, such as custom comparers, culture, single-use or lazy sequences, null, empty, very large, concurrent callers. Every shape the changed code can receive that the new tests leave out is a finding; run the change on it.
11. What the project promises to run on: read the manifests and CI matrix for AOT, trimming, no_std, wasm, minimum language or runtime versions, and every platform leg. Run the changed path in each mode the project promises, not only the default build; a clean build is not a run. A suppression the change adds has to be shown covering a warning that fires.
12. Every other site with the same code: a fix belongs wherever the fault is, not only where it was reported. Below are the other lines of the base that hold an expression this branch replaces or make a call it replaces, as same-code.sh found them; code on more than ten other lines is named once and its lines are not listed. For each listed line, either the branch fixes it too or your report says why it must stay as it is. The listing matches text and nothing more, so grep the base yourself for the method or operator the fix replaces when another site could spell it differently; a site it missed is a finding. If what follows is an error and not a listing, nothing was searched: grep the base yourself and say so.
EOF
    if [ -n "$mb" ]; then
      bash "$here/same-code.sh" "$clone" --base "$mb" 2>&1 | sed 's/^/     /'
    else
      printf '     No base was found, so no site was searched for: say so.\n'
    fi
    cat <<'EOF'
13. State the change carries between calls: when it adds a field, buffer, cache, decoder or flag that outlives one call, list every path that can run between two uses of it (each arm of the conditional it sits in, every other method that reads or resets it, the end of the stream or the object) and run the change down each one. A path the new tests never take is a finding. So is a flush or a reset that no test would miss: delete it and run the suite.
EOF
  fi
  printf '\nReport\n'
  printf 'Write it to %s. It must start with exactly these lines, with the verdict filled in:\n\n' "$report"
  printf 'review-of: %s\n' "$repo"
  [ -n "$head" ] && printf 'head: %s\n' "$head"
  for t in ${texts[@]+"${texts[@]}"}; do
    printf 'text: sha256:%s %s\n' "$(sha256 "$t")" "$(basename "$t")"
  done
  printf 'author-model: %s\nreviewer-model: %s\n' "$author" "$reviewer"
  # which brief this report answers, so the sweep can name a head read under an earlier one
  printf 'brief: %s\n' "$review_brief_items"
  [ -n "$head" ] && printf 'blind-fix: %s\n' "$blind"
  printf 'skipped: none | <the item numbers you did not attack, each with why>\n'
  printf 'verdict: POST AS IS | POST WITH CHANGES | DO NOT POST\n\n'
  cat <<'EOF'
POST AS IS means nothing BLOCKING or SHOULD FIX remains and nothing was skipped. POST WITH CHANGES means the author fixes what you found and the fixed version comes back for another review. DO NOT POST means it should not go at all. An item that does not apply to this change is not skipped: say in its place why it does not apply. A skipped item is one you did not do, for time, tools or access, and the gate refuses POST AS IS over it. After the header, number your findings, each on its own line as "N. SEVERITY: title" with SEVERITY one of BLOCKING, SHOULD FIX or NIT, then the evidence, and the exact fix, with replacement text in full for any wording. The gate reads those lines: a BLOCKING or SHOULD FIX line under POST AS IS is refused, so a later round that lists an earlier round's findings as fixed renumbers them as NIT or drops the severity. A report with no findings says what was checked and how. The blind fix is a unified diff with its hunks.
EOF
}

cmd_check() {
  local report="${1:-}" clone="" repo="" t
  local texts=()
  [ -n "$report" ] || bad_usage "check needs the report path"
  shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --clone) clone="${2:-}"; shift ;;
      --text) texts+=("${2:-}"); shift ;;
      --repo)
        repo="${2:-}"
        case "$repo" in */*) ;; *) bad_usage "check --repo needs owner/repo" ;; esac
        shift ;;
      *) bad_usage "unknown argument: $1" ;;
    esac
    shift
  done
  [ -f "$report" ] || refuse review-no-report "no review report at $report"

  # Only the header counts: the lines from the top of the report to the first
  # blank one. A verdict quoted further down, or a second round appended to
  # the same file, is not what this review said.
  local header
  header=$(awk '{sub(/\r$/, "")} NF == 0 {exit} {print}' "$report")
  field() { printf '%s\n' "$header" | sed -n "s/^$1: *//p" | head -1 | sed 's/ *$//'; }
  local author reviewer verdict head why now
  author=$(field author-model)
  reviewer=$(field reviewer-model)
  verdict=$(field verdict | tr '[:lower:]' '[:upper:]')
  head=$(field head)
  # Two repositories can share a report name (a-b/c and a/b-c), so the report
  # clears only the repository it says it reviewed.
  if [ -n "$repo" ]; then
    local of
    of=$(field review-of)
    [ "$(lower "$of")" = "$(lower "$repo")" ] ||
      refuse review-other-repository "$report is a review of ${of:-no repository}, not of $repo: its review-of line names the repository it read"
  fi
  [ -n "$author" ] || refuse review-no-author-model "$report names no author-model in its header, the lines above the first blank line"
  why=$(objection "$(family "$author")" "$(family "$reviewer")")
  [ -z "$why" ] || { refused_reason "$why" >&2; exit 1; }
  [ "$verdict" = "POST AS IS" ] ||
    refuse review-verdict-not-post-as-is "the verdict is '${verdict:-missing}' and only POST AS IS clears the gate: fix what the review found and review the new version"

  # A reviewer that read our diff first critiques our design; shouldly #1335
  # went out with a fix the maintainer replaced, because nobody wrote another.
  if [ -n "$head" ]; then
    local blind
    blind=$(field blind-fix)
    [ -n "$blind" ] || refuse review-no-blind-fix "$report reviews code at ${head:0:12} and names no blind-fix: the reviewer's own fix, written before reading ours"
    [ -f "$blind" ] || refuse review-blind-fix-missing "the blind fix $blind named in $report does not exist"
    if ! grep -qE '^(diff --git |--- )' "$blind" || ! grep -q '^@@' "$blind"; then
      refuse review-blind-fix-not-a-diff "the blind fix $blind is not a diff: it must carry the reviewer's own change, hunks and all"
    fi
  fi

  # The verdict is the header; the findings are the body. A POST AS IS over an
  # open BLOCKING or SHOULD FIX finding, or over items the reviewer never
  # attacked, is a header that disagrees with its own report.
  local skipped open
  skipped=$(field skipped)
  [ -n "$skipped" ] || refuse review-no-skipped-line "$report has no skipped: line in its header - 'none', or the items not attacked"
  printf '%s' "$skipped" | grep -qiE '^none\.?$' ||
    refuse review-skipped-not-none "the skipped: line must read exactly none for POST AS IS, or list the items not attacked ($skipped): attack them or review again"
  # Numbered or bulleted in any case, and any other line whose label is a severity
  # in capitals: a heading, a table row, "Finding 1 (BLOCKING):". Prose that names
  # one, as "No BLOCKING finding remains", is not a label.
  local sev='(BLOCKING|SHOULD[- _]FIX)'
  open=$( { grep -iE "^[[:space:]#*]*([0-9]+[.)]|[-*])[[:space:]*[]*(severity:[[:space:]*]*)?$sev\b|^[[:space:]*-]*severity:[[:space:]*]*$sev\b" "$report"
            grep -E "^[[:space:]#*>|-]*(Finding[[:space:]]+[0-9]+[[:space:]]*[(:-]?[[:space:]]*|[0-9]+[[:space:]]*\|[[:space:]]*)?[(*[]*${sev}[])*]*[[:space:]]*[:|,-]" "$report"; } )
  [ -z "$open" ] || refuse review-open-findings "the verdict is POST AS IS but the report lists open findings: $(printf '%s' "$open" | head -1 | cut -c1-120)"

  if [ -n "$clone" ]; then
    now=$(git -C "$clone" rev-parse HEAD 2>/dev/null) || bad_usage "$clone is not a git clone"
    [ -n "$head" ] || refuse review-no-head "$report records no head, so it cannot clear a branch"
    if [ "${#head}" -lt 12 ] || [ "${now#"$head"}" = "$now" ]; then
      refuse review-branch-moved "the branch moved after the review: it attacked ${head:0:12}, the clone is at ${now:0:12}"
    fi
  fi
  for t in ${texts[@]+"${texts[@]}"}; do
    [ -f "$t" ] || bad_usage "$t does not exist"
    printf '%s\n' "$header" | awk -v want="sha256:$(sha256 "$t")" '$1 == "text:" && $2 == want {found = 1} END {exit !found}' ||
      refuse review-text-not-reviewed "$t is not the text that was reviewed: its sha256 is not in the header of $report"
  done
  echo "review: POST AS IS by $reviewer on work by $author${head:+ at ${head:0:12}}"
}

case "${1:-}" in
  --help|-h) usage; exit 0 ;;
  reviewer) shift; cmd_reviewer "$@" ;;
  brief) shift; cmd_brief "$@" ;;
  check) shift; cmd_check "$@" ;;
  "") usage >&2; exit 2 ;;
  *) bad_usage "unknown subcommand: $1 (reviewer, brief or check)" ;;
esac
