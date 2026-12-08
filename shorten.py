#!/usr/bin/env python3
# shorten.py IN OUT HEIGHT -- write a copy of an OpenTimestamps proof with the
# Bitcoin attestation for HEIGHT removed and the emptied branch pruned. The result
# is a whole, well-formed, shorter proof: `ots info` parses it. Used only by canary.sh
# (Marcus, 2026-12-08: "parsing proves a proof is well-formed, not whole").
import io, sys
sys.setrecursionlimit(10000)
from opentimestamps.core.timestamp import DetachedTimestampFile
from opentimestamps.core.notary import BitcoinBlockHeaderAttestation
from opentimestamps.core.serialize import StreamDeserializationContext, StreamSerializationContext

src, dst, height = sys.argv[1], sys.argv[2], int(sys.argv[3])
with open(src, 'rb') as f:
    d = DetachedTimestampFile.deserialize(StreamDeserializationContext(f))
dropped = 0
def prune(ts):
    global dropped
    keep = {a for a in ts.attestations
            if not (isinstance(a, BitcoinBlockHeaderAttestation) and a.height == height)}
    dropped += len(ts.attestations) - len(keep)
    ts.attestations = keep
    for op in list(ts.ops.keys()):
        if not prune(ts.ops[op]):
            del ts.ops[op]
    return bool(ts.attestations) or bool(ts.ops)
prune(d.timestamp)
if dropped == 0:
    sys.exit(f"shorten.py: no attestation for block {height} in {src}")
b = io.BytesIO()
d.serialize(StreamSerializationContext(b))
with open(dst, 'wb') as f:
    f.write(b.getvalue())
