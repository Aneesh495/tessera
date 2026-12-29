# Recorded byte-history diagnostic

The standalone package builds Tessera's native recorder and bounded exact diagnostic without a storage engine, service, production trace or network. It uses Zig 0.16.0 and standard Python only for the package builder and independent installed-process acceptance.

```sh
zig build test
zig build -Doptimize=ReleaseSafe
./zig-out/bin/tessera-recorded-history check 3 9,1,r,61,-,0,1 4,2,w,61,,2,3 7,3,r,61,,4,5
./zig-out/bin/tessera-recorded-history replay 9 4 7 -- 9,1,r,61,-,0,1 4,2,w,61,,2,3 7,3,r,61,,4,5
python3 scripts/test_recorded_history_cli.py ./zig-out/bin/tessera-recorded-history
```

Operations are canonical decimal ID, client ID, r or w, lower-case hexadecimal key bytes, lower-case hexadecimal value bytes or "-" for absent, logical start and end. Empty hex fields mean present empty bytes. Only reads can be absent; duplicate IDs and reversed intervals reject. Equal endpoints overlap. At most 20 completed operations, eight distinct keys, 64 bytes per key or value in the CLI, and 100,000 nonterminal search nodes. Status valid carries a complete original-ID witness; impossible or unknown carries none. Budget exhaustion is unknown, not a failure finding. The separate replay command independently checks the proposed sequence against the recorded fixture. It does not prove production behavior or test a running storage system.

The native API preserves the historical legacy empty-read convention for its existing boolean checker but rejects such ambiguous observations in the exact diagnostic. Prefer explicit `recordExact` for new synthetic fixtures. The package manifest is a deterministic source inventory, not a signed production attestation. Reports go to stderr and invalid inputs or witnesses return nonzero. The abstract integer-history study remains a distinct package.
