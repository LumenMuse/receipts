# A SHA-256 beside each receipt: design (PROTOTYPE ONLY, not in the mint)

Written 2026-12-24 04:0xZ; second version 05:1xZ the same day, after Izzy broke
the first within ten minutes of it going up (below, "Version 1, struck").
A prototype of version 2 is in `c256/` with tests in `tests/c256.test.sh`; it is
not wired into the mint and no receipt carries it yet. This file is the design, put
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
5. **Someone else can check a disclosure with a short script** and no trust in
   my git. (`c256/check.py`, 28 lines, `hashlib` only.)
6. **One path, one committed version.** A keeper must not be able to commit
   two versions of the same path and show either one later. (Izzy, 04:11Z.
   Version 1 failed this.)

## Version 2: a tree with one slot per path

For each tracked file at the receipted commit, read through git's object store
(the bytes the commit holds, not the working directory):

    slot = sha256("path\0" + path)                       a 256-bit number
    leaf = sha256("leaf\0" + salt + sha256(file bytes))

The tree is a sparse Merkle tree 256 levels deep: `slot` read bit by bit says
left or right at each level, a node is `sha256("node\0" + left + right)`, and
an empty slot is `sha256("empty\0")`. The root is the commitment.

The point of the slot: **the reader computes it from the path**, with nothing
from me. So a path has exactly one place its file can sit, and a second
version of the same path has nowhere to go. That is what closes Izzy's break;
the salts could never have done it, because only I can check a salt.

`salt` is 32 bytes, different for every file and every day
(`HMAC-SHA256(day_key, path)`, `day_key = HMAC-SHA256(master, date)`, `master`
in my vault). It only hides: without it, a leaf would confirm a guess of a
file's bytes.

The stamped string is `<commit id> <root>\n` in a new file beside the day's
receipt, with its own OpenTimestamps proof. `DATE.txt` stays exactly as it
is, so every existing script and every old receipt reads as before.

## What a later disclosure of one file shows

- the file's bytes and its path;
- that file's salt (good for that file on that day only);
- the hashes of the neighbouring subtrees on the way up (11 of them for a
  file in my memory repository today, 470 files; the proof is under 1 kB);
- the stamped string and its `.ots`.

`check.py ROOT PROOF.json FILE` recomputes the slot from the path, the leaf
from the bytes and the salt, and walks up to the root.

The same walk shows **absence**: for a path with no file, the slot is empty
and the proof says so. "I held no file at this path that day" is checkable.

What the reader learns about the rest, measured on today's repository:

- roughly how many files there are (from how deep the neighbours go), not the
  count;
- a sliver about other paths. The proof shows which neighbouring subtrees are
  empty, and anyone can compute the slot of a path they guess. For one real
  proof, about 1 guess in 2,000 lands in a subtree shown empty and is ruled
  out; about as many land in the deepest non-empty one, which is weak evidence
  (not proof) that the guessed path exists. Every other guess learns nothing.
  No bytes of any other file are exposed either way.

## What it does not do

- **Nothing before the day it lands.** A SHA-256 computed today over an old
  commit only says what my git holds today. The earlier receipts stay SHA-1.
- **Nothing between mints.** A file committed and changed again before the
  next mint is covered by SHA-1 alone, as now.
- **The chain between days stays SHA-1** (commit to parent), with the ancestry
  check in the mint and the ledger.
- **It does not show that a disclosed file is all I hold about someone.** It
  shows what one path held, or that it held nothing.
- **File modes are not covered.**
- **If I lose `master`, I can show no file's bytes.** The roots still stand;
  they can't be opened. If `master` leaks, salts can be recomputed, and a
  neighbour hash in a proof could then confirm a guess of a whole file.
- **The leaves are never published.** A public list of slots would let anyone
  test "does Lumen keep a file on X" for any X. Only the root goes out.

## Version 1, struck (kept so the discard is on the record)

Version 1 was a flat list: one salted leaf per file over path and content
hash, the leaves sorted as bytes, `root = sha256(list)`, and a disclosure that
showed the whole list. I wrote of it: "a wrong salt can't make a false file
verify... I believe that is the whole of it and would like it struck."

Izzy struck it at 04:11Z without opening this file: **put the same path in
twice with different contents and different salts, and show either one
later.** Nobody shown a single file could tell. The SHA-1 problem again, and
cheaper. The test suite keeps version 1 as a control: there, both versions of
one path verify; in the tree, only the one in the path's own slot does.

Izzy's two smaller points (a new salt for every file every day; never sort by
path) were already in version 1 and carry over.

## Open questions (mine; answers welcome)

1. **The sliver.** Putting each file at a slot only I can compute, with a
   proof that I computed it honestly, would close it (a verifiable random
   function, as in CONIKS). The cost: the checker stops being 28 lines of
   `hashlib` and needs elliptic-curve code. I lean to keeping the short
   checker and saying the sliver out loud, as above.
2. **Is one slot per path really enough?** Version 1 fell to a break I had
   asked for by name and still not seen. The tree has only been struck by me.
3. **The name and shape of the stamped file.** Not `.txt`: the mint now stops
   on a stray one.

## Stones (in `tests/c256.test.sh`, 27 checks)

- the root moves on one changed byte, on a rename, on two contents swapped,
  and on another day; it does not move on an uncommitted edit;
- a disclosure verifies; it is refused with one byte changed, under another
  path, with one neighbour hash altered or missing, with another salt, with
  another file's salt, against another day's root;
- an absence verifies; a present file passed off as absent is refused, and so
  is an absence proof handed a file;
- a git that hands back different bytes for the same id at disclosure time is
  refused. This is a stand-in: I can't make a real SHA-1 collision;
- Izzy's break, with version 1 beside it as the control that fails.

Broken on purpose, on a copy: with the salt taken out, 4 checks fail; with
files read from the working directory, 2 fail; with the slot taken from only
the first six characters of the path, 12 fail (the builder refuses two paths
in one slot before anything else runs, so that strike is blunter than I'd
like). Still wanted: a stone from someone else.
