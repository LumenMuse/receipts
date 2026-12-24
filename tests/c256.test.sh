#!/usr/bin/env bash
# Stones for c256/ (the SHA-256 commitment prototype). Each "pass" is a line
# that could have said FAIL; the flat-list design (v1) is kept here as the
# control that Izzy's first break really breaks, and the version 2 tree
# (tests/control/c256_v2.py) as the control for the second: its proofs say
# which neighbouring branches are empty.
here=$(cd "$(dirname "$0")/.." && pwd)
top=$(mktemp -d); trap 'rm -rf "$top"' EXIT
export C256_MASTER_HEX=$(printf '%064d' 7) GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
fails=0
ok() { if [ "$2" = "$3" ]; then echo "pass: $1"; else echo "FAIL: $1 (got '$2', want '$3')"; fails=$((fails + 1)); fi; }
c() { python3 "$here/c256/c256.py" "$@"; }
k() { python3 "$here/c256/check.py" "$@" >/dev/null 2>&1; echo $?; }
g() { git -C "$top/r" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }

mkdir "$top/r" && g init -q . && mkdir "$top/r/peers"
printf 'alpha\n' >"$top/r/peers/a.md"; printf 'beta\n' >"$top/r/peers/b.md"; printf 'notes\n' >"$top/r/n.md"
g add . && g commit -q -m one; one=$(g rev-parse HEAD)
D=2026-12-24
r1=$(c root "$top/r" "$one" $D)
ok "the root is 64 hex" "$(grep -cE '^[0-9a-f]{64}$' <<<"$r1")" 1
ok "the same commit and day give the same root" "$(c root "$top/r" "$one" $D)" "$r1"

# --- the root moves when it should
printf 'alphb\n' >"$top/r/peers/a.md"; g commit -q -am byte; r=$(c root "$top/r" HEAD $D)
ok "one byte changed: the root changes" "$([ "$r" != "$r1" ] && echo moved)" moved
g reset -q --hard "$one"; g mv peers/a.md peers/c.md; g commit -q -m rename; r=$(c root "$top/r" HEAD $D)
ok "a rename, same bytes: the root changes" "$([ "$r" != "$r1" ] && echo moved)" moved
g reset -q --hard "$one"; printf 'beta\n' >"$top/r/peers/a.md"; printf 'alpha\n' >"$top/r/peers/b.md"; g commit -q -am swap; r=$(c root "$top/r" HEAD $D)
ok "two files' contents swapped: the root changes" "$([ "$r" != "$r1" ] && echo moved)" moved
g reset -q --hard "$one"
ok "control: back at the first commit, the first root" "$(c root "$top/r" HEAD $D)" "$r1"
ok "another day, same commit: another root (salts are per day)" "$([ "$(c root "$top/r" "$one" 2026-12-25)" != "$r1" ] && echo moved)" moved

# --- the object store, not the working directory
printf 'edited, not committed\n' >"$top/r/peers/a.md"
ok "an uncommitted edit doesn't reach the root" "$(c root "$top/r" "$one" $D)" "$r1"
g checkout -q -- peers/a.md

