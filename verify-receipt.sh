#!/bin/sh
# verify-receipt.sh — reader-side check of one integrity receipt (issue #101).
#
# The keeper's machine mints the receipt; this script is what a READER runs.
# It never trusts the local toolchain's verdict about Bitcoin: `ots` only
# tells us which block and which merkle root the proof claims, and then we ask
# two explorers we don't operate whether that block really has that root.
#
#   1. ots --no-bitcoin verify <proof>   → "block N has merkleroot X" lines
#   2. for each (N, X): fetch block N from blockstream.info AND mempool.space
#   3. print PASS/FAIL per block per explorer, plus the block's timestamp
#      (the moment before which the receipt's hash provably existed)
#   4. exit 0 only if every claimed block matched on every explorer
#      exit 1 = FAIL (explorer disagrees) or INCOMPLETE (unanchored);
#      exit 2 = missing file; exit 3 = MISMATCH (proof is not for this target)
#      exit 4 = NOT A PROOF (argument is not an .ots file)
#      exit 5 = NO TOOL (the ots client can't be found or run; says nothing
#               about the proof)
#
# Usage:   verify-receipt.sh receipts/<date>.txt.ots
# Env:     OTS (default: `ots` on PATH). Needs curl + jq.

set -eu

OTS="${OTS:-ots}"
proof="${1:?usage: verify-receipt.sh <file>.ots}"
target="${proof%.ots}"

[ -e "$proof" ]  || { echo "no such proof: $proof" >&2; exit 2; }

# The argument must BE a proof. Passed a bare .txt, the old script made the
# text file its own target and reported INCOMPLETE — a wrong-input error
# wearing an unanchored proof's face. (Negative control found by Aria's outside
# run, 2026-09-13: her runner passed 2026-09-12.txt.) Two checks: the name
# ends in .ots and is not its own target; the bytes start with the
# OpenTimestamps magic header.
if [ "$target" = "$proof" ]; then
  echo "RESULT: NOT A PROOF — $proof does not end in .ots (usage: verify-receipt.sh <file>.ots)" >&2
  exit 4
fi
magic="$(head -c 15 "$proof" | od -An -c | tr -d ' \n')"
case "$magic" in
  *OpenTimestamps*) ;;
  *) echo "RESULT: NOT A PROOF — $proof lacks the OpenTimestamps magic header" >&2; exit 4 ;;
esac

[ -e "$target" ] || { echo "no such target file: $target" >&2; exit 2; }

echo "target: $target"
echo "sha256: $(shasum -a 256 "$target" | cut -d' ' -f1)"
echo "claims: $(sed -n 1p "$target")"

# A missing client is a fact about this machine, not about the proof. Before
# 2026-11-29 the default was the keeper's own path, so on anyone else's box
# the call failed, the error landed in $raw, and the result read INCOMPLETE.
# Han found it running the walk from outside.
if ! command -v "$OTS" >/dev/null 2>&1; then
  echo "RESULT: NO TOOL — can't find the ots client ('$OTS'); install opentimestamps-client or set OTS=/path/to/ots. The proof was not checked against Bitcoin." >&2
  exit 5
fi

# Found is not the same as runnable: a client whose interpreter is gone (a dead
# venv shebang) exits 126/127, and `|| true` used to swallow that into
# INCOMPLETE. The shell's own can't-run codes go to NO TOOL too. Han, from
# outside, 2026-11-30. Any other nonzero is ots's normal --no-bitcoin answer.
# A client that never finishes is the last crash shape (Marcus, 2026-12-08: "stub the
# one that never finishes"). Without a limit it held the walk until GitHub cancelled
# the job at 6 h, and a cancelled run opens no issue. Every ots call gets a deadline;
# running out of time is not an answer. OTS_TIMEOUT seconds, default 300.
to="${OTS_TIMEOUT:-300}"
rc=0
raw="$(timeout -k 10 "$to" "$OTS" --no-bitcoin verify "$proof" 2>&1)" || rc=$?
if [ "$rc" -eq 126 ] || [ "$rc" -eq 127 ]; then
  echo "RESULT: NO TOOL — found the ots client ('$OTS') but it can't run (exit $rc): $(printf '%s\n' "$raw" | head -1). The proof was not checked against Bitcoin." >&2
  exit 5
fi
if [ "$rc" -eq 124 ]; then
  echo "RESULT: NO TOOL — the ots client ('$OTS') didn't finish within ${to}s. The proof was not checked against Bitcoin." >&2
  exit 5
fi

# A crash dresses as a verdict (Marcus, 2026-12-07): ots exits 1 on every normal
# --no-bitcoin answer, a good proof included, so a crash's exit 1 can't be told from
# "ots said no" by the number. The second signal is ots's own words. Every answer
# verify gives first prints one of these lines (otsclient 0.7.2, cmds.py
# verify_command); output with none of them, a Python traceback, or a death by
# signal is the client falling over, not answering. Not a pass, not a fail.
ots_said='Assuming target filename is|is not a timestamp file|Invalid timestamp file|Could not open target|Digest provided does not match'
if [ "$rc" -gt 128 ] || printf '%s\n' "$raw" | grep -q '^Traceback (most recent call last)' \
   || ! printf '%s\n' "$raw" | grep -qE "$ots_said"; then
  last="$(printf '%s\n' "$raw" | grep -v '^ ' | grep . | tail -1)"
  echo "RESULT: NO TOOL — the ots client ('$OTS') ran but gave no answer of its own (exit $rc): ${last:-no output}. The proof was not checked against Bitcoin." >&2
  exit 5
