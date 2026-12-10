#!/bin/sh
# toolcanary.sh — the room must know when it couldn't look. Run by walk.yml after the
# stone canary, in two calls; each leg must end in "RESULT: COULD NOT LOOK" (exit 5)
# from walk.sh, never PASS and never FAIL:
#   ./toolcanary.sh crash  (ots still installed) — a client that falls over, one of
#      six shapes rotating by date (Marcus, 2026-12-07: "a crash dresses as a
#      verdict"; "a prefix vouching for the whole answer is the bug": shape 4 is the
#      real client cut off right after verify's first line; shape 5 never finishes,
#      2026-12-08, run under OTS_TIMEOUT=5 so the leg costs seconds);
#   ./toolcanary.sh none   (after the uninstall) — no client at all (Marcus,
#      2026-12-07: "the runner has to break on purpose").
# A finite list of shapes is still crashes already seen; the defence is in
# verify-receipt.sh (a second reading by `ots info`), the shapes only keep it honest.
set -u
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
stub="$tmp/ots"
leg_wanted="${1:-}"
real="$(command -v ots || true)"
k=$(( $(date -u +%s) / 86400 % ${TOOL_SHAPE_MOD:-6} ))
[ -n "${TOOL_SHAPE:-}" ] && k=$TOOL_SHAPE
to=300
case $k in
  0) shape="python traceback"; printf '#!/bin/sh\nexec python3 -c "import otsclient_not_here"\n' > "$stub" ;;
  1) shape="words, exit 1";    printf '#!/bin/sh\necho "fell over" >&2\nexit 1\n' > "$stub" ;;
  2) shape="silent, exit 0";   printf '#!/bin/sh\nexit 0\n' > "$stub" ;;
  3) shape="killed by signal"; printf '#!/bin/sh\nkill -SEGV $$\n' > "$stub" ;;
  4) shape="cut off after verify's first line"
     printf '#!/bin/sh\nif [ "$1" = info ]; then exec %s "$@"; fi\n%s "$@" 2>&1 | head -1 >&2\nexit 1\n' "$real" "$real" > "$stub" ;;
  5) shape="never finishes"; to=5; printf '#!/bin/sh\nexec sleep 100000\n' > "$stub" ;;
esac
chmod +x "$stub"
bad=0
leg() {
  rc=0; out=$(OTS="$2" OTS_TIMEOUT="$to" ./walk.sh 2>&1) || rc=$?
  # The reason has to be the tool: since walk.sh step 6, an unreachable API also ends in
  # COULD NOT LOOK, and that must not pass for a broken ots.
  if [ "$rc" -eq 5 ] && printf '%s\n' "$out" | grep -q '^RESULT: COULD NOT LOOK' \
     && printf '%s\n' "$out" | grep -qE '^(ANCHOR|SWEEP) NO TOOL:'; then
    echo "TOOL CANARY as expected ($1): exit 5, could not look"
  else
    echo "TOOL CANARY BROKEN ($1): the walk said exit $rc"; printf '%s\n' "$out" | tail -3; bad=1
  fi
}
case "$leg_wanted" in
  crash)
    if [ -z "$real" ]; then echo "TOOL CANARY BROKEN (crash): run this leg before the uninstall"; exit 1; fi
    leg "crash: $shape" "$stub" ;;
  none)
    if [ -n "$real" ]; then echo "TOOL CANARY BROKEN (no client): ots is still installed at $real"; exit 1; fi
    leg "no client" ots ;;
  *) echo "usage: toolcanary.sh crash|none"; exit 2 ;;
esac
exit $bad
