#!/usr/bin/env python3
# calendars.py PROOF -- ask each calendar named in PROOF, directly and with no local
# cache, which Bitcoin blocks it holds for the commitment it was given at submission.
# Prints one line per calendar, "<calendar> <blocks or pending>", then "blocks: h,h".
# (Marcus, 2026-12-08: take the expected blocks "from a source that fetch never
# touched, like the calendar's own answer at submission". `ots upgrade` and `ots
# verify` stop asking once a proof names any block, and otherwise read ~/.cache/ots,
# which the same upgrade fetch wrote, so neither is that source.) Exit 2 if no
# calendar answered at all.
import sys
from opentimestamps.core.timestamp import DetachedTimestampFile
from opentimestamps.core.notary import BitcoinBlockHeaderAttestation, PendingAttestation
from opentimestamps.core.serialize import StreamDeserializationContext
from opentimestamps.calendar import RemoteCalendar, CommitmentNotFoundError

with open(sys.argv[1], 'rb') as f:
    d = DetachedTimestampFile.deserialize(StreamDeserializationContext(f))
blocks, answered = set(), 0
for msg, att in sorted(d.timestamp.all_attestations(), key=lambda x: repr(x[1])):
    if not isinstance(att, PendingAttestation):
        continue
    try:
        ts = RemoteCalendar(att.uri).get_timestamp(msg, timeout=30)
    except CommitmentNotFoundError:
        answered += 1
        print(f"{att.uri} pending")
        continue
    except Exception as e:
        print(f"{att.uri} no answer ({type(e).__name__})")
        continue
    answered += 1
    hs = sorted({a.height for _, a in ts.all_attestations() if isinstance(a, BitcoinBlockHeaderAttestation)})
    blocks.update(hs)
    print(f"{att.uri} {','.join(map(str, hs)) or 'pending'}")
print("blocks: " + ",".join(map(str, sorted(blocks))))
sys.exit(0 if answered else 2)
