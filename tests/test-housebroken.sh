#!/bin/bash
# test-housebroken.sh - the dispatcher names its subcommands in the README
# order, refuses an unknown one, passes arguments through to the script, and
# install.sh installs and uninstalls exactly what it says, including the
# version it came from. Nothing here touches the network or the real HOME.
set -u
name=test-housebroken
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/.." && pwd)
hb="$repo/bin/housebroken"

fail() { echo "FAIL $name: $1" >&2; exit 1; }

# help lists the subcommands in the README order
help=$(bash "$hb" help) || fail "help exited non-zero"
order=$(printf '%s\n' "$help" |
  grep -oE '^ *[0-9]+ +(policy|outside|prior-art|census|review|file|verify|sweep|hygiene)\b' |
  awk '{print $2}' | tr '\n' ' ')
[ "$order" = "policy outside prior-art census review file verify sweep hygiene " ] ||
  fail "help subcommands out of order: $order"
printf '%s\n' "$help" | grep -qE '^ *2 +prior-art' || fail "prior-art is not step 2"
printf '%s\n' "$help" | grep -qE '^ *9 +review' || fail "review is not step 9"
printf '%s\n' "$help" | grep -qE '^ *11 +hygiene' || fail "hygiene is not step 11"
printf '%s\n' "$help" | grep -qE '^ *10 +close +the only way a pull request of yours is withdrawn$' || fail "close is not step 10"
# verify ends its watch at the first red check, so the door does not say CI settled
printf '%s\n' "$help" | grep -qE '^ *10 +verify .* and CI is green$' ||
  fail "the door's line for verify does not say CI is green: $(printf '%s\n' "$help" | grep -E '^ *10 +verify ')"

# no argument is the same door
bash "$hb" >/dev/null || fail "no argument exited non-zero"

# an unknown subcommand exits 2
bash "$hb" nosuch >/dev/null 2>&1
[ "$?" -eq 2 ] || fail "unknown subcommand did not exit 2"

# the door lists install-skill and skill-path; the Python command answers them, so
# reaching this dispatcher means install.sh or a clone, and it says how the skill
# gets installed there rather than calling the door's own subcommand unknown
for sub in install-skill skill-path; do
  out=$(bash "$hb" "$sub" 2>&1); rc=$?
  [ "$rc" -eq 2 ] || fail "$sub exited $rc, expected 2: $out"
  printf '%s\n' "$out" | grep -q "unknown subcommand" && fail "$sub was called an unknown subcommand: $out"
  printf '%s\n' "$out" | grep -q "run bash install.sh" || fail "$sub did not say how the skill is installed: $out"
  # skill-path prints a path on stdout where it works; nothing may pass for one here
  [ -z "$(bash "$hb" "$sub" 2>/dev/null)" ] || fail "$sub wrote to stdout"
done

# arguments reach the script
out=$(bash "$hb" prior-art --help) || fail "prior-art --help exited non-zero"
printf '%s\n' "$out" | grep -q "usage: prior-art.sh" || fail "prior-art usage not returned"
printf '%s\n' "$help" | grep -qE '^ *4 +sites ' || fail "sites is not step 4"
out=$(bash "$hb" sites --help) || fail "sites --help exited non-zero"
printf '%s\n' "$out" | grep -q "same-code.sh" || fail "same-code usage not returned"
out=$(bash "$hb" sweep --help) || fail "sweep --help exited non-zero"
printf '%s\n' "$out" | grep -q "pr-sweep.sh" || fail "pr-sweep usage not returned"
out=$(bash "$hb" review --help) || fail "review --help exited non-zero"
printf '%s\n' "$out" | grep -q "review.sh" || fail "review usage not returned"
printf '%s\n' "$help" | grep -qE '^ *5 +ci ' || fail "ci is not step 5"
out=$(bash "$hb" ci --help) || fail "ci --help exited non-zero"
printf '%s\n' "$out" | grep -q "ci-legs.sh" || fail "ci-legs usage not returned"

# install into a temporary HOME
tmp=$(mktemp -d) || fail "mktemp failed"
trap 'rm -rf "$tmp"' EXIT
bindir="$tmp/hbhome/bin"
skilldir="$tmp/home/.claude/skills/housebroken"
mkdir -p "$tmp/home"

dry=$(HOME="$tmp/home" HOUSEBROKEN_HOME="$tmp/hbhome" bash "$repo/install.sh" --dry-run) ||
  fail "--dry-run exited non-zero"
printf '%s\n' "$dry" | grep -qF "$bindir" || fail "--dry-run did not name $bindir"
printf '%s\n' "$dry" | grep -qF "$skilldir" || fail "--dry-run did not name $skilldir"
printf '%s\n' "$dry" | grep -q "VERSION" || fail "--dry-run did not mention the VERSION file"
[ -e "$bindir" ] && fail "--dry-run created $bindir"

