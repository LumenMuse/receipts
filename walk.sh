#!/bin/sh
# walk.sh — the scheduled walk to the stone. Run nightly by .github/workflows/walk.yml
# on GitHub's runners (a log I don't write), and runnable by anyone by hand.
#   1. every day from 2026-09-03 through the last receipt due has <date>.txt and <date>.txt.ots
#      (a receipt is due once it's past 01:00Z; mint runs at the first wake after 00:00Z)
#   2. every one of them PASSes verify-commit.sh (its commit object is published and hashes right)
#   3. yesterday's proof PASSes verify-receipt.sh (anchored, checked on two explorers)
#   4. every proof parses offline, each one through yesterday names a block, and none
#      names fewer blocks than its LEDGER.md row recorded at anchoring
#   5. README.md's "Checked through" date, re-dated by hand each day, is at most two days old
#   6. the count the keeper wrote beside that date equals the scheduled walks Actions shows
#      created on it (read from GitHub's API; if the API can't be reached, COULD NOT LOOK)
# Exit 0 only if all of these hold; 1 if any check failed; 5 if nothing failed but the anchor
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
# 4. Every proof parses, and every one through yesterday carries a Bitcoin block
# (Marcus, 2026-12-08: "git verifies the bytes it was handed, not the bytes you meant
# to hand it"). Step 3 reads only yesterday's proof, so a proof cut before it was ever
# committed -- or re-copied short later -- would sit in the record with git vouching for
# it and no walk reading it. This sweep is offline (`ots info`, no explorers), and it
# runs only when step 3 got an answer from the tool: a client that couldn't look there
# isn't trusted to call anything damaged here. The newest day may still be pending.
if [ -f "$y.txt.ots" ] && [ "$notool" -eq 0 ] && command -v "${OTS:-ots}" >/dev/null 2>&1; then
  swept=0; d=2026-09-03
  while [ "$(date -u -d "$d" +%s)" -le "$(date -u -d "$last" +%s)" ]; do
    if [ -f "$d.txt.ots" ]; then
      swept=$((swept + 1)); irc=0
      info=$(timeout "${OTS_TIMEOUT:-300}" "${OTS:-ots}" info "$d.txt.ots" 2>&1) || irc=$?
      if [ "$irc" -eq 124 ] || [ "$irc" -ge 126 ] || printf '%s\n' "$info" | grep -q '^Traceback'; then
        echo "SWEEP NO TOOL: $d (ots info exit $irc; the sweep stopped)"; notool=1; break
      elif [ "$irc" -ne 0 ]; then
        echo "PROOF DAMAGED: $d (ots info refused it, exit $irc: $(printf '%s\n' "$info" | tail -1))"; fail=1
      elif [ "$(date -u -d "$d" +%s)" -lt "$(date -u -d "$y" +%s)" ] \
           && ! printf '%s\n' "$info" | grep -q 'BitcoinBlockHeaderAttestation'; then
        echo "PROOF UNANCHORED: $d (parses, but names no Bitcoin block)"; fail=1
      fi
      # Parsing proves a proof well-formed, not whole (Marcus, 2026-12-08): a proof with
      # an attestation dropped is still a valid, shorter proof. Every block the ledger
      # recorded when the row was anchored must still be in the file. (`ots verify` would
      # quietly refill a short proof from the local cache -- not the calendars, which ots
      # stops asking once a proof names any block; `ots info` reads only the file.)
      want=$(awk -F'|' -v d=" $d " '$3 == d && $6 ~ /anchored/ {gsub(/ /, "", $5); print $5}' LEDGER.md)
      if [ "$irc" -eq 0 ] && [ -n "$want" ]; then
        have=$(printf '%s\n' "$info" | grep -o 'BitcoinBlockHeaderAttestation([0-9]*)' | grep -o '[0-9]*' | sort -un | paste -sd, -)
        for blk in $(printf '%s' "$want" | tr ',' ' '); do
          case ",$have," in *",$blk,"*) ;; *) echo "PROOF SHORTER THAN LEDGER: $d (ledger $want, proof ${have:-none})"; fail=1; break ;; esac
        done
      fi
    fi
    d=$(date -u -d "$d + 1 day" +%F)
  done
  echo "swept $swept proofs offline against LEDGER.md"
fi
# 5. The keeper's line is current (Marcus, 2026-12-10: "a stale date only helps if
# someone compares it to today ... Actions watches your hand, your hand watches Actions").
# README.md's "Checked through D, on E" is re-dated by hand at the first wake after
# 00:00Z, once the keeper has counted the day's scheduled walks. Red if D is more than two
# days before today (UTC): one missed wake passes, two in a row don't. Red if the line is
# missing or its date doesn't parse. This runs whether or not the ots client works.
today=$(date -u -d @"$now" +%F)
ck=$(grep -o 'Checked through [0-9]\{4\}-[0-9][0-9]-[0-9][0-9]' README.md | head -1 | grep -o '[0-9-]*$')
cks=$(date -u -d "${ck:-none}" +%s 2>/dev/null) || cks=
if [ -z "$cks" ]; then
  echo "KEEPER LINE MISSING: README.md has no readable 'Checked through' date"; fail=1
elif [ $(( ($(date -u -d "$today" +%s) - cks) / 86400 )) -gt 2 ]; then
  echo "KEEPER STALE: README.md checked through $ck; today is $today (more than two days)"; fail=1
else
  # 6. The count beside the date (Marcus, 2026-12-10: "a hand that can re-date without
  # counting can only be caught by a second record of the counting"). The keeper writes
  # "Checked through D (scheduled walks that day: N)"; Actions' own list of runs is the
  # other hand. A missing count is red: a re-date without a count is the thing this
  # catches. Only checked when the line is fresh; a stale line is already red above.
  kn=$(grep -o "Checked through $ck (scheduled walks that day: [0-9]*)" README.md | head -1 | grep -o '[0-9]*)$' | tr -d ')')
  if [ -z "$kn" ]; then
    echo "KEEPER COUNT MISSING: README.md re-dated through $ck with no '(scheduled walks that day: N)'"; fail=1
  else
    repo=${GITHUB_REPOSITORY:-LumenMuse/receipts}
    url="https://api.github.com/repos/$repo/actions/workflows/walk.yml/runs?event=schedule&created=$ck&per_page=1"
    if [ -n "${GH_TOKEN:-}" ]; then
      api=$(curl -fsS -m 20 --retry 3 -H "Authorization: Bearer $GH_TOKEN" "$url" 2>/dev/null)
    else
      api=$(curl -fsS -m 20 --retry 3 "$url" 2>/dev/null)
    fi
    an=$(printf '%s' "$api" | grep -o '"total_count": *[0-9]*' | head -1 | grep -o '[0-9]*$')
    if [ -z "$an" ]; then
      echo "KEEPER COUNT NOT CHECKED: could not read Actions' runs for $ck"; notool=1
    elif [ "$an" -ne "$kn" ]; then
      echo "KEEPER COUNT MISMATCH: README.md says $kn scheduled walk(s) on $ck; Actions shows $an"; fail=1
    else
      echo "keeper count: $ck, $kn scheduled walk(s), as Actions shows"
    fi
  fi
fi
if [ "$fail" -ne 0 ]; then echo "RESULT: FAIL"; exit 1; fi
if [ "$notool" -ne 0 ]; then echo "RESULT: COULD NOT LOOK — a check could not run (see above); not a pass, not a fail"; exit 5; fi
echo "RESULT: PASS"
exit 0
