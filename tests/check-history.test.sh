#!/usr/bin/env bash
# stones for check-history.sh. The shape is Marcus's (2026-12-24): rewrite the
# branch, keep the old commits alive on a side ref, and every receipt still
# "resolves". Case B must fail the script while the README's old instruction
# (`git cat-file -t`) passes all three receipts: that pass is the control.
# Run from anywhere: tests/check-history.test.sh (SCRIPT=path to try another copy).
set -u
here=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
S=${SCRIPT:-$here/check-history.sh}
mkdir -p "${TMPDIR:-$HOME/tmp}"; T=$(mktemp -d "${TMPDIR:-$HOME/tmp}/ch-test.XXXX")
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
pass=0; fail=0
ok() { pass=$((pass + 1)); echo "pass: $1"; }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }
want() {  # want NAME RC PATTERN -- ran into $out/$rc
  if [ "$rc" -eq "$2" ] && grep -q -- "$3" <<<"$out"; then ok "$1 (rc $rc)"; else no "$1: rc $rc, wanted $2 and /$3/; said: $(head -3 <<<"$out" | tr '\n' ' ')"; fi
}
mk() {  # mk NAME: a repository with three commits and a receipt for each
  mkdir -p "$T/$1/r" && git init -q -b main "$T/$1/repo" && (
    cd "$T/$1/repo" && for i in 1 2 3; do echo "day $i" > f && git add f && git commit -q -m "day $i" && git rev-parse HEAD > "../r/2000-01-0$i.txt"; done)
}
run() { out=$(RECEIPTS="$T/$1/r" "$S" "${@:2}" 2>&1); rc=$?; }

mk A; run A "$T/A/repo"
want "A an honest history: all three in" 0 "IN HISTORY: all 3"

mk B; ( cd "$T/B/repo" && git branch -q kept && git reset -q --hard HEAD~2 && echo "another day 2" > f && git commit -q -am "rewritten" )
old=0; for t in "$T"/B/r/*.txt; do [ "$(git -C "$T/B/repo" cat-file -t "$(cat "$t")" 2>/dev/null)" = commit ] && old=$((old + 1)); done
[ "$old" -eq 3 ] && ok "B control: after the rewrite, cat-file -t still says commit for 3 of 3" || no "B control: cat-file -t passed only $old of 3; the fixture is not Marcus's case"
run B "$T/B/repo"
want "B rewritten branch, old commits on a side ref: refused" 1 "FAIL: 2 of 3"
grep -q "NOT IN HISTORY 2000-01-03: .* resolves in the repository but is not an ancestor" <<<"$out" && ok "B names day 3 and says it still resolves" || no "B did not name day 3 as resolving: $out"
grep -q "2000-01-01" <<<"$out" && no "B flagged day 1, which the rewrite kept" || ok "B leaves day 1 alone (the rewrite kept it)"
run B "$T/B/repo" kept
want "B asked about the side ref the keeper kept: passes, which is why REF is the reader's to name" 0 "IN HISTORY: all 3"

mk C; echo 1111111111111111111111111111111111111111 > "$T/C/r/2000-01-02.txt"; run C "$T/C/repo"
want "C a receipt naming a commit that is gone" 1 "2000-01-02: 111111111111 is not in the repository at all"

mk D; echo "not a hash" > "$T/D/r/2000-01-02.txt"; run D "$T/D/repo"
want "D a receipt that holds no id" 1 "2000-01-02: the receipt does not hold a hex id"

mkdir -p "$T/E/r" && git init -q -b main "$T/E/repo" && ( cd "$T/E/repo" && echo x > f && git add f && git commit -q -m one && git rev-parse HEAD > ../r/2000-01-01.txt ); run E "$T/E/repo"
want "E one commit, so the control has nothing to refuse" 3 "CONTROL COULD NOT RUN"

mk F; run F "$T/F/r"
want "F not a repository" 2 "COULD NOT ASK"
run F "$T/F/repo" nosuchref
want "F no such ref" 2 "COULD NOT ASK: no commit named nosuchref"

mk G; rm "$T"/G/r/*.txt; run G "$T/G/repo"
want "G no receipts: not a pass" 2 "COULD NOT ASK: no receipts"

mk H; mkdir "$T/H/bin"; real=$(command -v git)
cat > "$T/H/bin/git" <<FAKE
#!/usr/bin/env bash
case " \$* " in *" merge-base --is-ancestor "*) exit 0 ;; *) exec "$real" "\$@" ;; esac
FAKE
chmod +x "$T/H/bin/git"; out=$(PATH="$T/H/bin:$PATH" RECEIPTS="$T/H/r" "$S" "$T/H/repo" 2>&1); rc=$?
want "H a git that says yes to everything: the control stops it" 3 "CONTROL FAILED"

rm -rf "$T"
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
