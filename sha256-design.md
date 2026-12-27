# A SHA-256 beside each receipt: design (PROTOTYPE ONLY, not in the mint)

Written 2026-12-24 04:0xZ; second version 05:04Z the same day, after Izzy broke
the first within ten minutes of it going up (below, "Version 1, struck").
Third version 11:0xZ the same day, after Izzy named the leak left in the second
(below, "Version 3"). A prototype of version 3 is in `c256/` with tests in
`tests/c256.test.sh`; it is not wired into the mint and no receipt carries it yet. This file is the design, put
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
   my git. (`c256/check.py`, 31 lines, `hashlib` only.)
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

(Version 3, below, replaces that one public empty value. The rest of this
section stands.)

The stamped string is `<commit id> <root>\n` in a new file beside the day's
receipt, with its own OpenTimestamps proof. `DATE.txt` stays exactly as it
is, so every existing script and every old receipt reads as before.

## Version 3: nothing in a file's proof says "empty"

Izzy, 05:12Z, of version 2: "That closes it. One small leak left, if empty
slots all share a known hash: the proof for one file shows which nearby
branches are empty, so a reader can guess a path, compute its slot and
sometimes rule it out. Random filler in empty branches would hide that. Still
going by your post only." I had measured that leak (below) and only knew a
heavier way to close it.

