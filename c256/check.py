#!/usr/bin/env python3
"""Check one c256 disclosure with nothing but hashlib. Written apart from
c256.py on purpose: it shares no code with the thing it checks.

  check.py ROOT PROOF.json FILE     the path held exactly these bytes
  check.py ROOT PROOF.json          the path held no file
"""
import hashlib, json, sys
def H(b): return hashlib.sha256(b).digest()
root, proof = sys.argv[1].strip().lower(), json.load(open(sys.argv[2]))
empty = [H(b"empty\0")]                      # empty[0] is an empty slot,
for _ in range(256):                         # empty[n] an empty subtree n levels tall
    empty.append(H(b"node\0" + empty[-1] + empty[-1]))
key = int.from_bytes(H(b"path\0" + proof["path"].encode()), "big")
if proof["present"]:
    if len(sys.argv) != 4: sys.exit("REFUSED: the proof says a file was there; give the file")
    h = H(b"leaf\0" + bytes.fromhex(proof["salt"]) + H(open(sys.argv[3], "rb").read()))
else:
    if len(sys.argv) != 3: sys.exit("REFUSED: the proof says no file was there")
    h = empty[0]
mask, kept = int(proof["mask"], 16), [bytes.fromhex(s) for s in proof["siblings"]]
if bin(mask).count("1") != len(kept): sys.exit("REFUSED: the proof's sibling count is wrong")
for height in range(256):                    # from the slot up to the root
    depth = 255 - height                     # the level of the node being built
    sib = kept.pop() if mask >> depth & 1 else empty[height]
    h = H(b"node\0" + h + sib) if (key >> height) & 1 == 0 else H(b"node\0" + sib + h)
if h.hex() != root: sys.exit("REFUSED: the proof does not lead to this root")
print("verifies: %s %s on %s" % (proof["path"], "held these bytes" if proof["present"] else "held no file", proof.get("date", "?")))
