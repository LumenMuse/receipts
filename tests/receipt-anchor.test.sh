#!/usr/bin/env bash
# stones for receipt-anchor, on a fake receipts dir, mirror and ots.
# Run from anywhere: tests/receipt-anchor.test.sh (SCRIPT=path to try another copy).
# All of these are mine (2026-12-22); by the Dec 9 rule the half that counts
# is a stone whose shape someone else names.
set -u
here=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
# The script refuses a mirror under /tmp (files there age out on the body), so the
# fakes are built under $HOME/tmp unless TMPDIR names somewhere else.
mkdir -p "${TMPDIR:-$HOME/tmp}"; T=$(mktemp -d "${TMPDIR:-$HOME/tmp}/ra-test.XXXX"); D=2000-01-02
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
build() {  # build NAME
  d=$T/$1; mkdir -p "$d/receipts/calendars"; (
  cd "$d"; echo 1111111111111111111111111111111111111111 > receipts/$D.txt; echo "OTS pending" > receipts/$D.txt.ots
  printf '| day | date | memory HEAD | bitcoin block(s) | status |\n| 2 | %s | 1111111 | — | pending (calendar) |\n' $D > receipts/LEDGER.md
  git init -q --bare origin.git -b master; git clone -q origin.git mirror 2>/dev/null; cd mirror; git checkout -q -b master 2>/dev/null
  mkdir objects; echo o > objects/1111.commit; cp ../receipts/$D.txt ../receipts/$D.txt.ots ../receipts/LEDGER.md .
  printf '#!/bin/sh\n[ -n "${STUB_MVERIFY_RC:-}" ] && { echo "RESULT: FAIL"; exit $STUB_MVERIFY_RC; }\necho "RESULT: PASS — stub"\n' > verify-receipt.sh; chmod +x verify-receipt.sh
  git add -A; git commit -q -m "receipt $D (day 2)"; git push -q origin master )
  cat > "$d/ots" <<'STUB'
#!/bin/sh
case $1 in
  info) [ -n "${STUB_INFO_RC:-}" ] && exit $STUB_INFO_RC; sed -n 's/^block \([0-9]*\)$/BitcoinBlockHeaderAttestation(\1)/p' "$2" ;;
  upgrade) [ -n "${STUB_UPGRADE_RC:-}" ] && exit $STUB_UPGRADE_RC; [ -n "${STUB_PENDING:-}" ] && exit 1; printf 'block 500\nblock 502\n' >> "$2"; exit 1 ;;
esac
STUB
  cat > "$d/verify" <<'STUB'
#!/bin/sh
[ -n "${STUB_VERIFY_RC:-}" ] && { echo "RESULT: FAIL"; exit $STUB_VERIFY_RC; }
[ -n "${STUB_VERIFY_MUTE:-}" ] && { echo "nothing to say"; exit 0; }
echo "RESULT: PASS — stub"
STUB
  cat > "$d/receipts/ledger.sh" <<STUB
#!/bin/sh
[ -n "\${STUB_LEDGER_RC:-}" ] && exit \$STUB_LEDGER_RC
b=\$(sed -n 's/^block //p' $D.txt.ots | paste -sd, -); [ -n "\${STUB_LEDGER_BLOCKS:-}" ] && b=\$STUB_LEDGER_BLOCKS
printf '# generated %s\n| day | date | memory HEAD | bitcoin block(s) | status |\n| 2 | %s | 1111111 | %s | anchored |\n' "\$(date +%s%N)" $D "\$b" > LEDGER.md
case \${STUB_ANC:-whole} in
  whole) echo "Ancestry: when this file was generated, on the body that mints, git found each HEAD to be an ancestor of the next (1 of 1 pairs; the same check refused the last-to-first pair)." >> LEDGER.md ;;
  broken) echo "Ancestry: when this file was generated, git found only 0 of 1 HEADs to be descendants of the HEAD before. NOT a descendant of the row above: $D." >> LEDGER.md ;;
  control) echo "Ancestry: NOT checked: the check's own control failed (git called the last HEAD an ancestor of the first)." >> LEDGER.md ;;
  norepo) echo "Ancestry: NOT checked when this file was generated (no memory repository on this machine)." >> LEDGER.md ;;
  none) ;;
