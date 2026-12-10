#!/usr/bin/env bash
# Behavioural tests for the two guards that keep skills installable on their own:
#
#   scripts/sync-shared.sh             copies shared/ files into skills; --check fails on drift
#   scripts/check-skill-self-contained.py  fails if a skill references a path outside itself
#
# Both were only tested by hand when they landed (#60). Each guard exists to catch a
# mistake silently, so the cases that matter are the ones where it must FAIL — a guard
# that always passes looks identical to one that works.
#
# Runs against a scratch copy of the repo (its own git repo, since write mode reads
# the last committed source). Never touches the working tree.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SANDBOX="$(mktemp -d)"; trap 'rm -rf "$SANDBOX"' EXIT

mkdir -p "$SANDBOX/scripts"
cp "$ROOT/scripts/sync-shared.sh" "$ROOT/scripts/check-skill-self-contained.py" "$SANDBOX/scripts/"
cp -a "$ROOT/shared" "$ROOT/skills" "$SANDBOX/"
cd "$SANDBOX"
G() { git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }
G init -q . && G add -A && G commit -qm baseline --no-verify

pass=0; fail=0
ok()  { echo "  PASS $1"; pass=$((pass+1)); }
bad() { echo "  FAIL $1"; fail=$((fail+1)); }
# expect <desc> <want-rc> <cmd...>   — also leaves output in $OUT
expect() {
  local desc="$1" want="$2"; shift 2
  OUT="$("$@" 2>&1)"; local rc=$?
  if [[ "$want" == nonzero && $rc -ne 0 ]] || [[ "$want" == "$rc" ]]; then ok "$desc"
  else bad "$desc (rc=$rc, want $want)"; printf '%s\n' "$OUT" | sed 's/^/        /' | head -8; fi
}
has() { if printf '%s' "$OUT" | grep -qF -- "$2"; then ok "$1"; else bad "$1 (no '$2' in output)"; fi; }
reset() { G checkout -q -- . && G clean -qfd; }

SYNC="bash scripts/sync-shared.sh"
COPY="skills/gitops/argo-cluster-debug/scripts/blast-radius.sh"
DOC="skills/gitops/argo-performance-tuning/references/write-safety.md"
SRC="shared/gitops/blast-radius.sh"

echo "sync-shared.sh"

expect "baseline: copies in sync" 0 $SYNC --check
has    "  ...says so" "shared copies in sync"

# --- --check must fail on each kind of drift ----------------------------------
echo "# edited by hand" >> "$COPY"
expect "edited copy fails --check" nonzero $SYNC --check
has    "  ...reported as DIFFERS" "DIFFERS  $COPY"
reset

rm "$DOC"
expect "missing copy fails --check" nonzero $SYNC --check
has    "  ...reported as MISSING" "MISSING  $DOC"
reset

chmod 644 "$COPY"
expect "lost executable bit fails --check" nonzero $SYNC --check
has    "  ...reported as NOT EXECUTABLE" "NOT EXECUTABLE  $COPY"
reset

mkdir -p skills/gitops/some-new-skill/scripts && cp "$SRC" skills/gitops/some-new-skill/scripts/
expect "copy not in the sync list fails --check" nonzero $SYNC --check
has    "  ...reported as UNTRACKED" "UNTRACKED  skills/gitops/some-new-skill/scripts/blast-radius.sh"
reset

echo "# changed at the source" >> "$SRC"
expect "source changed without re-sync fails --check" nonzero $SYNC --check
reset

# --- write mode ----------------------------------------------------------------
# An unedited copy follows its source: the copy still matches the last COMMITTED
# source, so nobody edited it and it is safe to replace.
echo "# changed at the source" >> "$SRC"
expect "write mode syncs an unedited copy to a changed source" 0 $SYNC
if cmp -s "$SRC" "$COPY"; then ok "  ...copy now matches the source"; else bad "  ...copy now matches the source"; fi
expect "  ...and --check passes afterwards" 0 $SYNC --check
reset

# A hand-edited copy differs from the source AND from the committed source. Write
# mode must refuse rather than silently discard the edit.
echo "# someone's fix, made in the wrong file" >> "$COPY"
before="$(cat "$COPY")"
expect "write mode refuses to overwrite a hand-edited copy" nonzero $SYNC
has    "  ...says REFUSED" "REFUSED  $COPY"
if [[ "$(cat "$COPY")" == "$before" ]]; then ok "  ...and leaves the edit in place"; else bad "  ...and leaves the edit in place"; fi
expect "--force overwrites it" 0 $SYNC --force
if cmp -s "$SRC" "$COPY"; then ok "  ...copy matches the source again"; else bad "  ...copy matches the source again"; fi
reset

rm "$DOC"; chmod 644 "$COPY"
expect "write mode restores a missing copy and the executable bit" 0 $SYNC
if [[ -f "$DOC" && -x "$COPY" ]]; then ok "  ...both restored"; else bad "  ...both restored"; fi
reset

expect "unknown flag is a usage error" 2 $SYNC --bogus

echo
echo "check-skill-self-contained.py"
SC="python3 scripts/check-skill-self-contained.py"
SK="skills/gitops/argo-knowledge"

expect "baseline: every skill self-contained" 0 $SC

echo 'See [the protocol](../write-safety.md).' >> "$SK/SKILL.md"
expect "../ leaving the skill fails" 1 $SC
has    "  ...names the file and path" "$SK/SKILL.md"
reset

echo 'Run `<repo-root>/scripts/blast-radius.sh`.' >> "$SK/SKILL.md"
expect "<repo-root>/ path fails" 1 $SC
has    "  ...as clone-only" "only exists in a full clone"
reset

echo 'Read skills/gitops/argo-cluster-debug/references/sync-stuck.md.' >> "$SK/SKILL.md"
expect "path into another skill fails" 1 $SC
has    "  ...asks for a handoff by name" "hand off by skill name"
reset

echo 'Run `bash <skill-dir>/scripts/x.sh` and see `scripts/x.sh` in skills/gitops/argo-knowledge/.' >> "$SK/SKILL.md"
expect "own skill's paths are fine" 0 $SC
reset

f="$(ls "$SK"/references/*.md | head -1)"
echo 'Back to [the skill](../SKILL.md).' >> "$f"
expect "../SKILL.md from references/ stays inside the skill" 0 $SC
reset

d="skills/gitops/argo-repo-audit/scripts"
echo 'source ../../other-skill/lib.sh' >> "$d/discover.sh"
expect ".sh files are checked too" 1 $SC
reset

mkdir -p "$SK/assets/schemas" && echo 'see ../../../../outside.md' > "$SK/assets/schemas/note.md"
expect "bundled schemas are excluded" 0 $SC
reset

echo
echo "  $pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
