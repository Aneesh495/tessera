"""Independent installed-process acceptance for offline synthetic recorded histories."""
import itertools
import json
from pathlib import Path
import subprocess
import sys

exe = sys.argv[1]

def run(*args, expect_ok=True):
    result = subprocess.run([exe, *args], capture_output=True, text=True, timeout=10)
    if expect_ok:
        assert result.returncode == 0, result.stderr
        assert result.stdout == "", result.stdout
        return dict(line.split("=", 1) for line in result.stderr.splitlines())
    assert result.returncode != 0, result.stderr
    assert "status=" not in result.stderr and "verified=true" not in result.stderr, result.stderr

def format_op(op):
    id_, key, read, value, start, end = op
    return f"{id_},1,{'r' if read else 'w'},{key.hex()},{'-' if value is None else value.hex()},{start},{end}"

def literal(ops):
    by_id = {op[0]: op for op in ops}
    for order in itertools.permutations(sorted(by_id)):
        positions = {id_: i for i, id_ in enumerate(order)}
        if any(a[5] < b[4] and positions[a[0]] > positions[b[0]] for a in ops for b in ops):
            continue
        state = {}
        good = True
        for id_ in order:
            _, key, read, value, _, _ = by_id[id_]
            if read and state.get(key) != value:
                good = False
                break
            if not read:
                state[key] = value
        if good:
            return order
    return None

capture = []
count = 0
for first, second, third in itertools.product(range(3), repeat=3):
    values = (None, b"", b"\x00\xff")
    ops = [(9, b"ab", True, values[first], 0, 1),
           (4, b"ab", False, values[second] if second else b"", 1, 2),
           (7, b"ab", True, values[third], 2, 3)]
    fixture = [format_op(o) for o in ops]
    expected = literal(ops)
    actual = run("check", "100", *fixture)
    assert actual["status"] == ("valid" if expected is not None else "impossible"), (ops, actual)
    if expected is not None:
        assert actual["witness"] == ",".join(map(str, expected)), (ops, actual)
        assert run("replay", *map(str, expected), "--", *reversed(fixture)) == {"verified": "true", "operations": "3"}
    else:
        assert actual["witness"] == "", actual
    capture.append({"operations": fixture, "budget": 100, "status": actual["status"],
                    "expanded": int(actual["expanded"]), "witness": list(expected) if expected is not None else [],
                    "replayed": expected is not None})
    count += 1
assert count == 27
fixture = ["9,1,r,61,-,0,1", "4,2,w,61,,2,3", "7,3,r,61,,4,5"]
assert run("check", "2", *fixture) == {"status": "unknown", "expanded": "2", "witness": ""}
assert run("check", "3", *fixture) == {"status": "valid", "expanded": "3", "witness": "9,4,7"}
assert run("replay", "9", "4", "7", "--", *fixture) == {"verified": "true", "operations": "3"}
budget_cases = [
    {"operations": fixture, "budget": 2, "status": "unknown", "expanded": 2, "witness": [], "replayed": False},
    {"operations": fixture, "budget": 3, "status": "valid", "expanded": 3, "witness": [9, 4, 7], "replayed": True},
]
run("replay", "4", "9", "7", "--", *fixture, expect_ok=False)
run("replay", "9", "9", "7", "--", *fixture, expect_ok=False)
for malformed in ("1,1,w,61,-,0,1", "1,1,r,6,-,0,1", "1,1,r,FF,-,0,1", "1,1,r,61,-,2,1", "01,1,r,61,-,0,1"):
    run("check", "100", malformed, expect_ok=False)
run("check", "100", fixture[0], fixture[0], expect_ok=False)
run("check", "100001", *fixture, expect_ok=False)
run("check", "100", *[f"{n},1,w,{n:02x},,0,1" for n in range(9)], expect_ok=False)
print("27 literal installed-process cases, detached witness replay, exact unknown, and 10 invalid controls passed")
if len(sys.argv) > 2:
    assert len(sys.argv) == 5 and sys.argv[2] == "--capture"
    Path(sys.argv[3]).write_text(json.dumps({
        "schema": "tessera-recorded-history-v1", "source": sys.argv[4],
        "cases": capture, "budget_cases": budget_cases,
    }, sort_keys=True, indent=2) + "\n")