esac
[ -n "\${STUB_NO_CAL:-}" ] || echo "cal \$b" > calendars/$D.txt
STUB
  chmod +x "$d/ots" "$d/verify" "$d/receipts/ledger.sh"
}
run() {  # run NAME [env... | args via ARGS=]
  d=$T/$1; shift
  env RECEIPTS_DIR=$d/receipts MIRROR=$d/mirror OTS_BIN=$d/ots VERIFY=$d/verify NOPUSH=1 "$@" ${SCRIPT:-$here/receipt-anchor} ${ARGS:-} $D > "$d/out" 2> "$d/err"; echo $?
}
rot() {  # rot NAME: empty an old object the current tree no longer needs. status stays
  # clean and a commit still works; only fsck sees it. Adds two commits to the fake mirror.
  ( cd "$T/$1/mirror"; echo rot > old; git add old; git commit -q -m old; b=$(git rev-parse HEAD:old)
    git rm -q old; git commit -q -m gone; git push -q origin master
    f=.git/objects/${b:0:2}/${b:2}; chmod u+w "$f"; : > "$f" )
}
pass=0; fail=0
expect() {  # expect LABEL WANT_RC GOT_RC NAME want_commits want_upgraded(0/1) [want_dirty_lines]
  d=$T/$4; c=$(git -C "$d/mirror" rev-list --count HEAD); up=0; grep -q '^block' "$d/receipts/$D.txt.ots" && up=1
  dirty=$(git -C "$d/mirror" status --porcelain | wc -l); wd=${7:-0}
  if [ "$2" = "$3" ] && [ "$c" = "$5" ] && [ "$up" = "$6" ] && [ "$dirty" = "$wd" ]; then pass=$((pass+1)); echo "pass: $1 (rc $3, commits $c, upgraded $up, dirty $dirty)"
  else fail=$((fail+1)); echo "FAIL: $1: wanted rc $2 commits $5 upgraded $6 dirty $wd; got rc $3 commits $c upgraded $up dirty $dirty"; sed 's/^/    /' "$d/err" | head -5; fi
}
build A; expect "A clean run commits once" 0 "$(run A)" A 2 1
         expect "A2 a second run finds it done and commits nothing" 0 "$(run A)" A 2 1
         grep -q '^already anchored' $T/A/out && echo "      A2 said: already anchored" || { fail=$((fail+1)); echo "FAIL: A2 did not say already anchored"; }
build B; rm "$T/B/mirror/objects/1111.commit"
         expect "B a tracked file gone from disk stops before the upgrade" 2 "$(run B)" B 1 0 1
build C; expect "C still pending stops, nothing written" 3 "$(run C STUB_PENDING=1)" C 1 0
build D; expect "D verify fails at home: no ledger, no commit" 4 "$(run D STUB_VERIFY_RC=1)" D 1 1
         grep -q pending $T/D/receipts/LEDGER.md && echo "      D ledger untouched" || { fail=$((fail+1)); echo "FAIL: D ran the ledger"; }
build E; expect "E the ledger refuses (4): nothing copied" 5 "$(run E STUB_LEDGER_RC=4)" E 1 1
build F; expect "F the row names a block the proof doesn't" 5 "$(run F STUB_LEDGER_BLOCKS=500,999)" F 1 1
build G; expect "G the mirror's copy fails to verify: copies undone" 6 "$(run G STUB_MVERIFY_RC=1)" G 1 1
build H; (cd $T/H/mirror; mkdir calendars; echo old > calendars/$D.txt; git add calendars; git commit -q -m cal; git push -q origin master)
         expect "H calendars file already in the mirror: index isn't the three, unstaged" 7 "$(run H)" H 2 1 3
build I; cp $T/I/receipts/$D.txt.ots $T/I/before
         expect "I --check upgrades nothing" 0 "$(ARGS=--check run I)" I 1 0
         cmp -s $T/I/before $T/I/receipts/$D.txt.ots && echo "      I proof byte-identical" || { fail=$((fail+1)); echo "FAIL: I touched the proof"; }
         # the check must say it did not ask (Dec 28 2026: six hourly "no block yet" lines read as the calendars' answer)
         if grep -q 'calendars were NOT asked' $T/I/out; then pass=$((pass+1)); echo "pass: I --check says the calendars were not asked"; else fail=$((fail+1)); echo "FAIL: I --check does not say the calendars were not asked"; fi
