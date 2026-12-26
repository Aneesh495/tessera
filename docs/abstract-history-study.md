# Finite abstract register history study

This separate Zig module uses at most 20 operations and 8 abstract keys,
with optional byte values and integer logical endpoints. It does not run
the storage engine, communicate with a network, or make claims about
production consistency. It checks a mathematical register model starting
with all keys absent. Reads must match the selected prior write or absence;
writes carry one byte. A zero value is different from absence.

A strictly earlier completion than a later invocation creates a precedence
edge. Equal endpoints overlap. Duplicate IDs, reversed intervals, invalid
keys and absent writes are rejected before search. The bounded exact search
enumerates eligible operations in ascending ID order, applying independent
register states. The finite result is valid with a witness, impossible
after complete bounded exploration, or unknown on node-budget exhaustion.
Unknown/impossible never return a partial witness.

The actual executable authority is the native Zig module. The standard
library tests exercise overlapping and strictly ordered histories,
absent versus zero, input validity, deterministic order and explicit
budget exhaustion. Use `zig build test` with the pinned Zig toolchain.
The detached witness verifier does not reuse the search state or precedence
bitset. It maps supplied operation IDs to the original history, checks every
strict precedence relation, then independently scans the previous writes
of each read key. It rejects missing, duplicate, unknown, stale or misordered
operations. A native test enumerates all 1,728 three-operation histories
from a small action/interval alphabet, compares full permutations against
the bounded search and replays every valid witness. This is finite evidence,
not a general production-history claim.


## Bounded impossible-history explanation

The core finder first verifies the original history and then repeatedly
deletes one eligible operation while the remaining history is still
impossible. It shares one exact nonterminal-node budget across the
original and every deletion query. A budget stop yields unknown and no
claimed core. The contextual mode preserves every original write, so a
stale-read explanation cannot merely remove its supplying write.
Unrestricted mode permits any operation deletion. Results are
one-deletion-minimal, not necessarily globally smallest.

A separate small-certificate verifier independently enumerates every
complete permutation of the original history and returned subhistory,
checks original ID membership/order and verifies that every permitted
single deletion becomes valid. Its explicit limit is eight original
operations. This provides independently checkable bounded evidence
rather than relying on the searcher's boolean or last operation ID.
Native tests compare both policies over all 144 two-operation cases
and reject altered context, valid originals and exhausted budgets.


## Independent-key composition

Each abstract register key can be studied separately with the same shared
search budget. An impossible projection rules out a valid original order.
For valid local witnesses, add their consecutive order edges to every
original strict real-time edge, then assemble a deterministic topological
sequence by ascending available ID. Independently replay the combined
witness. A budget stop or unexpected cycle returns unknown, not a false
impossibility. The assembly has a fixed 20-operation bound.

The native oracle compares all 1,728 tiny synthetic histories (783 valid,
945 impossible) against complete order enumeration. An independent direct
permutation script also obtained 57 impossible two-operation histories,
114 independently checked deletion-policy cores. Those counts are native
regression expectations. A separate eight-operation overlapping
synthetic example makes the global search exhaust 40 expansions, while
the impossible two-operation key projection resolves after two local
expansions. This is a measured mathematical counterexample to the need
to explore unrelated interleavings, not a general performance claim.


## Detached negative witness DAG

For bounded impossible histories the native producer can record an
explicit DAG of the complete enabled abstract-state search. State identity
is the set of completed operations plus current labelled register values.
Only fully proved impossible nodes enter a memo table. Every edge names
an eligible operation and its exact successor; child nodes precede their
parents. The path may never reach a fully completed history. The explicit
proof cap is 1,024 states; state-budget exhaustion or a valid history
returns no partial negative proof.