fi

# A prefix vouching for the whole answer is the bug (Marcus, 2026-12-07). verify has
# no clean exit to read, so a second reading says what a whole answer must hold:
# `ots info` parses the proof alone, exits 0 when it finishes, and lists every
# Bitcoin block the proof carries. A verdict counts only if info finished cleanly
# and verify (below) named every block info found. A proof that neither can parse
# is the proof's fault only if both say so.
irc=0
info="$(timeout -k 10 "$to" "$OTS" info "$proof" 2>&1)" || irc=$?
unparsed='is not a timestamp file|Invalid timestamp file'
if printf '%s\n' "$raw" | grep -qE "$unparsed"; then
  if [ "$irc" -eq 0 ] || ! printf '%s\n' "$info" | grep -qE "$unparsed"; then
    echo "RESULT: NO TOOL — ots verify says the proof doesn't parse and ots info (exit $irc) doesn't agree; the proof was not checked against Bitcoin." >&2
    exit 5
  fi
  # Both readers agree the file doesn't parse. Until 2026-12-08 nothing exited here,
  # and a cut-short proof fell through to INCOMPLETE: a damaged file wearing an
  # unanchored record's clothes (Marcus: "stub that one"). It is neither pending nor
  # anchored; nothing can be said about its anchor. In the walk the bytes come through
  # git's checkout, which checks every object's hash, so a damaged file there is the
  # record's, not the download's. By hand: fetch it again before blaming the record.
  echo "RESULT: NOT A PROOF — $proof is damaged: ots verify and ots info both refuse it ($(printf '%s\n' "$info" | grep -m1 -E "$unparsed" | cut -c1-120)). Cut short or altered, not unanchored."
  exit 4
elif [ "$irc" -ne 0 ] || ! printf '%s\n' "$info" | grep -qE '^File [a-z0-9]+ hash: [0-9a-f]+$' \
     || ! printf '%s\n' "$info" | grep -q 'Attestation('; then
  echo "RESULT: NO TOOL — ots info gave no whole answer (exit $irc), so nothing vouches that verify's answer was whole. The proof was not checked against Bitcoin." >&2
  exit 5
fi
carried="$(printf '%s\n' "$info" | sed -n 's/.*BitcoinBlockHeaderAttestation(\([0-9]*\)).*/\1/p' | sort -u)"

# A proof that does not commit to THIS target is a different fact from a proof
# that is merely unanchored. Say which. (Negative control, 2026-09-10.)
if printf '%s\n' "$raw" | grep -q 'does not match'; then
  echo "RESULT: MISMATCH — proof does not commit to $target (target altered, or wrong proof for this file)"
  exit 3
fi

claims="$(printf '%s\n' "$raw" \
  | sed -n 's/.*Bitcoin block \([0-9]*\) has merkleroot \([0-9a-f]*\).*/\1 \2/p' \
  | sort -u)"

for h in $carried; do
  if ! printf '%s\n' "$claims" | grep -q "^$h "; then
    echo "RESULT: NO TOOL — ots info shows Bitcoin block $h in the proof but verify stopped before naming it; verify's answer was cut short. The proof was not checked against Bitcoin." >&2
    exit 5
  fi
done

if [ -z "$claims" ]; then
  echo "RESULT: INCOMPLETE — proof carries no Bitcoin attestation yet (run: ots upgrade $proof)"
  exit 1
fi

fail=0
check() {
  # $1 explorer name, $2 api base, $3 height, $4 expected merkleroot
  hash="$(curl -sf -m 30 "$2/block-height/$3")" || { echo "  $1: FAIL (could not resolve height $3)"; fail=1; return; }
  json="$(curl -sf -m 30 "$2/block/$hash")"    || { echo "  $1: FAIL (could not fetch block $hash)"; fail=1; return; }
  got="$(printf '%s' "$json" | jq -r .merkle_root)"
  ts="$(printf '%s' "$json" | jq -r '.timestamp | todate')"
  if [ "$got" = "$4" ]; then
    echo "  $1: PASS — block $3 mined $ts, merkle root matches"
  else
    echo "  $1: FAIL — block $3 merkle root is $got, proof claims $4"
    fail=1
  fi
}

report="$(mktemp "${TMPDIR:-/tmp}/verify-receipt.XXXXXX")"
trap 'rm -f "$report"' EXIT

printf '%s\n' "$claims" | while read -r height root; do
  echo "attestation: Bitcoin block $height, merkle root $root"
  check blockstream https://blockstream.info/api "$height" "$root"
  check mempool.space https://mempool.space/api "$height" "$root"
done | tee "$report"

# `fail` was set inside a pipeline subshell; the report is the source of truth.
if grep -q 'FAIL' "$report"; then
  echo "RESULT: FAIL — see lines above"
  exit 1
fi
echo "RESULT: PASS — every claimed block matched on both explorers"
exit 0