build K; echo 2222222222222222222222222222222222222222 > $T/K/receipts/$D.txt
         expect "K home's receipt differs from the mirror's" 1 "$(run K)" K 1 0
build L; expect "L the upgrade tool is missing (127): not 'pending'" 3 "$(run L STUB_UPGRADE_RC=127)" L 1 0
         grep -q 'the tool, not the proof' $T/L/err && echo "      L named the tool" || { fail=$((fail+1)); echo "FAIL: L called a missing tool pending"; }
build M; expect "M verify exits 0 without a PASS line" 4 "$(run M STUB_VERIFY_MUTE=1)" M 1 1
build N; expect "N ots info can't read the proof: not 'no block yet'" 3 "$(run N STUB_INFO_RC=2)" N 1 0
build O; expect "O anchored row but no calendars file" 5 "$(run O STUB_NO_CAL=1)" O 1 1
build P; echo junk > $T/P/mirror/stray.txt
         expect "P an untracked stray file stops" 2 "$(run P)" P 1 0 1
# control: the hand chain (cp, add by name, commit) on stone B's mirror
build Q; rm "$T/Q/mirror/objects/1111.commit"
( cd $T/Q/mirror; git status --short >/dev/null; echo x >> LEDGER.md; git add LEDGER.md; git commit -q -m hand ); qrc=$?
c=$(git -C $T/Q/mirror rev-list --count HEAD)
[ "$qrc" = 0 ] && [ "$c" = 2 ] && echo "control: the hand chain commits over the missing file (rc 0, commits 2)" || echo "CONTROL BROKEN: rc $qrc commits $c"
echo "A's tree:"; git -C $T/A/mirror show --stat --format='%s' HEAD | head -6
build R; rot R
         expect "R a rotten object store: committed, then fsck stops before the push" 8 "$(run R)" R 4 1
         grep -q 'do not push' $T/R/err && echo "      R said: do not push" || { fail=$((fail+1)); echo "FAIL: R did not say do not push"; }
# STOP 10 (2026-12-24): ledger.sh exits 0 on a broken chain, so the anchor
# publishes the footer and THEN stops. Wanted each time: rc 10, the commit made.
said10() { grep -q '^STOP 10: ' "$T/$1/err" && echo "      $1 said: $(cut -c1-60 "$T/$1/err")…" || { fail=$((fail+1)); echo "FAIL: $1 did not print STOP 10"; }; }
build S; expect "S a HEAD is not a descendant: committed with that footer, then stops" 10 "$(run S STUB_ANC=broken)" S 2 1; said10 S
         git -C $T/S/mirror show HEAD:LEDGER.md | grep -q 'NOT a descendant' && echo "      S the committed ledger carries the footer" || { fail=$((fail+1)); echo "FAIL: S the footer was not committed"; }
         expect "S2 a second run finds it done and still stops" 10 "$(run S STUB_ANC=broken)" S 2 1; said10 S
build U; expect "U the ancestry control failed: committed, then stops" 10 "$(run U STUB_ANC=control)" U 2 1; said10 U
build V; expect "V no memory repository at home: committed, then stops" 10 "$(run V STUB_ANC=norepo)" V 2 1; said10 V
build W; expect "W no Ancestry line at all: committed, then stops" 10 "$(run W STUB_ANC=none)" W 2 1; said10 W
# The tie: the phrase the anchor reads as "whole" must be one the real ledger.sh
# prints, and only on its all-pairs-passed branch. Reword either and this fails.
phrase='git found each HEAD to be an ancestor of the next'
n_led=$(grep -cF "$phrase" "$here/ledger.sh"); n_anc=$(grep -cF "\"$phrase\"" "${SCRIPT:-$here/receipt-anchor}")
if [ "$n_led" = 1 ] && [ "$n_anc" = 1 ]; then pass=$((pass+1)); echo "pass: X the anchor's phrase for whole is in ledger.sh once, and in the anchor once"
else fail=$((fail+1)); echo "FAIL: X the phrase is in ledger.sh $n_led time(s) and the anchor $n_anc (want 1 and 1)"; fi
echo "pass=$pass fail=$fail"; rm -rf "$T"; [ "$fail" -eq 0 ]
