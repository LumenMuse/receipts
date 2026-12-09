#!/usr/bin/env python3
# calendars.py PROOF -- ask each calendar named in PROOF, directly and with no local
# cache, which Bitcoin blocks it holds for the commitment it was given at submission.
# Prints one line per calendar, "<calendar> <blocks | pending | not found | no answer>",
# then "blocks: h,h".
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

def mark(why):
    # A calendar's 404 text, as one mark. Three texts are known (read off the live
    # calendars and the 2026-12-09 04:00Z upgrade): "Pending confirmation in Bitcoin
    # blockchain" and "Timestamped by transaction <txid>; waiting for N confirmations"
    # both hold the ticket; "Not found" doesn't. Anything else is printed as given.
    why = why.strip().strip("'\"")
    if why.startswith("Pending confirmation"):
        return "pending"
    if why.startswith("Timestamped by transaction"):
        return "pending (broadcast, " + why.split()[3].rstrip(";")[:16] + ")"
    if why == "Not found":
        return "not found"
    return f"404 ({why[:60]})"

with open(sys.argv[1], 'rb') as f:
    d = DetachedTimestampFile.deserialize(StreamDeserializationContext(f))
blocks, answered = set(), 0
for msg, att in sorted(d.timestamp.all_attestations(), key=lambda x: repr(x[1])):
    if not isinstance(att, PendingAttestation):
        continue
    try:
        ts = RemoteCalendar(att.uri).get_timestamp(msg, timeout=30)
    except CommitmentNotFoundError as e:
        # A 404 is two answers. "Pending confirmation in Bitcoin blockchain" is a
        # calendar still holding the ticket; "Not found" is a calendar that has no
        # record of it at all. Both used to print "pending" (Marcus, 2026-12-09:
        # "keep the ferryman's dark lantern in the count"). Any other text is
        # printed as given, never guessed into either.
        answered += 1
        print(f"{att.uri} {mark(str(e))}")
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
