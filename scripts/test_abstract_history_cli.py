"""Independent installed binary acceptance on small mathematical fixtures."""
import subprocess
import sys

exe = sys.argv[1]
checks = 0

def run(*args, accepted=True):
    global checks
    checks += 1
    p = subprocess.run([exe, *args], capture_output=True, text=True, timeout=10)
    assert (p.returncode == 0) == accepted, (args, p.returncode, p.stderr)
    if not accepted:
        assert "status=" not in p.stderr and "verified=true" not in p.stderr, p.stderr
        return None
    out = dict(row.split("=", 1) for row in p.stderr.strip().splitlines())
    assert len(out) == len(p.stderr.strip().splitlines()), p.stderr
    return out

valid = ["9,0,r,7,5,8", "4,0,w,7,1,5"]
got = run("check", "100", *valid)
assert got == {"status":"valid", "expanded":"2", "witness":"4,9"}, got
assert run("check", "100", *reversed(valid)) == got
assert run("check", "1", *valid) == {"status":"unknown","expanded":"1","witness":""}
impossible = ["1,0,r,7,1,2", "2,0,w,7,3,4"]
got = run("prove", "100", *impossible)
assert got == {"status":"impossible","expanded":"1","proof_nodes":"1","proof_edges":"0"}, got
assert run("prove", "0", *impossible) == {"status":"unknown","expanded":"0","proof_nodes":"0","proof_edges":"0"}
assert run("prove", "100", *valid)["proof_nodes"] == "0"
assert run("check", "0") == {"status":"valid","expanded":"0","witness":""}
assert run("check", "10", "1,0,r,-,0,0")["status"] == "valid"
assert run("check", "10", "1,0,r,0,0,0")["status"] == "impossible"
for args in [
    (), ("wrong","1"), ("check", "100001"), ("check","01"),
    ("check","5","1,0,w,-,0,1"), ("check","5", *[valid[0]]*2),
    ("check","5",*[f"{i},0,r,-,0,0" for i in range(21)]),
]:
    run(*args, accepted=False)
# Export and independently consume the exact synthetic certificate.
export = run("export","100",*impossible)
assert export["status"] == "impossible"
hexproof = export["certificate"]
assert len(bytes.fromhex(hexproof)) == 29
assert run("verify",hexproof,"--",*impossible) == {
    "verified":"true","proof_nodes":"1","proof_edges":"0"}
assert run("verify",hexproof[:8],hexproof[8:],"--",*impossible)["verified"] == "true"
assert run("export","0",*impossible).get("certificate") is None
assert run("export","100",*valid).get("certificate") is None
for malformed in ["X"+hexproof[1:], hexproof+"00", hexproof[:-2],
                  hexproof[:24]+"0100"+hexproof[28:]]:
    run("verify",malformed,"--",*impossible,accepted=False)
run("verify",hexproof,"--","1,0,r,-,1,2",impossible[1],accepted=False)
run("verify",hexproof,accepted=False)
# Full 1024-node proof fits the library envelope; split argv into small
# chunks to avoid host single-argument length limitations.
large = [f"{i+1},{i%8},w,1,0,5" for i in range(10)] + ["11,0,r,0,0,5"]
hexlarge = run("export","1024",*large)["certificate"]
assert len(bytes.fromhex(hexlarge)) == 72712
chunks = [hexlarge[i:i+4096] for i in range(0,len(hexlarge),4096)]
assert run("verify",*chunks,"--",*large) == {
    "verified":"true","proof_nodes":"1024","proof_edges":"5120"}
print(f"installed mathematical fixture CLI: {checks} acceptance cases passed")
