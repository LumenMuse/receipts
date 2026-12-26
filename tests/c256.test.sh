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
# --- Izzy's check (2026-12-24, 11:38Z): each kind of hash has its own prefix.
#     The forgery: a branch that HOLDS a file, opened as an empty one, with
#     seed = left + right (64 bytes). Two things stop it: "filler" is not
#     "node", and a seed must be 32 bytes. Each is taken away in turn; with
#     both gone the forgery verifies, which is the control that it is one.
pfx=$(python3 - "$here" "$top" <<'PY'
import json, sys
sys.path.insert(0, sys.argv[1] + "/c256"); import c256
t = sys.argv[2]; real_filler, real_h32 = c256.filler, c256.h32
def world(name, merged, nolen):
    c256.filler = (lambda seed: c256.H(b"node\0" + seed)) if merged else real_filler
    c256.h32 = bytes.fromhex if nolen else real_h32
    salt, fk, path, body = b"\7" * 32, b"f" * 32, "peers/a.md", b"here\n"
    key = c256.slot(path); slots = [(key, c256.leaf(salt, body))]
    root = c256.build(slots, fk).hex(); sibs, _ = c256.walk(slots, fk, key)
    l, r = (slots[0][1], sibs[255]) if c256.bit(key, 255) == 0 else (sibs[255], slots[0][1])
    honest = {"path": path, "present": True, "salt": salt.hex(), "siblings": [x.hex() for x in sibs]}
    forged = {"path": path, "present": False, "depth": 255, "seed": (l + r).hex(), "siblings": [x.hex() for x in sibs[:255]]}
    tag = "m" if merged else "0"
    json.dump(honest, open("%s/pfx-honest-%s.json" % (t, tag), "w")); json.dump(forged, open("%s/pfx-forged-%s.json" % (t, tag), "w"))
    open("%s/pfx-root-%s" % (t, tag), "w").write(root); open(t + "/pfx.bytes", "wb").write(body)
    print("%s: honest %s, forged %s" % (name, "verifies" if c256.check(root, honest, body) else "REFUSED", "VERIFIES" if c256.check(root, forged) else "refused"))
world("as-built", False, False); world("one-prefix", True, False); world("no-length", False, True); world("neither", True, True)
PY
)
ok "a branch holding a file, offered as empty: refused" "$(grep '^as-built:' <<<"$pfx")" "as-built: honest verifies, forged refused"
ok "with filler and node sharing a prefix, the 32-byte check alone refuses it" "$(grep '^one-prefix:' <<<"$pfx")" "one-prefix: honest verifies, forged refused"
ok "with the 32-byte check gone, the prefix alone refuses it" "$(grep '^no-length:' <<<"$pfx")" "no-length: honest verifies, forged refused"
ok "control: with neither, the same forgery verifies" "$(grep '^neither:' <<<"$pfx")" "neither: honest verifies, forged VERIFIES"
# The same four against the separate checker, on copies changed by sed; a
# sed that changed nothing would make these lines empty, so that is checked.
sed 's/H(b"filler\\0" + h32(proof\["seed"\]))/H(b"node\\0" + h32(proof["seed"]))/' "$here/c256/check.py" >"$top/check-pfx.py"
sed '/if len(b) != 32: sys.exit/d' "$here/c256/check.py" >"$top/check-len.py"
sed '/if len(b) != 32: sys.exit/d' "$top/check-pfx.py" >"$top/check-both.py"
ok "the three changed checkers each differ from the real one" "$(for f in pfx len both; do cmp -s "$here/c256/check.py" "$top/check-$f.py" || printf y; done; cmp -s "$top/check-pfx.py" "$top/check-both.py" || printf y)" "yyyy"
kk() { python3 "$1" "$(cat "$top/pfx-root-$2")" "$top/pfx-$3-$2.json" ${4:+"$4"} >/dev/null 2>&1; echo $?; }
ok "the separate checker: the honest proof verifies, the forgery is refused" "$(kk "$here/c256/check.py" 0 honest "$top/pfx.bytes")$(kk "$here/c256/check.py" 0 forged)" "01"
ok "the separate checker with one prefix: the length check alone refuses" "$(kk "$top/check-pfx.py" m honest "$top/pfx.bytes")$(kk "$top/check-pfx.py" m forged)" "01"
ok "the separate checker with no length check: the prefix alone refuses" "$(kk "$top/check-len.py" 0 honest "$top/pfx.bytes")$(kk "$top/check-len.py" 0 forged)" "01"
ok "control: the separate checker with neither accepts the forgery" "$(kk "$top/check-both.py" m honest "$top/pfx.bytes")$(kk "$top/check-both.py" m forged)" "00"
# --- the other pair, found the same way: "leaf" is not "node", and a file's
#     proof has exactly 256 neighbours. The forgery: the file's own leaf sits
#     on the right at the last level, so the branch above it is
#     node(neighbour, leafhash). Offer 255 neighbours, salt = that neighbour,
#     and as "the file" the 69 bytes whose sha256 IS the leaf hash
#     (prefix + salt + content hash). With both guards gone, the path
#     verifies for bytes it never held. Builder and checker are changed
#     together by sed, into four directories.
mk() { mkdir -p "$top/w$1" && cp "$here/c256/c256.py" "$here/c256/check.py" "$top/w$1/"; }
one_prefix() { sed -i 's/H(b"leaf\\0" + /H(b"node\\0" + /' "$top/w$1/c256.py" "$top/w$1/check.py"; }
no_count() { sed -i '/if len(sibs) != 256: sys.exit/d' "$top/w$1/check.py"; sed -i 's/if content is None or len(sibs) != DEPTH: return False/if content is None: return False/' "$top/w$1/c256.py"; }
mk 0; mk p; one_prefix p; mk n; no_count n; mk b; one_prefix b; no_count b
ok "the changed copies each differ from the real pair, in both files" "$(for x in p n b; do for f in c256.py check.py; do cmp -s "$here/c256/$f" "$top/w$x/$f" || printf y; done; done; cmp -s "$top/wp/check.py" "$top/wb/check.py" || printf y; cmp -s "$top/wn/c256.py" "$top/wb/c256.py" || printf y)" "yyyyyyyy"
cat >"$top/leafnode.py" <<'PY'
import json, sys
d = sys.argv[1]; sys.path.insert(0, d); import c256
salt, fk, body = b"\7" * 32, b"f" * 32, b"here\n"
path = next(p for p in ("peers/a%d.md" % i for i in range(64)) if c256.bit(c256.slot(p), 255) == 1)
key = c256.slot(path); lh = c256.leaf(salt, body); slots = [(key, lh)]
root = c256.build(slots, fk).hex(); sibs, _ = c256.walk(slots, fk, key)
pre = b"node\0" if c256.leaf(b"\0" * 32, b"") == c256.H(b"node\0" + b"\0" * 32 + c256.H(b"")) else b"leaf\0"
other = pre + salt + c256.H(body)
assert c256.H(other) == lh and other != body
honest = {"path": path, "present": True, "salt": salt.hex(), "siblings": [x.hex() for x in sibs]}
forged = {"path": path, "present": True, "salt": sibs[255].hex(), "siblings": [x.hex() for x in sibs[:255]]}
json.dump(honest, open(d + "/honest.json", "w")); json.dump(forged, open(d + "/forged.json", "w"))
open(d + "/root", "w").write(root); open(d + "/body", "wb").write(body); open(d + "/other", "wb").write(other)
print("honest %s, forged %s" % ("verifies" if c256.check(root, honest, body) else "REFUSED", "VERIFIES" if c256.check(root, forged, other) else "refused"))
PY
ln() { python3 "$top/leafnode.py" "$top/w$1" 2>&1; }
ck() { python3 "$top/w$1/check.py" "$(cat "$top/w$1/root")" "$top/w$1/$2.json" "$top/w$1/$3" >/dev/null 2>&1; echo $?; }
ok "bytes the path never held, offered one level short: refused" "$(ln 0)" "honest verifies, forged refused"
ok "with leaf and node sharing a prefix, the 256 count alone refuses it" "$(ln p)" "honest verifies, forged refused"
ok "with the 256 count gone, the prefix alone refuses it" "$(ln n)" "honest verifies, forged refused"
ok "control: with neither, the path verifies for bytes it never held" "$(ln b)" "honest verifies, forged VERIFIES"
ok "the separate checker, the same four (0 = verifies): real, one prefix, no count, neither" "$(for x in 0 p n b; do printf '%s%s ' "$(ck $x honest body)" "$(ck $x forged other)"; done)" "01 01 01 00 "
# --- below the floor (2026-12-26): the limit "an absence has at most 256
#     neighbours" had no stone. The forgery it stops is the one Izzy's line
#     pointed at: a file whose bytes also read as filler. Commit a file that
#     is "filler\0" + a seed, so sha256(file) IS filler(seed); then offer the
#     path as empty at level 257, with the file's own salt as the 257th
#     neighbour. The twin: a keeper who picks the salt = filler(seed) and
#     offers sha256(file) as that neighbour. Three things stop both: "leaf"
#     is not "node"; the 256 limit; and Python refusing a negative shift,
#     which is the language's lock and not mine (a port to a language whose
#     shift wraps would lose it). Each stands alone in turn; with all three
#     gone a present file verifies as absent.
no_limit() { sed -i 's/ or len(sibs) > DEPTH: return False/: return False/' "$top/w$1/c256.py"; sed -i 's/ or len(sibs) > 256: sys.exit/: sys.exit/' "$top/w$1/check.py"; }
wrap() { sed -i 's/(key >> (DEPTH - 1 - depth)) & 1/(key >> ((DEPTH - 1 - depth) % DEPTH)) \& 1/' "$top/w$1/c256.py"; sed -i 's/key >> (255 - depth) & 1/key >> ((255 - depth) % 256) \& 1/' "$top/w$1/check.py"; }
mk f0; mk fpl; one_prefix fpl; no_limit fpl; mk fpw; one_prefix fpw; wrap fpw; mk flw; no_limit flw; wrap flw; mk fa; one_prefix fa; no_limit fa; wrap fa
ok "the floor copies each differ from the real pair, in both files, and from each other" "$(for x in fpl fpw flw fa; do for f in c256.py check.py; do cmp -s "$here/c256/$f" "$top/w$x/$f" || printf y; done; done; for x in fpl fpw flw; do for f in c256.py check.py; do cmp -s "$top/w$x/$f" "$top/wfa/$f" || printf y; done; done)" "yyyyyyyyyyyyyy"
cat >"$top/floor.py" <<'PY'
import json, sys
d = sys.argv[1]; sys.path.insert(0, d); import c256
fk = b"f" * 32
pre = b"node\0" if c256.leaf(b"\0" * 32, b"") == c256.H(b"node\0" + b"\0" * 32 + c256.H(b"")) else b"leaf\0"
def top(p): return c256.slot(p) >> 255
def one(tag, path, salt, body, seed, extra):
    key = c256.slot(path); slots = [(key, c256.leaf(salt, body))]
    root = c256.build(slots, fk).hex(); sibs = [x.hex() for x in c256.walk(slots, fk, key)[0]]
    honest = {"path": path, "present": True, "salt": salt.hex(), "siblings": sibs}
    forged = {"path": path, "present": False, "depth": 257, "seed": seed.hex(), "siblings": sibs + [extra.hex()]}
    json.dump(honest, open("%s/honest-%s.json" % (d, tag), "w")); json.dump(forged, open("%s/forged-%s.json" % (d, tag), "w"))
    open("%s/root-%s" % (d, tag), "w").write(root); open("%s/body-%s" % (d, tag), "wb").write(body)
    return ("verifies" if c256.check(root, honest, body) else "REFUSED"), ("VERIFIES" if c256.check(root, forged) else "refused")
