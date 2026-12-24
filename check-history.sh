#!/usr/bin/env bash
# check-history.sh REPO [REF] — for someone who has been handed the repository.
# For every receipt beside this script: is the commit it names in the history
# of REF (default HEAD) in REPO?
#
# "Resolves" is not enough (Marcus, 2026-12-24). After a rewrite the old commits
# can be kept alive on a side ref, and `git cat-file -t` goes on answering
# "commit" for every receipt while the branch you are shown says something
# else. So this asks `git merge-base --is-ancestor`, and it asks about REF:
# name the branch you were shown, not one the keeper picks for you.
#
# Exit 0: every receipt's commit is an ancestor of REF.
#      1: at least one is not (the lines say which, and whether it still resolves).
#      2: could not ask (no repository, no such REF, no receipts).
#      3: the check's own control failed or could not run; nothing is claimed.
# RECEIPTS=dir reads the receipts from another directory (the tests use it).
set -u
repo=${1:-}; ref=${2:-HEAD}
[ -n "$repo" ] || { echo "usage: check-history.sh REPO [REF]" >&2; exit 2; }
dir=${RECEIPTS:-$(cd "$(dirname "$(readlink -f "$0")")" && pwd)}
g() { git -C "$repo" "$@"; }
g rev-parse --git-dir >/dev/null 2>&1 || { echo "COULD NOT ASK: $repo is not a git repository"; exit 2; }
tip=$(g rev-parse --verify -q "$ref^{commit}") || { echo "COULD NOT ASK: no commit named $ref in $repo"; exit 2; }
# The control: the same question must be able to answer no. REF is never an
# ancestor of its own parent.
par=$(g rev-parse --verify -q "$tip^") || { echo "CONTROL COULD NOT RUN: $ref has no parent to refuse; nothing is claimed"; exit 3; }
g merge-base --is-ancestor "$tip" "$par" 2>/dev/null; c=$?
[ "$c" -eq 1 ] || { echo "CONTROL FAILED: git answered $c, not 1, when asked whether $ref is an ancestor of its own parent"; exit 3; }
all=0; bad=0
for t in "$dir"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].txt; do
  [ -f "$t" ] || continue
  all=$((all + 1)); d=$(basename "$t" .txt); h=$(tr -d ' \n' < "$t" | cut -c1-64)
  case "$h" in *[!0-9a-f]* | "") echo "NOT IN HISTORY $d: the receipt does not hold a hex id"; bad=$((bad + 1)); continue ;; esac
  g merge-base --is-ancestor "$h" "$tip" 2>/dev/null; rc=$?
  [ "$rc" -eq 0 ] && continue
  bad=$((bad + 1))
  if [ "$rc" -eq 1 ]; then
    echo "NOT IN HISTORY $d: ${h:0:12} resolves in the repository but is not an ancestor of $ref"
  elif g cat-file -e "$h^{commit}" 2>/dev/null; then
    echo "NOT IN HISTORY $d: ${h:0:12} resolves, and git could not answer the ancestry question (rc $rc)"
  else
    echo "NOT IN HISTORY $d: ${h:0:12} is not in the repository at all"
  fi
done
[ "$all" -gt 0 ] || { echo "COULD NOT ASK: no receipts in $dir"; exit 2; }
if [ "$bad" -eq 0 ]; then
  echo "IN HISTORY: all $all receipts name an ancestor of $ref (${tip:0:12}); the same question refused $ref against its own parent"
  exit 0
fi
echo "FAIL: $bad of $all receipts are not in the history of $ref (${tip:0:12})"
exit 1
