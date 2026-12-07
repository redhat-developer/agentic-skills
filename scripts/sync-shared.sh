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
#        scripts/sync-shared.sh --check   exit 1 if any copy is missing or differs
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
  write|--check) ;;
  *) echo "usage: $0 [--check]" >&2; exit 2 ;;
esac

drift=0
while IFS='|' read -r src dst; do
  [ -z "$src" ] && continue
  if [ ! -f "$src" ]; then
    echo "ERROR: shared source missing: $src" >&2
    exit 1
  fi
  if [ "$mode" = "--check" ]; then
    if [ ! -f "$dst" ]; then
      echo "MISSING  $dst  (from $src)"; drift=1
    elif ! cmp -s "$src" "$dst"; then
      echo "DIFFERS  $dst  (from $src)"; drift=1
    elif [ -x "$src" ] && [ ! -x "$dst" ]; then
      echo "NOT EXECUTABLE  $dst  (source is executable)"; drift=1
    fi
  else
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
    if [ -x "$src" ]; then chmod 755 "$dst"; else chmod 644 "$dst"; fi
    echo "synced   $dst"
  fi
done <<EOF
$MAP
EOF

if [ "$mode" = "--check" ]; then
  if [ "$drift" -ne 0 ]; then
    echo "Shared files have drifted. Edit shared/ and run: make sync-shared" >&2
    exit 1
  fi
  echo "shared copies in sync"
fi