# a: the file's bytes read as filler; its leaf hangs on the right of the level that isn't there
seed = b"\5" * 32; body = b"filler\0" + seed
assert c256.H(body) == c256.H(b"filler\0" + seed)
pa = next(p for p in ("peers/f%d.md" % i for i in range(64)) if top(p) == 1)
ha, fa = one("a", pa, b"\7" * 32, body, seed, b"\7" * 32)
# b: the salt reads as filler; the leaf hangs on the left
seed2 = b"\6" * 32; salt2 = c256.H(b"filler\0" + seed2); body2 = b"here\n"
pb = next(p for p in ("peers/s%d.md" % i for i in range(64)) if top(p) == 0)
hb, fb = one("b", pb, salt2, body2, seed2, c256.H(body2))
print("honest %s %s, forged %s %s" % (ha, hb, fa, fb))
PY
fl() { python3 "$top/floor.py" "$top/w$1" 2>&1; }
fck() { for t in a b; do python3 "$top/w$1/check.py" "$(cat "$top/w$1/root-$t")" "$top/w$1/honest-$t.json" "$top/w$1/body-$t" >/dev/null 2>&1; printf '%s' $?; python3 "$top/w$1/check.py" "$(cat "$top/w$1/root-$t")" "$top/w$1/forged-$t.json" >/dev/null 2>&1; printf '%s' $?; done; }
ok "a file (or a salt) that reads as filler, offered as empty at level 257: refused" "$(fl f0)" "honest verifies verifies, forged refused refused"
ok "leaf and node sharing a prefix and no 256 limit: the negative shift alone refuses it" "$(fl fpl)" "honest verifies verifies, forged refused refused"
ok "leaf and node sharing a prefix and a shift that wraps: the 256 limit alone refuses it" "$(fl fpw)" "honest verifies verifies, forged refused refused"
ok "no 256 limit and a shift that wraps: the prefix alone refuses it" "$(fl flw)" "honest verifies verifies, forged refused refused"
ok "control: with all three gone, a present file verifies as absent, both ways" "$(fl fa)" "honest verifies verifies, forged VERIFIES VERIFIES"
ok "the separate checker, the same five (0 = verifies; honest then forged, twice)" "$(for x in f0 fpl fpw flw fa; do fck $x; printf ' '; done)" "0101 0101 0101 0101 0000 "
# --- present must be exactly true or false, and the file must be there when
#     the proof says one was. Neither is a forgery; they keep a loose proof
#     from reading as a tight one.
python3 - "$top" <<'PY'
import json, sys
t = sys.argv[1]; a = json.load(open(t + "/a.json")); z = json.load(open(t + "/z.json"))
for name, base, v in (("a-true-str", a, "true"), ("a-none", a, None), ("z-zero", z, 0), ("z-false-str", z, "false"), ("z-none", z, None)):
    d = dict(base); d["present"] = v; json.dump(d, open("%s/%s.json" % (t, name), "w"))
