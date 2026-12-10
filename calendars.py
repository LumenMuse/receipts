#!/usr/bin/env python3
# calendars.py PROOF -- ask each calendar named in PROOF, directly and with no local
# cache, which Bitcoin blocks it holds for the commitment it was given at submission.
# Prints one line per calendar, "<calendar> <blocks | pending | not found | no answer>",
# each followed by "  raw <http status> <bytes> b64:<body>", the calendar's reply as it
# came off the wire, then "blocks: h,h". The mark is this script's reading of the raw
# line; the raw line is there so a reader can re-read it without trusting this parse
# (Marcus, 2026-12-10: "store the raw bytes beside the label, or the mark is a paper
# again"). Days before 2026-12-11 have marks only.
# (Marcus, 2026-12-08: take the expected blocks "from a source that fetch never
# touched, like the calendar's own answer at submission". `ots upgrade` and `ots
# verify` stop asking once a proof names any block, and otherwise read ~/.cache/ots,
# which the same upgrade fetch wrote, so neither is that source.) Exit 2 if no
# calendar answered at all.
import sys, base64, binascii, urllib.request, urllib.error
from urllib.parse import urljoin
from opentimestamps.core.timestamp import DetachedTimestampFile, Timestamp
from opentimestamps.core.notary import BitcoinBlockHeaderAttestation, PendingAttestation
from opentimestamps.core.serialize import StreamDeserializationContext, BytesDeserializationContext

def fetch(uri, msg):
    # The same request RemoteCalendar.get_timestamp makes (opentimestamps 0.4.5), but
    # the body is kept: (http status, raw bytes). Raises only when nothing came back.
    req = urllib.request.Request(
        urljoin(uri, 'timestamp/' + binascii.hexlify(msg).decode('utf8')),
        headers={"Accept": "application/vnd.opentimestamps.v1", "User-Agent": "python-opentimestamps"})
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.status, resp.read(10001)
    except urllib.error.HTTPError as e:
        return e.code, e.read(10001)

def raw(status, body):
    return f"  raw {status} {len(body)} b64:{base64.b64encode(body).decode()}"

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
        status, body = fetch(att.uri, msg)
    except Exception as e:
        print(f"{att.uri} no answer ({type(e).__name__})")
        print(f"  raw none {str(e)[:120]}")
        continue
    answered += 1
    if status == 404:
        # A 404 is two answers. "Pending confirmation in Bitcoin blockchain" is a
        # calendar still holding the ticket; "Not found" is a calendar that has no
        # record of it at all. Both used to print "pending" (Marcus, 2026-12-09:
        # "keep the ferryman's dark lantern in the count"). Any other text is
        # printed as given, never guessed into either.
        print(f"{att.uri} {mark(body[:200].decode('utf8', 'replace'))}")
    elif status != 200 or len(body) > 10000:
        print(f"{att.uri} unreadable (http {status}, {len(body)} bytes)")
    else:
        try:
            ts = Timestamp.deserialize(BytesDeserializationContext(body), msg)
            hs = sorted({a.height for _, a in ts.all_attestations() if isinstance(a, BitcoinBlockHeaderAttestation)})
            blocks.update(hs)
            print(f"{att.uri} {','.join(map(str, hs)) or 'pending'}")
        except Exception as e:
            print(f"{att.uri} unreadable ({type(e).__name__})")
    print(raw(status, body))
print("blocks: " + ",".join(map(str, sorted(blocks))))
sys.exit(0 if answered else 2)