HOME="$tmp/home" HOUSEBROKEN_HOME="$tmp/hbhome" bash "$repo/install.sh" >/dev/null ||
  fail "install exited non-zero"
[ -f "$bindir/housebroken" ] || fail "dispatcher not installed"
for f in "$repo"/scripts/*.sh; do
  [ -f "$bindir/$(basename "$f")" ] || fail "$(basename "$f") not installed"
done
[ -f "$skilldir/SKILL.md" ] || fail "SKILL.md not installed"

# the installed copy runs from its own directory
HOME="$tmp/home" HOUSEBROKEN_HOME="$tmp/hbhome" bash "$bindir/housebroken" help |
  grep -q "prior-art" || fail "installed dispatcher help failed"
HOME="$tmp/home" HOUSEBROKEN_HOME="$tmp/hbhome" bash "$bindir/housebroken" prior-art --help |
  grep -q "usage: prior-art.sh" || fail "installed dispatcher cannot find its scripts"

# the installed copy can say which version it is
want="housebroken $(sed -n 's/^version = "\(.*\)"/\1/p' "$repo/pyproject.toml" | head -1)"
got=$(HOME="$tmp/home" HOUSEBROKEN_HOME="$tmp/hbhome" bash "$bindir/housebroken" version) ||
  fail "installed dispatcher version exited non-zero"
[ "$got" = "$want" ] || fail "installed dispatcher says '$got', expected '$want'"
# one left beside the install by an older one does not speak for it
printf 'housebroken 0.0.1\n' > "$tmp/hbhome/VERSION"
got=$(HOME="$tmp/home" HOUSEBROKEN_HOME="$tmp/hbhome" bash "$bindir/housebroken" version)
[ "$got" = "$want" ] || fail "a stale VERSION beside the install won: '$got'"
rm -f "$tmp/hbhome/VERSION"

# a copy of the hook or the skill left behind by an upgrade is noted, and an
# up to date one is not
mkdir -p "$tmp/home/.claude/hooks"
printf 'old hook\n' > "$tmp/home/.claude/hooks/housebroken-gate.sh"
out=$(HOME="$tmp/home" bash "$hb" notes --list 2>&1)
printf '%s\n' "$out" | grep -q "housebroken-gate.sh is not this version's; run housebroken install-hook" || fail "a stale hook was not noted: $out"
out=$(HOME="$tmp/home" bash "$hb" install-hook 2>&1)
printf '%s\n' "$out" | grep -q "is not this version's" && fail "install-hook warned about the copy it was replacing: $out"
cmp -s "$repo/scripts/gate-hook.sh" "$tmp/home/.claude/hooks/housebroken-gate.sh" || fail "install-hook did not replace the stale hook"
printf 'old skill\n' > "$skilldir/SKILL.md"
out=$(HOME="$tmp/home" bash "$hb" notes --list 2>&1)
# a clone's skill is installed by install.sh, so the note names it
printf '%s\n' "$out" | grep -q "SKILL.md is not this version's; run bash install.sh" || fail "a stale skill was not noted: $out"
printf '%s\n' "$out" | grep -q "housebroken-gate.sh" && fail "a current hook was noted: $out"
# a pip install keeps the dispatcher beside the scripts and the skill in skill/,
# and its skill is installed by install-skill
mkdir -p "$tmp/pkg/skill"
cp -R "$repo/scripts" "$tmp/pkg/scripts"
cp "$hb" "$tmp/pkg/scripts/housebroken"
cp "$repo/skills/housebroken/SKILL.md" "$tmp/pkg/skill/SKILL.md"
out=$(HOME="$tmp/home" bash "$tmp/pkg/scripts/housebroken" notes --list 2>&1)
printf '%s\n' "$out" | grep -q "SKILL.md is not this version's; run housebroken install-skill" || fail "a pip install's stale skill was not noted: $out"
printf '%s\n' "$out" | grep -q "run bash install.sh" && fail "a pip install was told to run install.sh: $out"
cp "$repo/skills/housebroken/SKILL.md" "$skilldir/SKILL.md"
out=$(HOME="$tmp/home" bash "$hb" notes --list 2>&1)
printf '%s\n' "$out" | grep -q "is not this version's" && fail "current copies were noted: $out"

HOME="$tmp/home" HOUSEBROKEN_HOME="$tmp/hbhome" bash "$repo/install.sh" --uninstall >/dev/null ||
  fail "--uninstall exited non-zero"
[ -e "$bindir/housebroken" ] && fail "dispatcher survived uninstall"
[ -e "$bindir/VERSION" ] && fail "VERSION survived uninstall"
[ -e "$skilldir" ] && fail "skill directory survived uninstall"
for f in "$repo"/scripts/*.sh; do
  [ -e "$bindir/$(basename "$f")" ] && fail "$(basename "$f") survived uninstall"
done

rm -rf "$tmp"
trap - EXIT
echo "PASS $name"