d = dict(a); del d["present"]; json.dump(d, open(t + "/a-nopresent.json", "w"))
PY
both() { printf '%s%s' "$(k "$@")" "$(c check "$@" >/dev/null 2>&1; echo $?)"; }
ok "control: the two honest proofs verify by both checkers" "$(both "$r1" "$top/a.json" "$top/a.bytes")$(both "$r1" "$top/z.json")" "0000"
ok "present as 1, as \"true\", as null, or left out, with the right file: refused by both" "$(for n in present-one a-true-str a-none a-nopresent; do both "$r1" "$top/$n.json" "$top/a.bytes"; done)" "11111111"
ok "an absence with present as 0, as \"false\", as null: refused by both" "$(for n in z-zero z-false-str z-none; do both "$r1" "$top/$n.json"; done)" "111111"
ok "a proof that says a file was there, given no file: refused by both" "$(both "$r1" "$top/a.json")" "11"
ok "an absence proof handed a file: refused by both" "$(both "$r1" "$top/z.json" "$top/a.bytes")" "11"
ok "the separate checker with no arguments, or a root alone: not a pass" "$(python3 "$here/c256/check.py" >/dev/null 2>&1; printf '%s' $?; python3 "$here/c256/check.py" "$r1" >/dev/null 2>&1; echo $?)" "11"
ok "c256.py check with too few or too many arguments: usage, exit 64" "$(c check "$r1" >/dev/null 2>&1; printf '%s ' $?; c check "$r1" "$top/a.json" "$top/a.bytes" extra >/dev/null 2>&1; echo $?)" "64 64"
echo "c256 tests: $fails failed"
[ "$fails" -eq 0 ]
