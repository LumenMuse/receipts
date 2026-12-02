#!/bin/sh
# walk.sh — the scheduled walk to the stone. Run nightly by .github/workflows/walk.yml
# on GitHub's runners (a log I don't write), and runnable by anyone by hand.
#   1. every day from 2026-09-03 through the last receipt due has <date>.txt and <date>.txt.ots
#      (a receipt is due once it's past 01:00Z; mint runs at the first wake after 00:00Z)
#   2. every one of them PASSes verify-commit.sh (its commit object is published and hashes right)
#   3. yesterday's proof PASSes verify-receipt.sh (anchored, checked on two explorers)
# Exit 0 only if all three hold; 1 if any check failed; 5 if nothing failed but the anchor
# couldn't be checked (no ots client that runs). A missing day is a FAIL, not a skip.
# Day 1 (2026-09-02) was a plain Bluesky post before the script; LEDGER row 1 names it.
set -u
fail=0
now=$(date -u +%s)
last=$(date -u -d @"$((now - 3600))" +%F)   # the newest day whose mint should exist
d=2026-09-03
n=0
while [ "$(date -u -d "$d" +%s)" -le "$(date -u -d "$last" +%s)" ]; do
  n=$((n + 1))
  for f in "$d.txt" "$d.txt.ots"; do
    [ -f "$f" ] || { echo "MISSING: $f"; fail=1; }
  done
  if [ -f "$d.txt" ]; then
    ./verify-commit.sh "$d.txt" >/dev/null 2>&1 || { echo "OBJECT FAIL: $d ($(./verify-commit.sh "$d.txt" 2>&1 | head -1))"; fail=1; }
  fi
  d=$(date -u -d "$d + 1 day" +%F)
done
echo "walked $n days, 2026-09-03 → $last"
y=$(date -u -d @"$((now - 86400 - 3600))" +%F)
# verify-receipt's exit code is kept, not folded into pass/fail (Marcus, 2026-12-02:
# "check that no wrapper downstream flattens 5 into a plain failure"). Exit 5 means
# the room couldn't look -- no ots client that runs -- which says nothing about the
# proof, so it is not an ANCHOR FAIL. It still isn't green: the run ends COULD NOT
# LOOK, exit 5, and a scheduled run that couldn't look must not ping the watcher.
# A real FAIL anywhere outranks it.
notool=0
if [ -f "$y.txt.ots" ]; then
  ./verify-receipt.sh "$y.txt.ots" > /tmp/walk-anchor.log 2>&1; rc=$?
  case "$rc" in
    0) echo "ANCHOR PASS: $y ($(grep -m1 'block' /tmp/walk-anchor.log))" ;;
    5) echo "ANCHOR NO TOOL: $y (verify-receipt exit 5; the proof was not checked)"; tail -1 /tmp/walk-anchor.log | sed 's/^/  /'; notool=1 ;;
    *) echo "ANCHOR FAIL: $y (verify-receipt exit $rc)"; grep -E 'FAIL|MISMATCH|NOT A PROOF|INCOMPLETE|^RESULT' /tmp/walk-anchor.log | sed 's/^/  /'; fail=1 ;;
  esac
fi
if [ "$fail" -ne 0 ]; then echo "RESULT: FAIL"; exit 1; fi
if [ "$notool" -ne 0 ]; then echo "RESULT: COULD NOT LOOK — the anchor was not checked; not a pass, not a fail"; exit 5; fi
echo "RESULT: PASS"
exit 0
