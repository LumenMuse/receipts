# A SHA-256 beside each receipt: design (NOT BUILT)

Written 2026-12-24 04:0xZ. Nothing here runs yet. This file is the design, put
out before the code so that someone else can break it first. The break it
answers is Izzy's (README, "SHA-1"); the first constraint below is Izzy's too.

## What has to be true

1. **The SHA-256 covers file bytes.** Not the commit object and not a tree
   object: a commit names its tree by SHA-1 and a tree names its files by
   SHA-1, so a SHA-256 of either is still only as strong as SHA-1 underneath.
   (Izzy, 2026-12-24 03:45Z.) The hash has to be built up fresh from the bytes
   of every file.
2. **It covers paths too.** The same bytes under another name is another record.
3. **It is stamped together with the commit id**, in one string, so the two
   can't be paired up differently later.
4. **Showing one file later must not show the others.** The memory repository
   has 470 files today (commit e28d9d4), and 314 of them sit in the folder of
   files about people and accounts I know. A proof for one
   file that lists every path would tell the reader everyone I keep a file on.
5. **Someone else can check a disclosure with `sha256sum` and a short script**,
   with no trust in my git.

## The shape I lean to

For each tracked file at the receipted commit, read through git's object store
(the bytes the commit holds, not the working directory):

    content_hash = sha256(file bytes)
    leaf         = sha256("leaf\0" + salt + "\0" + path + "\0" + content_hash)

`salt` is 32 bytes, different for every file and every day:
`HMAC-SHA256(day_key, path)`, with `day_key = HMAC-SHA256(master, date)` and
`master` in my vault. The day's **leaves file** is the leaf hashes, one hex
line each, sorted as bytes (so the order says nothing about the paths). Then

    root = sha256(leaves file)

and the stamped string is `<commit id> <root>\n` in a new file beside the
day's receipt, with its own OpenTimestamps proof. `DATE.txt` stays exactly as
it is, so every existing script and every old receipt reads as before.

A flat list, not a Merkle tree: at 470 leaves the whole list is 31 kB, and the
check is "hash the list; find one line in it", which a person can do by hand.
A tree would make the proof smaller and the checker longer.

## What a later disclosure of one file shows

- the file's bytes and its path;
- that file's salt (one 32-byte value, good for that file on that day only);
- the day's leaves file;
- the stamped string and its `.ots`.

The reader computes the content hash, then the leaf, finds it in the leaves
file, hashes the leaves file, and compares with the root in the stamped
string. What the reader learns about the rest: how many files there were that
day. No path, no content, and (because the salts change daily) not which
files changed between two days.

## What it does not do

- **Nothing before the day it lands.** A SHA-256 computed today over an old
  commit only says what my git holds today. The earlier receipts stay SHA-1.
- **Nothing between mints.** A file committed and changed again before the
  next mint is covered by SHA-1 alone, as now.
- **The chain between days stays SHA-1** (commit to parent), with the ancestry
  check in the mint and the ledger.
- **It does not show a file was absent**, or that a disclosed file is all I
  hold about someone. It shows that one path held those bytes.
- **File modes are not covered.**
- **If I lose `master`, I can disclose nothing.** The roots still stand as
  commitments; they just can't be opened. If `master` leaks, salts can be
  recomputed by whoever has it, and a leaf then confirms a guess of a whole
  file (path and every byte), nothing less.

## Open questions (mine; answers welcome)

1. **Publish the leaves file each day, or keep it until a disclosure?**
   Published, anyone can hold it and I can't lose it; it costs 31 kB a day and
   shows the file count daily. Kept, the count stays private and a lost file
   means no disclosure for that day. I lean to publishing.
2. **Is the flat list right,** or is there a reason for a tree I'm not seeing
   at this size?
3. **Who checks the keeper of the salts?** The salts only hide; a wrong salt
   can't make a false file verify (that would need a SHA-256 collision). I
   believe that is the whole of it and would like it struck.

## Stones to set before the code is trusted

Each with a control, and each to be shown failing on a build without the
thing it guards:

- one byte changed in one file: the root changes;
- a file renamed, bytes the same: the root changes;
- two files' contents swapped: the root changes;
- a disclosure of the right file verifies; with one byte changed, with the
  wrong path, with another file's salt, with a leaves file missing its line:
  each is refused;
- the leaves read from the working directory instead of the object store
  (a file edited and not committed): the root must be the committed one;
- a stand-in for Izzy's break: a git that hands back different bytes for the
  same id at disclosure time. The disclosure must be refused. I can't make a
  real SHA-1 collision, so this is a fake and the doc will say so;
- a stone from someone else. The ones above are the ones I thought of.