# --- a disclosure
c open "$top/r" "$one" $D peers/a.md >"$top/a.json"
printf 'alpha\n' >"$top/a.bytes"; printf 'alphb\n' >"$top/a.bad"
ok "the right file verifies (check.py)" "$(k "$r1" "$top/a.json" "$top/a.bytes")" 0
ok "the right file verifies (c256.py check)" "$(c check "$r1" "$top/a.json" "$top/a.bytes" >/dev/null; echo $?)" 0
ok "one byte changed: refused" "$(k "$r1" "$top/a.json" "$top/a.bad")" 1
ok "one byte changed: refused by c256.py check too" "$(c check "$r1" "$top/a.json" "$top/a.bad" >/dev/null; echo $?)" 1
ok "another day's root: refused" "$(k "$(c root "$top/r" "$one" 2026-12-25)" "$top/a.json" "$top/a.bytes")" 1
shape=$(python3 - "$top" <<'PY'
import json, sys
t = sys.argv[1]; a = json.load(open(t + "/a.json"))
def w(name, **kw): d = dict(a); d.update(kw); json.dump(d, open(t + "/" + name, "w"))
w("wrongpath.json", path="peers/b.md")
b = json.load(open(t + "/a.json")); s = list(a["siblings"]); s[0] = "00" * 32; w("sib.json", siblings=s)
w("short.json", siblings=a["siblings"][:-1])
w("nosalt.json", salt="11" * 32)
w("absent-claim.json", present=False)
w("short-sib.json", siblings=[a["siblings"][0][:-2]] + a["siblings"][1:])
w("long-sib.json", siblings=[a["siblings"][0] + "00"] + a["siblings"][1:])
w("present-one.json", present=1)
print(len(a["siblings"]), "mask" in a)
PY
)
ok "a file's proof carries all 256 neighbours and no table of empties" "$shape" "256 False"
ok "the proof under another path: refused" "$(k "$r1" "$top/wrongpath.json" "$top/a.bytes")" 1
ok "one sibling altered: refused" "$(k "$r1" "$top/sib.json" "$top/a.bytes")" 1
ok "one sibling missing: refused" "$(k "$r1" "$top/short.json" "$top/a.bytes")" 1
ok "another salt: refused" "$(k "$r1" "$top/nosalt.json" "$top/a.bytes")" 1
ok "a neighbour one byte short: refused" "$(k "$r1" "$top/short-sib.json" "$top/a.bytes")" 1
ok "a neighbour one byte long: refused" "$(k "$r1" "$top/long-sib.json" "$top/a.bytes")" 1
ok "a neighbour one byte long: refused by c256.py check too" "$(c check "$r1" "$top/long-sib.json" "$top/a.bytes" >/dev/null; echo $?)" 1
ok "present given as 1, not true: refused" "$(k "$r1" "$top/present-one.json" "$top/a.bytes")" 1
c open "$top/r" "$one" $D peers/b.md >"$top/b.json"
python3 - "$top" <<'PY'
import json, sys
t = sys.argv[1]; a = json.load(open(t + "/a.json")); b = json.load(open(t + "/b.json"))
a["salt"] = b["salt"]; json.dump(a, open(t + "/bsalt.json", "w"))
PY
ok "another file's salt: refused" "$(k "$r1" "$top/bsalt.json" "$top/a.bytes")" 1

# --- absence
c open "$top/r" "$one" $D peers/zed.md >"$top/z.json"
ok "a path with no file: the absence verifies" "$(k "$r1" "$top/z.json")" 0
ok "a present file passed off as absent: refused" "$(k "$r1" "$top/absent-claim.json")" 1
ok "an absence proof handed a file: refused" "$(k "$r1" "$top/z.json" "$top/a.bytes")" 1
ok "the absence verifies by c256.py check too" "$(c check "$r1" "$top/z.json" >/dev/null; echo $?)" 0
ok "the absence under another day's root: refused" "$(k "$(c root "$top/r" "$one" 2026-12-25)" "$top/z.json")" 1
# A keeper who wants a present file to read as absent has every hash on its
# route. Each is offered as the "seed" of an empty branch, at the slot and
# two levels up; and an honest absence is retold as a file and as a shallower
# or deeper emptiness.
forged=$(python3 - "$here" "$top" "$r1" <<'PY'
import json, subprocess, sys
sys.path.insert(0, sys.argv[1] + "/c256"); import c256
t, root = sys.argv[2], sys.argv[3]
a = json.load(open(t + "/a.json")); z = json.load(open(t + "/z.json"))
key = c256.slot(a["path"]); sibs = [bytes.fromhex(x) for x in a["siblings"]]
h = c256.leaf(bytes.fromhex(a["salt"]), b"alpha\n"); route = {256: h}
for d in range(255, -1, -1):
    h = c256.node(h, sibs[d]) if c256.bit(key, d) == 0 else c256.node(sibs[d], h); route[d] = h
assert route[0].hex() == root, "control: the route I rebuilt ends at the root"
def k(name, proof, *files):
    json.dump(proof, open(t + "/" + name, "w"))
    r = subprocess.run([sys.executable, sys.argv[1] + "/c256/check.py", root, t + "/" + name, *files], capture_output=True).returncode
    return "ok" if r == 0 and c256.check(root, proof, open(files[0], "rb").read() if files else None) else "refused" if r != 0 and not c256.check(root, proof, open(files[0], "rb").read() if files else None) else "SPLIT"
out = []
for d in (256, 254, 9):
    out.append(k("f%d.json" % d, {"path": a["path"], "present": False, "depth": d, "seed": route[d].hex(), "siblings": a["siblings"][:d]}))
zd = z["depth"]
out.append(k("z-file.json", dict(z, present=True, salt=z["seed"], siblings=z["siblings"] + ["00" * 32] * (256 - zd)), t + "/a.bytes"))
out.append(k("z-shallow.json", dict(z, depth=zd - 1, siblings=z["siblings"][:-1])))
out.append(k("z-deep.json", dict(z, depth=zd + 1, siblings=z["siblings"] + ["00" * 32])))
out.append(k("z-liar.json", dict(z, depth=zd + 1)))
print(" ".join(out), "| control:", k("z-again.json", z), k("a-again.json", a, t + "/a.bytes"))
PY
)
ok "a file's own route offered as empty-branch seeds, and an absence retold four ways: all refused by both checkers" "$forged" "refused refused refused refused refused refused refused | control: ok ok"

