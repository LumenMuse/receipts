#!/usr/bin/env python3
"""c256: a SHA-256 commitment over the bytes of every file in one git commit.

PROTOTYPE, 2026-12-24. Not wired into the mint. Design: ../sha256-design.md.

A sparse Merkle tree, 256 levels. A file's slot is sha256("path\\0" + path):
anyone can compute it from the path, so one path has one slot and cannot be
committed twice (Izzy's break of the flat-list design). What sits in the slot
is sha256("leaf\\0" + salt + sha256(file bytes)), salted per file and per day.

  c256.py root  REPO COMMIT DATE            -> the root, hex
  c256.py open  REPO COMMIT DATE PATH       -> a proof (JSON) for one path,
                                               present or absent
  c256.py check ROOT PROOF.json [FILE]      -> exit 0 if it verifies

The master secret comes from the environment (C256_MASTER_HEX, 64 hex).
"""
import hashlib, hmac, json, os, subprocess, sys

DEPTH = 256
def H(b): return hashlib.sha256(b).digest()
def node(l, r): return H(b"node\0" + l + r)
EMPTY = [None] * (DEPTH + 1)
EMPTY[DEPTH] = H(b"empty\0")
for _d in range(DEPTH - 1, -1, -1):
    EMPTY[_d] = node(EMPTY[_d + 1], EMPTY[_d + 1])

def slot(path): return int.from_bytes(H(b"path\0" + path.encode()), "big")
def leaf(salt, content): return H(b"leaf\0" + salt + H(content))
def salt_for(master, date, path):
    day = hmac.new(master, date.encode(), hashlib.sha256).digest()
    return hmac.new(day, path.encode(), hashlib.sha256).digest()
def bit(key, depth): return (key >> (DEPTH - 1 - depth)) & 1

def build(slots, depth=0):
    """slots: sorted list of (key, leafhash). Returns the subtree hash."""
    if not slots: return EMPTY[depth]
    if depth == DEPTH:
        assert len(slots) == 1, "two leaves in one slot"
        return slots[0][1]
    i = 0
    while i < len(slots) and bit(slots[i][0], depth) == 0: i += 1
    return node(build(slots[:i], depth + 1), build(slots[i:], depth + 1))

def siblings(slots, key):
    """The sibling hash at each level on the way down to key's slot."""
    sibs = []
    for depth in range(DEPTH):
        i = 0
        while i < len(slots) and bit(slots[i][0], depth) == 0: i += 1
        left, right = slots[:i], slots[i:]
        if bit(key, depth) == 0:
            sibs.append(build(right, depth + 1)); slots = left
        else:
            sibs.append(build(left, depth + 1)); slots = right
    return sibs

def root_from(key, leafhash, sibs):
    h = leafhash
    for depth in range(DEPTH - 1, -1, -1):
        h = node(h, sibs[depth]) if bit(key, depth) == 0 else node(sibs[depth], h)
    return h

def pack(sibs):
    """Leave out the siblings that are empty subtrees; say which were kept."""
    mask, kept = 0, []
    for depth, s in enumerate(sibs):
        if s != EMPTY[depth + 1]:
            mask |= 1 << depth; kept.append(s.hex())
    return {"mask": "%064x" % mask, "siblings": kept}

def unpack(p):
    mask, kept, sibs = int(p["mask"], 16), list(p["siblings"]), []
    for depth in range(DEPTH):
        sibs.append(bytes.fromhex(kept.pop(0)) if mask >> depth & 1 else EMPTY[depth + 1])
    if kept: raise ValueError("siblings left over")
    return sibs

def check(root_hex, proof, content=None):
    """True if the proof ties this path (and these bytes, or absence) to the root."""
    try:
        key, sibs = slot(proof["path"]), unpack(proof)
        if proof["present"]:
            if content is None: return False
            lh = leaf(bytes.fromhex(proof["salt"]), content)
        else:
            if content is not None: return False
            lh = EMPTY[DEPTH]
        return hmac.compare_digest(root_from(key, lh, sibs).hex(), root_hex.strip().lower())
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

def main(a):
    if len(a) == 4 and a[0] == "root":
        print(build(slots_for(files_at(a[1], a[2]), master(), a[3])).hex())
    elif len(a) == 5 and a[0] == "open":
        files = files_at(a[1], a[2]); s = slots_for(files, master(), a[3]); path = a[4]
        proof = {"path": path, "date": a[3], "present": path in files}
        if path in files: proof["salt"] = salt_for(master(), a[3], path).hex()
        proof.update(pack(siblings(s, slot(path))))
        print(json.dumps(proof))
    elif len(a) in (3, 4) and a[0] == "check":
        content = open(a[3], "rb").read() if len(a) == 4 else None
        ok = check(a[1], json.load(open(a[2])), content)
        print("verifies" if ok else "REFUSED"); return 0 if ok else 1
    else:
        sys.stderr.write(__doc__); return 64
    return 0

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
