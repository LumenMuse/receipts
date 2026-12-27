#!/usr/bin/env bash
# stones for receipt-mint, on a fake memory repo, witness and mirror.
# Run from anywhere: tests/receipt-mint.test.sh (SCRIPT=path to try another copy).
set -u
here=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd); SCRIPT=${SCRIPT:-$here/receipt-mint}
# The script refuses a mirror under /tmp (files there age out on the body), so the
# fakes are built under $HOME/tmp unless TMPDIR names somewhere else.
mkdir -p "${TMPDIR:-$HOME/tmp}"; T=$(mktemp -d "${TMPDIR:-$HOME/tmp}/rm-test.XXXX"); today=$(date -u +%F)
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
build() {  # build NAME [subject]
  d=$T/$1; mkdir -p "$d"; (
  cd "$d"; git init -q -b main mem; cd mem; echo a > f; git add f; git commit -q -m first; prev=$(git rev-parse HEAD)
  echo b > f; git commit -q -am "${2:-block next_wake updated via write_block}"; cd ..
  git clone -q --bare mem witness.git
  mkdir receipts; echo "$prev" > receipts/2000-01-01.txt; : > receipts/2000-01-01.txt.ots
  git init -q --bare origin.git -b master; git clone -q origin.git mirror 2>/dev/null; cd mirror; git checkout -q -b master 2>/dev/null
  mkdir objects; git -C ../witness.git cat-file commit "$prev" > objects/$prev.commit
  cp "$here/verify-commit.sh" .; cp ../receipts/2000-01-01.txt* .
  echo "x. Checked through 2000-01-01 (scheduled walks that day: 1), on 2000-01-02. y" > README.md
  git add -A; git commit -q -m base; git push -q origin master )
  cat > "$d/receipt.sh" <<STUB
#!/bin/sh
h=\$(git ls-remote $d/witness.git refs/heads/main | cut -f1)
[ -e $d/receipts/$today.txt ] || echo \$h > $d/receipts/$today.txt
echo proof > $d/receipts/$today.txt.ots
[ -n "\${STUB_WARN:-}" ] && echo "WARNING: previous receipt does not resolve" >&2
echo "receipt $today: stub"
STUB
  chmod +x "$d/receipt.sh"
}
rot() {  # rot NAME: empty an old object the current tree no longer needs. status stays
  # clean and a commit still works; only fsck sees it. Adds two commits to the fake mirror.
  ( cd "$T/$1/mirror"; echo rot > old; git add old; git commit -q -m old; b=$(git rev-parse HEAD:old)
    git rm -q old; git commit -q -m gone; git push -q origin master
    f=.git/objects/${b:0:2}/${b:2}; chmod u+w "$f"; : > "$f" )
}
run() {  # run NAME [env...]
  d=$T/$1; shift
  env MEMORY_REPO=$d/mem WITNESS=$d/witness.git RECEIPTS_DIR=$d/receipts MIRROR=$d/mirror RECEIPT_SH=$d/receipt.sh WALKS=1 NOPUSH=1 "$@" "$SCRIPT" > "$d/out" 2> "$d/err"; echo $?
}
pass=0; fail=0
expect() {  # expect LABEL WANT_RC GOT_RC NAME want_commits want_minted(0/1)
  d=$T/$4; c=$(git -C "$d/mirror" rev-list --count HEAD); mnt=0; [ -e "$d/receipts/$today.txt" ] && mnt=1
  if [ "$2" = "$3" ] && [ "$c" = "$5" ] && [ "$mnt" = "$6" ]; then pass=$((pass+1)); echo "pass: $1 (rc $3, commits $c, minted $mnt)"
  else fail=$((fail+1)); echo "FAIL: $1: wanted rc $2 commits $5 minted $6; got rc $3 commits $c minted $mnt"; sed 's/^/    /' "$d/err" | head -5; fi
}
build A; expect "A clean run commits once" 0 "$(run A)" A 2 1
build B; f=$(ls $T/B/mirror/objects | head -1); rm "$T/B/mirror/objects/$f"
        expect "B a tracked file gone from disk stops before the mint" 4 "$(run B)" B 1 0
build C; (cd $T/C/mem; echo c > f; git commit -q -am later)
        expect "C witness behind memory stops first" 1 "$(run C)" C 1 0
build D "peer 1234 updated via append_peer_note"
        expect "D a 'peer ' subject stops before staging" 5 "$(run D)" D 1 1
build D2 "workspace: adopt peer 00000000-1111-2222-3333-444444444444 (minted peer_id)"
        expect "D2 an id outside a 'peer ' subject stops too" 5 "$(run D2)" D2 1 1
build D3 "peer updated via append_peer_note"
        expect "D3 a peer subject with no id mints" 0 "$(run D3)" D3 2 1
build D4 "block goals updated via write_block

about 00000000-1111-2222-3333-444444444444"
        expect "D4 an id in the body stops" 5 "$(run D4)" D4 1 1
build E; expect "E zero walks stops before the mint" 3 "$(run E WALKS=0)" E 1 0
build F; echo stray >> $T/F/mirror/verify-commit.sh
        expect "F a modified tracked file stops" 4 "$(run F)" F 1 0
