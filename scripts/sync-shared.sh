#!/usr/bin/env bash
# Copy files from shared/ into the skills that use them, or check that the copies match.
#
# Why copies: a skill is installed as its own directory — `npx skills add`, a catalog
# install, or the Lightspeed image mounting /skills/<product>/<skill>. Anything a skill
# references outside its own directory (../write-safety.md, <repo-root>/scripts/...)
# is missing in those installs, and the agent silently improvises instead. So each
# skill carries its own copy, and shared/ stays the single place to edit.
#
# usage: scripts/sync-shared.sh           write the copies
#        scripts/sync-shared.sh --force   write them even over a copy that was edited by hand
#        scripts/sync-shared.sh --check   exit 1 if a copy is missing, differs, or is not
#                                         in the list below
#
# Write mode replaces a copy only when that is safe: it is missing, already matches,
# or still matches the last committed version of its source (nobody edited it). A copy
# that differs from both was edited by hand -- move that change into shared/ first, or
# pass --force to discard it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# source|destination — one line per copy. Add a line when a new skill starts using a
# shared file.
MAP='
shared/gitops/write-safety.md|skills/gitops/argo-cluster-debug/references/write-safety.md
shared/gitops/write-safety.md|skills/gitops/argo-performance-tuning/references/write-safety.md
shared/gitops/blast-radius.sh|skills/gitops/argo-cluster-debug/scripts/blast-radius.sh
shared/gitops/blast-radius.sh|skills/gitops/argo-performance-tuning/scripts/blast-radius.sh
shared/gitops/blast-radius.sh|skills/gitops/argo-repo-audit/scripts/blast-radius.sh
'

mode="${1:-write}"
case "$mode" in
  write|--force|--check) ;;
  *) echo "usage: $0 [--check|--force]" >&2; exit 2 ;;
esac

# True when dst still holds the last committed content of src, i.e. it was not edited
# by hand since the last sync.
unedited_copy() {
  local src="$1" dst="$2"
  git rev-parse --git-dir >/dev/null 2>&1 || return 1
  git show "HEAD:$src" 2>/dev/null | cmp -s - "$dst"
}

drift=0
refused=0
dests=""
while IFS='|' read -r src dst; do
  [ -z "$src" ] && continue
  if [ ! -f "$src" ]; then
    echo "ERROR: shared source missing: $src" >&2
    exit 1
  fi
  dests="${dests}${dst}
"
  if [ "$mode" = "--check" ]; then
    if [ ! -f "$dst" ]; then
      echo "MISSING  $dst  (from $src)"; drift=1
    elif ! cmp -s "$src" "$dst"; then
      echo "DIFFERS  $dst  (from $src)"; drift=1
    elif [ -x "$src" ] && [ ! -x "$dst" ]; then
      echo "NOT EXECUTABLE  $dst  (source is executable)"; drift=1
    fi
  else
    if [ -f "$dst" ] && ! cmp -s "$src" "$dst" && [ "$mode" != "--force" ] \
       && ! unedited_copy "$src" "$dst"; then
      echo "REFUSED  $dst  (edited by hand; differs from $src and from its last committed source)" >&2
      refused=1
      continue
    fi
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    if [ -x "$src" ]; then chmod 755 "$dst"; else chmod 644 "$dst"; fi
    echo "synced   $dst"
  fi
done <<EOF
$MAP
EOF

if [ "$mode" = "--check" ]; then
  # A file under skills/ named like a shared source but not in MAP is a leftover copy
  # that nothing keeps in sync -- it would go stale without CI noticing.
  for base in $(printf '%s\n' "$MAP" | awk -F'|' 'NF==2 {n=split($1,p,"/"); print p[n]}' | sort -u); do
    while IFS= read -r found; do
      [ -z "$found" ] && continue
      if ! printf '%s' "$dests" | grep -qxF "$found"; then
        echo "UNTRACKED  $found  (named like a shared file but not in scripts/sync-shared.sh)"; drift=1
      fi
    done <<LIST
$(find skills -type f -name "$base" 2>/dev/null)
LIST
  done
  if [ "$drift" -ne 0 ]; then
    echo "Shared copies are out of sync. Change the source in shared/ (not the copy), then" >&2
    echo "run: make sync-shared. Remove or register UNTRACKED files." >&2
    exit 1
  fi
  echo "shared copies in sync"
elif [ "$refused" -ne 0 ]; then
  echo "Some copies were edited by hand and left alone. Move those edits into shared/," >&2
  echo "or re-run with --force to discard them." >&2
  exit 1
fi
