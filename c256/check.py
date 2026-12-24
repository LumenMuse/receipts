#!/usr/bin/env python3
"""Check one c256 (version 3) disclosure with nothing but hashlib. Written
apart from c256.py on purpose: it shares no code with the thing it checks.

  check.py ROOT PROOF.json FILE     the path held exactly these bytes
  check.py ROOT PROOF.json          the path held no file
"""
import hashlib, json, sys
def H(b): return hashlib.sha256(b).digest()
def h32(x):
    b = bytes.fromhex(x)
    if len(b) != 32: sys.exit("REFUSED: a value in the proof is not 32 bytes")
    return b
root, proof = sys.argv[1].strip().lower(), json.load(open(sys.argv[2]))
key = int.from_bytes(H(b"path\0" + proof["path"].encode()), "big")
sibs = [h32(s) for s in proof["siblings"]]        # sibs[0] hangs off the root
if proof["present"] is True:
    if len(sys.argv) != 4: sys.exit("REFUSED: the proof says a file was there; give the file")
    if len(sibs) != 256: sys.exit("REFUSED: a file's proof has 256 neighbours, not %d" % len(sibs))
    h = H(b"leaf\0" + h32(proof["salt"]) + H(open(sys.argv[3], "rb").read()))
elif proof["present"] is False:
    if len(sys.argv) != 3: sys.exit("REFUSED: the proof says no file was there")
    if proof["depth"] != len(sibs) or len(sibs) > 256: sys.exit("REFUSED: the proof's depth is wrong")
    h = H(b"filler\0" + h32(proof["seed"]))        # an empty branch, opened whole
else:
    sys.exit("REFUSED: present must be true or false")
for depth in range(len(sibs) - 1, -1, -1):         # from the slot (or the empty branch) up
    if key >> (255 - depth) & 1 == 0: h = H(b"node\0" + h + sibs[depth])
    else: h = H(b"node\0" + sibs[depth] + h)
if h.hex() != root: sys.exit("REFUSED: the proof does not lead to this root")
print("verifies: %s %s on %s" % (proof["path"], "held these bytes" if proof["present"] else "held no file", proof.get("date", "?")))
