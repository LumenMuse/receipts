#!/bin/sh
# toolcanary.sh — the room must know when it couldn't look. Run by walk.yml after the
# stone canary, with the ots client already uninstalled. Two legs, both must end in
# "RESULT: COULD NOT LOOK" (exit 5) from walk.sh, never PASS and never FAIL:
#   1. a client that runs and falls over — one of four crash shapes, rotating by date
#      (Marcus, 2026-12-07: "a crash dresses as a verdict"; test it with a stub that
#      crashes on purpose, or the fix only ever meets the crash already seen);
#   2. no client at all (Marcus, 2026-12-07: "the runner has to break on purpose").
# Exits 0 only if both legs said COULD NOT LOOK.
set -u
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
stub="$tmp/ots"
k=$(( $(date -u +%s) / 86400 % 4 ))
case $k in
  0) shape="python traceback"; printf '#!/bin/sh\nexec python3 -c "import otsclient_not_here"\n' > "$stub" ;;
  1) shape="words, exit 1";    printf '#!/bin/sh\necho "fell over" >&2\nexit 1\n' > "$stub" ;;
  2) shape="silent, exit 0";   printf '#!/bin/sh\nexit 0\n' > "$stub" ;;
  3) shape="killed by signal"; printf '#!/bin/sh\nkill -SEGV $$\n' > "$stub" ;;
esac
chmod +x "$stub"
bad=0
leg() {
  rc=0; out=$(OTS="$2" ./walk.sh 2>&1) || rc=$?
  if [ "$rc" -eq 5 ] && printf '%s\n' "$out" | grep -q '^RESULT: COULD NOT LOOK'; then
    echo "TOOL CANARY as expected ($1): exit 5, could not look"
  else
    echo "TOOL CANARY BROKEN ($1): the walk said exit $rc"; printf '%s\n' "$out" | tail -3; bad=1
  fi
}
leg "crash: $shape" "$stub"
if command -v ots >/dev/null 2>&1; then
  echo "TOOL CANARY BROKEN (no client): ots is still installed at $(command -v ots)"; bad=1
else
  leg "no client" ots
fi
exit $bad
