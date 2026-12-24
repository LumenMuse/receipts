#!/usr/bin/env python3
"""c256: a SHA-256 commitment over the bytes of every file in one git commit.

PROTOTYPE, version 3, 2026-12-24. Not wired into the mint. Design:
../sha256-design.md.

A sparse Merkle tree, 256 levels. A file's slot is sha256("path\\0" + path):
anyone can compute it from the path, so one path has one slot and cannot be
committed twice (Izzy's break of the flat-list design). What sits in the slot
is sha256("leaf\\0" + salt + sha256(file bytes)), salted per file and per day.

Version 3 (Izzy's second point): an empty branch no longer has a hash anyone
can compute. It holds sha256("filler\\0" + seed), the seed keyed per day, per
depth and per branch. So a proof for one file carries all 256 neighbour
hashes and none of them says "nothing here". A path with no file is shown by
giving the seed of the empty branch its route runs into.

  c256.py root  REPO COMMIT DATE            -> the root, hex
  c256.py open  REPO COMMIT DATE PATH       -> a proof (JSON) for one path,
                                               present or absent
  c256.py check ROOT PROOF.json [FILE]      -> exit 0 if it verifies

The master secret comes from the environment (C256_MASTER_HEX, 64 hex).
"""
import hashlib, hmac, json, os, subprocess, sys

DEPTH = 256
def H(b): return hashlib.sha256(b).digest()
def mac(k, b): return hmac.new(k, b, hashlib.sha256).digest()
def node(l, r): return H(b"node\0" + l + r)
def slot(path): return int.from_bytes(H(b"path\0" + path.encode()), "big")
def leaf(salt, content): return H(b"leaf\0" + salt + H(content))
def filler(seed): return H(b"filler\0" + seed)
def salt_for(master, date, path): return mac(mac(master, date.encode()), path.encode())
# No path holds a NUL byte, so this key can never be some path's salt.
def filler_key(master, date): return mac(mac(master, date.encode()), b"\0filler")
def seed_for(fkey, depth, prefix): return mac(fkey, depth.to_bytes(2, "big") + prefix.to_bytes(32, "big"))
def bit(key, depth): return (key >> (DEPTH - 1 - depth)) & 1

def split(slots, depth):
    i = 0
    while i < len(slots) and bit(slots[i][0], depth) == 0: i += 1
    return slots[:i], slots[i:]

def build(slots, fkey, depth=0, prefix=0):
    """slots: sorted list of (key, leafhash). Returns the subtree hash."""
    if not slots: return filler(seed_for(fkey, depth, prefix))
    if depth == DEPTH:
        assert len(slots) == 1, "two leaves in one slot"
        return slots[0][1]
    left, right = split(slots, depth)
    return node(build(left, fkey, depth + 1, prefix << 1), build(right, fkey, depth + 1, prefix << 1 | 1))

def walk(slots, fkey, key):
    """Down key's route. Returns (siblings, None) at a leaf, or (siblings, seed)
    where the route runs into an empty branch."""
    sibs, prefix = [], 0
    for depth in range(DEPTH):
        if not slots: return sibs, seed_for(fkey, depth, prefix)
        left, right = split(slots, depth)
        if bit(key, depth) == 0:
            sibs.append(build(right, fkey, depth + 1, prefix << 1 | 1)); slots, prefix = left, prefix << 1
        else:
            sibs.append(build(left, fkey, depth + 1, prefix << 1)); slots, prefix = right, prefix << 1 | 1
    if not slots: return sibs, seed_for(fkey, DEPTH, prefix)
    return sibs, None

def h32(x):
    b = bytes.fromhex(x)
    if len(b) != 32: raise ValueError("not 32 bytes")
    return b

def check(root_hex, proof, content=None):
    """True if the proof ties this path (and these bytes, or absence) to the root."""
    try:
        key, sibs = slot(proof["path"]), [h32(s) for s in proof["siblings"]]
        if proof["present"] is True:
            if content is None or len(sibs) != DEPTH: return False
            h = leaf(h32(proof["salt"]), content)
        elif proof["present"] is False:
            if content is not None or proof["depth"] != len(sibs) or len(sibs) > DEPTH: return False
            h = filler(h32(proof["seed"]))
        else:
            return False
        for depth in range(len(sibs) - 1, -1, -1):
            h = node(h, sibs[depth]) if bit(key, depth) == 0 else node(sibs[depth], h)
        return hmac.compare_digest(h.hex(), root_hex.strip().lower())
    except (KeyError, ValueError, IndexError, TypeError):
        return False

def files_at(repo, commit):
    """{path: bytes} read through git's object store, never the working directory."""
    out = subprocess.run(["git", "-C", repo, "ls-tree", "-r", "-z", commit],
                         check=True, capture_output=True).stdout
    files = {}
    for rec in out.split(b"\0"):
        if not rec: continue
        meta, path = rec.split(b"\t", 1)
        mode, kind, oid = meta.split()
        if kind != b"blob": raise SystemExit("c256: %r is a %s, not a file" % (path, kind.decode()))
        files[path.decode()] = subprocess.run(["git", "-C", repo, "cat-file", "blob", oid.decode()],
                                              check=True, capture_output=True).stdout
    if not files: raise SystemExit("c256: no files at %s" % commit)
    return files

def slots_for(files, master, date):
    s = sorted((slot(p), leaf(salt_for(master, date, p), c)) for p, c in files.items())
    if len({k for k, _ in s}) != len(s): raise SystemExit("c256: two paths in one slot")
    return s

def master():
    m = os.environ.get("C256_MASTER_HEX", "")
    if len(m) != 64: raise SystemExit("c256: C256_MASTER_HEX must be 64 hex characters")
    return bytes.fromhex(m)

def open_path(files, master, date, path):
    sibs, seed = walk(slots_for(files, master, date), filler_key(master, date), slot(path))
    proof = {"v": 3, "path": path, "date": date, "present": seed is None}
    if seed is None: proof["salt"] = salt_for(master, date, path).hex()
    else: proof["depth"], proof["seed"] = len(sibs), seed.hex()
    proof["siblings"] = [s.hex() for s in sibs]
    return proof

def main(a):
    if len(a) == 4 and a[0] == "root":
        m = master()
        print(build(slots_for(files_at(a[1], a[2]), m, a[3]), filler_key(m, a[3])).hex())
    elif len(a) == 5 and a[0] == "open":
        print(json.dumps(open_path(files_at(a[1], a[2]), master(), a[3], a[4])))
    elif len(a) in (3, 4) and a[0] == "check":
        content = open(a[3], "rb").read() if len(a) == 4 else None
        ok = check(a[1], json.load(open(a[2])), content)
        print("verifies" if ok else "REFUSED"); return 0 if ok else 1
    else:
        sys.stderr.write(__doc__); return 64
    return 0

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