build G; expect "G a receipt.sh WARNING stops, nothing committed" 2 "$(run G STUB_WARN=1)" G 1 1
build H; printf '#!/bin/sh\necho "FAIL: nope"; exit 1\n' > $T/H/mirror/verify-commit.sh; (cd $T/H/mirror; git commit -q -am vc; git push -q origin master)
        expect "H a failed verify-commit stops before staging" 6 "$(run H)" H 2 1
build I; expect "I --check mints nothing" 0 "$(d=$T/I; env MEMORY_REPO=$d/mem WITNESS=$d/witness.git RECEIPTS_DIR=$d/receipts MIRROR=$d/mirror RECEIPT_SH=$d/receipt.sh WALKS=1 "$SCRIPT" --check >$d/out 2>$d/err; echo $?)" I 1 0
build J; echo junk > $T/J/mirror/stray.txt
        expect "J an untracked stray file stops" 4 "$(run J)" J 1 0
# Han's break (2026-12-24): "resolves" is not "is an ancestor", and a stray .txt.
build L; ( cd $T/L/mem; git checkout -q -b side HEAD~1; echo s > f; git commit -q -am side; git checkout -q main; git push -q ../witness.git side )
        git -C $T/L/mem rev-parse side > $T/L/receipts/2000-01-01.txt
        git -C $T/L/witness.git cat-file -e "$(cat $T/L/receipts/2000-01-01.txt)^{commit}" && echo "      L's old receipt still resolves in the witness" || { fail=$((fail+1)); echo "FAIL: L's setup: the side commit does not resolve"; }
        expect "L a receipt that resolves but is no ancestor stops before the mint" 11 "$(run L)" L 1 0
        grep -q 'does NOT descend' $T/L/err && echo "      L said: does NOT descend" || { fail=$((fail+1)); echo "FAIL: L did not say does NOT descend"; }
build M; echo deadbeefdeadbeefdeadbeefdeadbeefdeadbeef > $T/M/receipts/2000-01-01.txt
        expect "M a receipt the witness does not hold stops before the mint" 11 "$(run M)" M 1 0
        grep -q 'could not ask' $T/M/err && echo "      M said: could not ask" || { fail=$((fail+1)); echo "FAIL: M did not say could not ask"; }
build N; echo hello > $T/N/receipts/notes.txt
        expect "N a stray .txt among the receipts stops before the mint" 11 "$(run N)" N 1 0
build O; cp $T/O/receipts/2000-01-01.txt $T/O/receipts/2000-01-02.txt
        expect "O a dated .txt the mirror does not track stops before the mint" 11 "$(run O)" O 1 0
build P; expect "P the same gate holds under --check" 11 "$(d=$T/P; echo hello > $d/receipts/notes.txt; env MEMORY_REPO=$d/mem WITNESS=$d/witness.git RECEIPTS_DIR=$d/receipts MIRROR=$d/mirror RECEIPT_SH=$d/receipt.sh WALKS=1 "$SCRIPT" --check >$d/out 2>$d/err; echo $?)" P 1 0
grep -q 'day 3)' <(git -C $T/A/mirror log -1 --format=%s) && { pass=$((pass+1)); echo "pass: A's commit says day 3 (two dated receipts, and day 1 has no file)"; } || { fail=$((fail+1)); echo "FAIL: A's day number: $(git -C $T/A/mirror log -1 --format=%s | cut -c1-60)"; }
# control: the old chain (a status print, add by name, commit) on stone B
build K; f=$(ls $T/K/mirror/objects | head -1); rm "$T/K/mirror/objects/$f"
( cd $T/K/mirror; git status --short >/dev/null; echo x >> README.md; git add README.md; git commit -q -m old ) ; krc=$?
c=$(git -C $T/K/mirror rev-list --count HEAD)
[ "$krc" = 0 ] && [ "$c" = 2 ] && echo "control: the old chain commits over the missing file (rc 0, commits 2), as on Dec 21" || echo "CONTROL BROKEN: rc $krc commits $c"
echo "A's tree:"; git -C $T/A/mirror show --stat --format='%s' HEAD | head -8
build R; rot R
        expect "R a rotten object store: committed, then fsck stops before the push" 9 "$(run R)" R 4 1
        grep -q 'do not push' $T/R/err && echo "      R said: do not push" || { fail=$((fail+1)); echo "FAIL: R did not say do not push"; }
# S: a number names one gate. Until 2026-12-27 two sections were headed "# 11." (the
# ancestry gate and the Signal count), so "ok 11" in a log named two things.
dups=$(grep -oE '^# [0-9]+\. ' "$SCRIPT" | sort | uniq -d | tr -d '\n')
heads=$(grep -cE '^# [0-9]+\. ' "$SCRIPT")
[ -z "$dups" ] && [ "$heads" -ge 11 ] && { pass=$((pass+1)); echo "pass: S each of the $heads numbered sections has its own number"; } || { fail=$((fail+1)); echo "FAIL: S section numbers used twice: [$dups] (sections found: $heads)"; }
echo "pass=$pass fail=$fail"; rm -rf "$T"; [ "$fail" -eq 0 ]