The detached verifier recomputes all eligible operations directly from
original endpoints and register labels, enforces exact edge coverage,
unique state identities, consistent successor states, postorder and
reachability from the empty root. It does not call the producer or trust
reported search counts. The native finite oracle compares all 1,728 small
histories and independently verifies 945 impossible proof DAGs. Negative
controls remove an edge, introduce a non-decreasing child, alter the root,
and attempt to verify partial results. This is bounded abstract evidence,
not a certificate for arbitrary production histories.


### Exact negative proof size envelope

For w fully overlapping abstract writes, each assigning value one,
followed in the same overlapping interval by a read of never-written
zero, every subset of writes is reachable and impossible to complete.
Independently of the search implementation the negative proof has
exactly 2^w states and w·2^(w−1) enabled transitions. Native tests check
w=9 and w=10 (512/1,024 states and 2,304/5,120 edges), replay the full
detached proof, and confirm one fewer search expansion returns unknown.
With 11 writes the 1,024-node proof cap is insufficient even under a
larger search budget and no partial proof is returned. This is a bounded
analytical family with no real data or system behavior involved.

## Native offline fixture interface

The separate `tessera-history-study` executable uses only the abstract
model, with no file input or production command integration. Arguments are
canonical decimal mathematical tokens `id,key,r|w,value|-,start,end`;
`-` denotes absence and is allowed only for reads. Output goes to stderr
and contains a deterministic status and search count plus an explicit
witness for valid checks or a verified negative-proof size for impossible
proof requests. Unknown yields no partial evidence. The CLI bounds input to
20 operations and the budget to 100,000 expansions; invalid or duplicate
tokens exit unsuccessfully without a result line.

Example in a synthetic mathematical fixture:

`tessera-history-study check 100 9,0,r,7,5,8 4,0,w,7,1,5`

Result: valid, witness IDs 4,9; reversing the input enumeration leaves that
witness unchanged. Native parser tests and independent installed executable
acceptance verify ordinary, absent/zero, malformed and bounded cases.

## Detached proof byte format

The standalone native encoder stores a fixed-width little-endian mathematical
certificate (version THS1) with no padding or native pointer-sized fields.
Header: four ASCII version bytes, node count and root index (two bytes each).
Each node has four bytes of completed-operation bits, eight two-byte register
codes (zero = absent, 1..256 = byte + 1), and one edge-count byte. Each edge
stores an eight-byte operation ID and two-byte child node index. The fixture
operation order determines the completed-operation bit positions. Exact byte
ordering is deterministic for the supplied proof and fixture order.

The decoder checks bounds, child postorder, malformed lengths and complete
consumption before publishing a nonempty proof. It does not treat successful
decoding as mathematical verification: replay the supplied fixture with the
independent detached verifier. Tests reject every truncated prefix of a small
certificate, extra bytes, wrong version, syntactically valid forged states and
changed fixture semantics. A 1,024-node, 5,120-edge proof has exactly 72,712
bytes and is independently verified after a byte-identical roundtrip.

The installed command also exposes `export BUDGET [fixture...]` to produce a
single lowercase-hex certificate line on a verified impossible result and
`verify HEX-CHUNK [HEX-CHUNK ...] -- [fixture...]` to decode and independently
replay the original fixture. Splitting the hex into even-length chunks
avoids host argument-length limitations for the complete bounded proof.
Valid and unknown exports emit no certificate; malformed or forged replay
exits unsuccessfully without a success line. All data are literal synthetic
mathematical tokens, not file paths or production traces.

## Reproducible standalone source package

Using Zig 0.16.0, run
`python3 scripts/package_abstract_history.py pack /tmp/history-study.tar.gz`
and then
`python3 scripts/package_abstract_history.py verify /tmp/history-study.tar.gz`.
The eight explicitly named source inputs and deterministic manifest form a
source-only archive. It excludes every production implementation and its
dependencies. Verification independently checks exact member inventory and
manifest, builds and tests the relocated source, runs the installed CLI from
outside its checkout and compares a relocated repack byte-for-byte. Hosted CI
preserves the resulting source package after successful verification. No
license or operational deployment claim is conveyed by this source snapshot.