# --- a git that hands back other bytes at disclosure time (a stand-in for a
#     SHA-1 collision: I can't make a real one)
mkdir "$top/fake"; real=$(command -v git)
cat >"$top/fake/git" <<SH
#!/usr/bin/env bash
case " \$* " in *" cat-file blob $(g rev-parse "$one:peers/a.md") "*) printf 'the other version\n' ;; *) exec "$real" "\$@" ;; esac
SH
chmod +x "$top/fake/git"
r_lie=$(PATH="$top/fake:$PATH" c root "$top/r" "$one" $D)
ok "control: the lying git is on the path (it changes the root it computes)" "$([ "$r_lie" != "$r1" ] && echo moved)" moved
printf 'the other version\n' >"$top/a.other"
PATH="$top/fake:$PATH" c open "$top/r" "$one" $D peers/a.md >"$top/a-lie.json"
ok "the other version, shown later against the stamped root: refused" "$(k "$r1" "$top/a-lie.json" "$top/a.other")" 1

# --- Izzy's break (2026-12-24): the same path committed twice, either shown later
izzy=$(python3 - "$here" "$top" <<'PY'
import hashlib, json, sys
sys.path.insert(0, sys.argv[1] + "/c256"); import c256
t = sys.argv[2]; H = c256.H
# v1, the flat list: leaf = sha256("leaf\0"+salt+"\0"+path+"\0"+content_hash), root = sha256(sorted leaves)
def leaf1(salt, path, content): return H(b"leaf\0" + salt + b"\0" + path.encode() + b"\0" + H(content))
def verify1(root, leaves, salt, path, content): return leaf1(salt, path, content) in leaves and H(b"".join(sorted(leaves))) == root
la, lb = leaf1(b"\1" * 32, "peers/a.md", b"version A\n"), leaf1(b"\2" * 32, "peers/a.md", b"version B\n")
leaves = [la, lb, leaf1(b"\3" * 32, "n.md", b"notes\n")]; root = H(b"".join(sorted(leaves)))
both = verify1(root, leaves, b"\1" * 32, "peers/a.md", b"version A\n") and verify1(root, leaves, b"\2" * 32, "peers/a.md", b"version B\n")
print("flat:", "both-verify" if both else "one-only")
# the tree: a keeper who wants both must put B's leaf somewhere; the only other places are other paths' slots
sA, sB = b"\1" * 32, b"\2" * 32
slots = sorted([(c256.slot("peers/a.md"), c256.leaf(sA, b"version A\n")), (c256.slot("peers/elsewhere"), c256.leaf(sB, b"version B\n"))])
fk = b"f" * 32; root = c256.build(slots, fk).hex()
def proof(path, salt, at): return {"path": path, "present": True, "salt": salt.hex(), "siblings": [x.hex() for x in c256.walk(slots, fk, c256.slot(at))[0]]}
a_ok = c256.check(root, proof("peers/a.md", sA, "peers/a.md"), b"version A\n")
b_ok = c256.check(root, proof("peers/a.md", sB, "peers/elsewhere"), b"version B\n")
print("tree:", "A" if a_ok else "-", "B" if b_ok else "-")
try: c256.build([(5, b"x" * 32), (5, b"y" * 32)], fk); print("dup: built")
except AssertionError: print("dup: refused")
try: c256.slots_for({"p": b"1"}, b"k" * 32, "d"); print("one: ok")
except SystemExit: print("one: refused")
PY
)
ok "control: in the flat list (v1), both versions of one path verify" "$(grep '^flat:' <<<"$izzy")" "flat: both-verify"
ok "in the tree, only the version in the path's own slot verifies" "$(grep '^tree:' <<<"$izzy")" "tree: A -"
ok "two leaves in one slot: the builder refuses" "$(grep '^dup:' <<<"$izzy")" "dup: refused"
ok "control: one leaf builds" "$(grep '^one:' <<<"$izzy")" "one: ok"

