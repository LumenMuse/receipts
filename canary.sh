#!/bin/sh
# canary.sh — the stone that must go red (Marcus, 2026-11-27: "keep one stone that's
# deliberately wrong and expect it red every night. If that stone ever goes green, the
# checker has gone blind"). Run by walk.yml after the real walk, every run.
# On a throwaway copy of this repository it corrupts ONE day's published commit object
# (one byte appended), runs walk.sh on the copy, and exits 0 only if the walk went red
# AND named that day. The wrong stone rotates by date, so over one cycle every day gets
# to be the wrong one: a walk that quietly stopped reaching some stones goes red here.
# The real repository is never touched.
set -u
src=$(pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -a "$src/." "$tmp/"
cd "$tmp" || exit 1
first=$(date -u -d 2026-09-03 +%s)
now=$(date -u +%s)
n=$(( (now - 3600 - first) / 86400 + 1 ))   # the days walk.sh will walk
k=$(( (now / 86400) % n ))
day=$(date -u -d "2026-09-03 + $k day" +%F)
h=$(cut -c1-40 "$day.txt")
[ -f "objects/$h.commit" ] || { echo "CANARY BROKEN: no object to corrupt for $day"; exit 1; }
printf 'x' >> "objects/$h.commit"
echo "canary: corrupted the commit object for $day (day $((k + 1)) of $n)"
out=$(./walk.sh 2>&1); rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "^OBJECT FAIL: $day "; then
  echo "CANARY RED as expected: the walk caught $day"
else
  printf '%s\n' "$out" | tail -5
  echo "CANARY GREEN: the walk did not catch a corrupted $day (exit $rc). The checker has gone blind."
  exit 1
fi

# The second stone: yesterday's proof cut short (Marcus, 2026-12-08: "if a truncated
# download can produce 'yesterday's proof, no block', that's a tool failure wearing a
# record's clothes. Stub that one."). It must read NOT A PROOF, never INCOMPLETE:
# a cut-short anchored proof used to read as merely unanchored. The cut point
# rotates by date across the file, past the magic header.
tmp2=$(mktemp -d)
trap 'rm -rf "$tmp" "$tmp2"' EXIT
cp -a "$src/." "$tmp2/"
cd "$tmp2" || exit 1
y=$(date -u -d @"$((now - 86400 - 3600))" +%F)
[ -f "$y.txt.ots" ] || { echo "CANARY BROKEN: no proof for $y to cut"; exit 1; }
size=$(wc -c < "$y.txt.ots")
cut=$(( 40 + (now / 86400) % (size - 40) ))
head -c "$cut" "$y.txt.ots" > cut.ots && mv cut.ots "$y.txt.ots"
echo "canary: cut $y's proof to $cut of $size bytes"
out=$(./walk.sh 2>&1); rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "^ANCHOR FAIL: $y " \
   && printf '%s\n' "$out" | grep -q 'RESULT: NOT A PROOF' && ! printf '%s\n' "$out" | grep -q 'INCOMPLETE'; then
  echo "CANARY RED as expected: the walk read $y's cut proof as damaged, not pending"
else
  printf '%s\n' "$out" | tail -5
  echo "CANARY WRONG: a cut-short proof for $y did not read NOT A PROOF (exit $rc)."
  exit 1
fi

# The third stone: an older proof cut BEFORE it was committed (Marcus, 2026-12-08: "git
# verifies the bytes it was handed, not the bytes you meant to hand it ... cut it
# before"). Cut one proof from before yesterday, commit the cut, clone the commit, and
# walk the clone: git's checkout passes it, so only the walk can catch it, and it must
# name that day. The day and the cut point rotate by date.
tmp3=$(mktemp -d); tmp4=$(mktemp -d)
trap 'rm -rf "$tmp" "$tmp2" "$tmp3" "$tmp4"' EXIT
cp -a "$src/." "$tmp3/"
cd "$tmp3" || exit 1
m=$(( ($(date -u -d "$y" +%s) - first) / 86400 ))   # days before yesterday
old=$(date -u -d "2026-09-03 + $(( (now / 86400) % m )) day" +%F)
size=$(wc -c < "$old.txt.ots")
cut=$(( 40 + (now / 86400 / 7) % (size - 40) ))
head -c "$cut" "$old.txt.ots" > cut.ots && mv cut.ots "$old.txt.ots"
git -c user.name=canary -c user.email=canary@invalid commit -q -a -m "canary: cut $old" || { echo "CANARY BROKEN: could not commit the cut"; exit 1; }
git clone -q "$tmp3" "$tmp4/r" && cd "$tmp4/r" || { echo "CANARY BROKEN: could not clone the cut"; exit 1; }
git fsck >/dev/null 2>&1 || { echo "CANARY BROKEN: git refused its own commit"; exit 1; }
echo "canary: committed $old's proof cut to $cut of $size bytes; git fsck passes the clone"
out=$(./walk.sh 2>&1); rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "^PROOF DAMAGED: $old "; then
  echo "CANARY RED as expected: the walk read $old's committed cut as damaged"
else
  printf '%s\n' "$out" | tail -5
  echo "CANARY GREEN: a proof cut before commit ($old) went unread (exit $rc)."
  exit 1
fi

# The fourth stone: a whole, well-formed, SHORTER proof (Marcus, 2026-12-08: "parsing
# proves a proof is well-formed, not whole"). Take a proof the ledger anchored in two
# or more blocks, drop one block's attestation with shorten.py, check `ots info` still
# parses it, and the walk must say it names fewer blocks than its ledger row. The day
# rotates over the multi-block rows before yesterday.
tmp5=$(mktemp -d)
trap 'rm -rf "$tmp" "$tmp2" "$tmp3" "$tmp4" "$tmp5"' EXIT
cp -a "$src/." "$tmp5/"
cd "$tmp5" || exit 1
rows=$(awk -F'|' -v y=" $y " '$6 ~ /anchored/ && $5 ~ /,/ && $3 < y {gsub(/ /, "", $3); gsub(/ /, "", $5); print $3 "|" $5}' LEDGER.md)
c=$(printf '%s\n' "$rows" | grep -c .)
[ "$c" -gt 0 ] || { echo "CANARY BROKEN: no multi-block ledger row to shorten"; exit 1; }
row=$(printf '%s\n' "$rows" | sed -n "$(( (now / 86400) % c + 1 ))p")
sday=${row%%|*}; blk=$(printf '%s' "${row#*|}" | tr ',' '\n' | tail -1)
"${OTS_PYTHON:-python3}" "$src/shorten.py" "$sday.txt.ots" short.ots "$blk" || { echo "CANARY BROKEN: shorten.py failed on $sday"; exit 1; }
mv short.ots "$sday.txt.ots"
"${OTS:-ots}" info "$sday.txt.ots" >/dev/null 2>&1 || { echo "CANARY BROKEN: the shortened $sday proof doesn't parse, so it tests nothing"; exit 1; }
echo "canary: dropped block $blk from $sday's proof (ledger ${row#*|}); ots info still parses it"
out=$(./walk.sh 2>&1); rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "^PROOF SHORTER THAN LEDGER: $sday "; then
  echo "CANARY RED as expected: the walk read $sday's whole-but-shorter proof against its ledger row"
else
  printf '%s\n' "$out" | tail -5
  echo "CANARY GREEN: a well-formed proof missing block $blk ($sday) passed (exit $rc)."
  exit 1
fi

# The fifth stone: the keeper's hand stops (Marcus, 2026-12-10: "the hand is the last open
# seam"). Set README.md's "Checked through" date to three days ago, as if two first-
# after-midnight wakes in a row went by without re-dating it; the walk must say KEEPER
# STALE and name that date. The other checks are untouched, so this is the only reason.
tmp6=$(mktemp -d)
trap 'rm -rf "$tmp" "$tmp2" "$tmp3" "$tmp4" "$tmp5" "$tmp6"' EXIT
cp -a "$src/." "$tmp6/"
cd "$tmp6" || exit 1
stale=$(date -u -d @"$((now - 3 * 86400))" +%F)
grep -q 'Checked through [0-9-]*' README.md || { echo "CANARY BROKEN: no 'Checked through' line to age"; exit 1; }
sed -i "s/Checked through [0-9-]*/Checked through $stale/" README.md
echo "canary: aged the keeper's line to 'Checked through $stale'"
out=$(./walk.sh 2>&1); rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "^KEEPER STALE: README.md checked through $stale;"; then
  echo "CANARY RED as expected: the walk read the keeper's line, three days old, as stale"
else
  printf '%s\n' "$out" | tail -5
  echo "CANARY GREEN: a keeper's line three days old ($stale) passed (exit $rc)."
  exit 1
fi

# The sixth stone: the hand re-dates without counting (Marcus, 2026-12-10: "a hand that
# can re-date without counting can only be caught by a second record of the counting").
# Keep the line's date, add one to the count beside it; the walk must ask Actions and
# say KEEPER COUNT MISMATCH for that date. If the walk couldn't reach the API it says
# COULD NOT LOOK instead, and that is not red: the stone went unread, so the canary fails.
tmp7=$(mktemp -d)
trap 'rm -rf "$tmp" "$tmp2" "$tmp3" "$tmp4" "$tmp5" "$tmp6" "$tmp7"' EXIT
cp -a "$src/." "$tmp7/"
cd "$tmp7" || exit 1
line=$(grep -o 'Checked through [0-9-]* (scheduled walks that day: [0-9]*)' README.md | head -1)
[ -n "$line" ] || { echo "CANARY BROKEN: no counted 'Checked through' line to falsify"; exit 1; }
cday=$(printf '%s\n' "$line" | grep -o '[0-9]\{4\}-[0-9][0-9]-[0-9][0-9]')
cn=$(printf '%s\n' "$line" | grep -o '[0-9]*)$' | tr -d ')')
wrong=$((cn + 1))
sed -i "s/Checked through $cday (scheduled walks that day: $cn)/Checked through $cday (scheduled walks that day: $wrong)/" README.md
echo "canary: told the keeper's line $wrong scheduled walk(s) on $cday, not $cn"
out=$(./walk.sh 2>&1); rc=$?
if [ "$rc" -eq 1 ] && printf '%s\n' "$out" | grep -q "^KEEPER COUNT MISMATCH: README.md says $wrong scheduled walk(s) on $cday;"; then
  echo "CANARY RED as expected: the walk checked the keeper's count for $cday against Actions"
  exit 0
fi
printf '%s\n' "$out" | tail -5
echo "CANARY GREEN: a keeper's count off by one ($wrong for $cday) went unchallenged (exit $rc)."
exit 1