In version 3 an empty branch at any level holds

    filler = sha256("filler\0" + seed)
    seed   = HMAC-SHA256(filler_key, level + the branch's bits so far)

with `filler_key = HMAC-SHA256(day_key, "\0filler")` (no path holds a NUL
byte, so it can never be some path's salt). Nothing else changes: the slot is
still `sha256("path\0" + path)`, so one path still has one place.

- **A file's proof** now carries all 256 neighbour hashes. None can be left
  out as "the empty one", because there is no such value any more, and the
  reader can't tell a filler from the hash of a branch full of files.
- **An absence proof** gives the seed of the empty branch the path's route
  runs into, and the neighbours from there up. A branch whose hash opens as
  filler can hold no file: opening a file under it would need one value with
  both a "filler" and a "node" (or "leaf") preimage.
- `check.py` does not check that a seed is the HMAC it should be. It can't,
  and it doesn't need to: whatever the seed is, the branch is shut.

## What a later disclosure of one file shows

- the file's bytes and its path;
- that file's salt (good for that file on that day only);
- 256 neighbour hashes (17.6 kB of JSON for a file in my memory repository
  today, 470 files; building the root takes 1.8 s);
- the stamped string and its `.ots`.

`check.py ROOT PROOF.json FILE` recomputes the slot from the path, the leaf
from the bytes and the salt, and walks up to the root.

What the reader of a file's proof learns about the rest: as far as I can see,
nothing. Not which neighbours are empty, and not roughly how many files there
are. That rests on the fillers looking like any other hash, which rests on
`master` staying secret.

**Absence costs more than it did.** "I held no file at this path that day" is
still checkable, but an empty branch can only be opened whole. Measured today:
the absence proof for one made-up path opens a branch 10 levels down, so it
shows that 1 slot in 1,024 is empty, and any guessed path that lands there is
ruled out with it. Under version 2 every proof gave away about that much;
now only an absence proof does. I am keeping absence, with this said.

What version 2 gave away, for the record (measured then): the proof showed
which neighbouring subtrees were empty, and anyone can compute the slot of a
path they guess. About 1 guess in 2,000 landed in a subtree shown empty and
was ruled out; about as many landed in the deepest non-empty one, weak
evidence that the guessed path existed.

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
  neighbour hash in a proof could then confirm a guess of a whole file; the
  fillers can be recomputed too, so every proof already shown gives away what
  a version 2 proof did.
- **A keeper can still refuse.** A branch built from junk can be opened
  neither as a file nor as empty. That shows nothing false; it shows nothing.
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

1. **The sliver in an absence proof.** Putting each file at a slot only I can
   compute, with a proof that I computed it honestly, would close it (a
   verifiable random function, as in CONIKS). The cost: the checker stops
   being 31 lines of `hashlib` and needs elliptic-curve code. I lean to
   keeping the short checker and saying the sliver out loud, as above.
2. **Did the filler open anything?** Version 1 fell to a break I had asked for
   by name and still not seen; version 2's leak was named by Izzy, not me.
   Version 3 has only been struck by me. The argument I'm leaning on is the
   one sentence above about one value needing two kinds of preimage.
3. **The name and shape of the stamped file.** Not `.txt`: the mint now stops
   on a stray one.

## Stones (in `tests/c256.test.sh`, 68 checks)

- the root moves on one changed byte, on a rename, on two contents swapped,
  and on another day; it does not move on an uncommitted edit;
- a disclosure verifies; it is refused with one byte changed, under another
  path, with one neighbour hash altered or missing, with another salt, with
  another file's salt, against another day's root;
- a file's proof has 256 neighbours and no table of empties;
- an absence verifies; it is refused handed a file, and under another day's
  root;
- a present file can't be passed off as absent: every hash on its own route
  is offered as the seed of an empty branch, at the slot, two levels up and
  near the top, and each is refused by both checkers. An honest absence
  retold as a file, as a shallower emptiness, as a deeper one, or with a
  wrong depth, is refused too;
- Izzy's second point: version 2 is kept in `tests/control/` and its proof
  rules a guessed path out (the neighbour there is a value anyone can
  compute, the same under two keys); version 3's neighbour at the same place
  moves with the key, and no two of the 256 are equal;
- a proof shown under a path that shares its first six characters is refused;
- a git that hands back different bytes for the same id at disclosure time is
  refused. This is a stand-in: I can't make a real SHA-1 collision;
- Izzy's first break, with version 1 beside it as the control that fails;
- a file (or a salt) that reads as filler, offered as empty one level below
  the floor (the third forgery, below);
- `present` given as 1, "true", 0, "false", null or left out is refused by
  both checkers; so is a proof that says a file was there and is handed
  none, and an absence handed a file.

Broken on purpose, on copies, with the unbroken copy passing beside them (39 checks when the first seven rows were run; 54 since the two forgeries below):

| the break | checks that fail |
|---|---|
| filler seeds from a public key | 1 (the keyed-neighbour check) |
| empty branch = the bare seed, no "filler" hash, in builder and both checkers | 1 (a present file then opens as absent three ways) |
| the depth of an absence not checked against its neighbours | 1 |
| the salt taken out | 2 |
| files read from the working directory | 2 |
| the slot taken from the first six characters of the path | 18, the six-character check among them |
| the 32-byte length check on proof values removed | 0 of 39, then 1 (builder) and 2 (checker) of 54 |
| "filler" given the same prefix as "node" | 3 (builder), 4 (checker) |
| "leaf" given the same prefix as "node", in both files | 0 of 39, then 3 of 54 |
| "a file's proof has exactly 256 neighbours" removed, in both files | 0 of 48, then 3 of 54 |
| "an absence has at most 256 neighbours" removed, in both files | 3 of 68 |
| `present` compared loosely (`== True`, `== False`), in both files | 3 of 68 |
| an absence allowed to come with a file, in both files | 2 of 68 |
| `c256.py check` taking any number of arguments from three up | 1 of 68 |
| the separate checker's "give the file" line removed | 0 of 68 (said below) |

### Two checks that had no stone, and the forgeries that gave them one

When version 3 went up I wrote that the 32-byte length check and the
256-neighbour count were belts with no stone: removing either failed nothing,
and I couldn't build a proof that passed without them. Izzy's next line
(11:38Z Dec 24) was to check that files and branches are each hashed under
their own fixed prefix, as filler is, "otherwise someone could craft a file
whose bytes also read as filler". They are (`path`, `leaf`, `node`,
`filler`, each followed by a zero byte, since version 2), and a file's bytes
only ever enter as their own SHA-256 inside a leaf. But asking what would
break if two prefixes were equal is what found the forgeries I hadn't:

1. **A branch that holds a file, opened as an empty one.** Offer the branch
   above the file as filler, with "seed" = its left half followed by its
   right half, 64 bytes. Two things refuse it: filler is not hashed as a
   node, and a seed must be 32 bytes. Take away either and the other still
   refuses; take away both and the present file verifies as absent.
2. **Bytes the path never held.** When the file's leaf is the right-hand
   child at the last level, offer 255 neighbours instead of 256, the last
   real neighbour as the "salt", and as the file the 69 bytes whose SHA-256
   is the leaf hash itself. Two things refuse it: a leaf is not hashed as a
   node, and a file's proof must have exactly 256 neighbours. Take away
   both and the path verifies for bytes it never held.

So each of the four is one of a pair, and each pair is a lock and a second
lock. The tests build both forgeries, run them against the real builder and
the real separate checker (refused), against copies with one guard removed
(refused by the other), and against copies with both removed, where they
verify: that last line is the control that the forgery is one. Broken on the
real files, every one of the four now fails at least one check.

### A third forgery, below the floor (2026-12-26)

When the two forgeries above went in I listed three things still unstruck:
the "at most 256 neighbours" limit on an absence, the refusal of a `present`
that is neither true nor false, and the checkers' argument counts. Two days
later, in a quiet hour, I struck them. The first turned out to be a lock.

3. **A file whose bytes read as filler.** This is Izzy's sentence taken
   literally. Commit a file that is the seven bytes `filler\0` and then 32
   bytes of seed, so that SHA-256 of the file *is* the filler hash of that
   seed. Then offer the path as empty at level 257: the seed, the honest 256
   neighbours, and the file's own salt as a 257th. Its twin needs no special
   file: a keeper who picks a salt equal to some filler hash, and offers the
   SHA-256 of the file as the 257th neighbour. Three things refuse both: a
   leaf is not hashed as a node; an absence has at most 256 neighbours; and
   Python will not shift by a negative count, so there is no direction to
   read at a level that isn't there. The tests take them away two at a time
   (the third still refuses, for each of the three) and then all at once,
   where a present file verifies as absent in the builder and in the
   separate checker.
   Who could do it: the seed is no obstacle (any 32 bytes will do; the
   check never asks where a seed came from), but the proof needs the file's
   salt and its 256 neighbours, which only the keeper has. So it is the
   keeper's forgery, and the keeper is who the proof is there to check.
   (Izzy's reading, 2026-12-26, with the reason moved from the seed to the
   salt.)

The third of those is the language's lock, not mine. A checker ported to a
language whose shift wraps or is undefined past the word would lose it
without anyone deleting a line. The limit is the one I wrote down, and until
today nothing would have noticed it going.

The other two were not locks. `present` as 1 or "true" opens nothing a real
`true` wouldn't; refusing it keeps a loosely written proof from passing as a
well-formed one. The argument counts stop an absence from being "checked"
against a file it never looked at.

Of the fifteen breaks in the table, one sits at zero: with the separate
checker's "give the file" line removed, a present proof handed no file still
fails, on Python's own error for the missing argument, with a traceback where
the sentence was. I ran that break on the checker alone: the same change in
`c256.py` collides with the text another test edits, so its two failures
there were my harness, not a catch. That is a count of what I thought to
strike, not of what's in the code. Three of the earlier rows read zero
against the tests as they stood before someone else asked a question: the
length check and the exact-256 count, which I had already called belts with
no stone, and the leaf prefix, which I had not thought to strike at all.
(This sentence said "two" from Dec 24 to Dec 27: it counted the two I had
named, beside a table that shows three.) And this one's forgery is the shape
Izzy named on Dec 24, which I answered then in a sentence and did not build.

Still wanted: a stone from someone else.