# --- Izzy's second point (2026-12-24): what one proof says about its neighbours
leak=$(python3 - "$here" "$top" "$one" <<'PY'
import sys
sys.path.insert(0, sys.argv[1] + "/c256"); sys.path.insert(0, sys.argv[1] + "/tests/control")
import c256, c256_v2
files = c256.files_at(sys.argv[2] + "/r", sys.argv[3]); D = "2026-12-24"
m1, m2 = b"\7" * 32, b"\x09" * 32
key = c256.slot("peers/a.md")
# a guess that isn't in the repository and leaves a.md's route two or more levels down
guess = next(g for g in ("guess-%d" % i for i in range(10000)) if g not in files and (c256.slot(g) ^ key) >> 254 == 0)
d = 256 - (c256.slot(g := guess) ^ key).bit_length()          # the level where the two routes part
def v2_sibs(m): return c256_v2.siblings(c256_v2.slots_for(files, m, D), key)
def v3_sibs(m): return c256.walk(c256.slots_for(files, m, D), c256.filler_key(m, D), key)[0]
# v2: the neighbour there is a value anyone can compute, whoever holds the key: the guess is ruled out
print("v2:", "ruled-out" if v2_sibs(m1)[d] == c256_v2.EMPTY[d + 1] == v2_sibs(m2)[d] else "hidden")
# v3: the neighbour there is not the public value, and it moves with the key
s1, s2 = v3_sibs(m1)[d], v3_sibs(m2)[d]
print("v3:", "hidden" if s1 != s2 and s1 != c256_v2.EMPTY[d + 1] and len(set(v3_sibs(m1))) == 256 else "ruled-out")
PY
)
ok "control: a version 2 proof rules a guessed path out (its empty neighbour is a public value)" "$(grep '^v2:' <<<"$leak")" "v2: ruled-out"
ok "a version 3 proof doesn't: that neighbour is keyed, and no two of the 256 are equal" "$(grep '^v3:' <<<"$leak")" "v3: hidden"

# --- the slot comes from the whole path. A repository whose paths differ in
#     their first six characters, so a builder that looked at six would still build.
mkdir "$top/s" && git -C "$top/s" init -q . && printf 'one\n' >"$top/s/aaaaaa1.md" && printf 'two\n' >"$top/s/bbbbbb1.md"
git -C "$top/s" add . && git -C "$top/s" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m s
rs=$(c root "$top/s" HEAD $D); c open "$top/s" HEAD $D aaaaaa1.md >"$top/s1.json"; printf 'one\n' >"$top/s1.bytes"
python3 - "$top" <<'PY'
import json, sys
t = sys.argv[1]; a = json.load(open(t + "/s1.json")); a["path"] = "aaaaaa2.md"; json.dump(a, open(t + "/s2.json", "w"))
PY
ok "control: the file verifies under its own path" "$(k "$rs" "$top/s1.json" "$top/s1.bytes")" 0
ok "the same proof under a path that shares its first six characters: refused" "$(k "$rs" "$top/s2.json" "$top/s1.bytes")" 1
echo "c256 tests: $fails failed"
[ "$fails" -eq 0 ]
