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
The further witness verifier, bounded certificates and independent
enumeration studies are not claimed by this first milestone.
