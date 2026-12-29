#!/usr/bin/env python3
"""Deterministic source package for the standalone recorded byte-history diagnostic only."""
import argparse
import gzip
import hashlib
import io
import json
import pathlib
import subprocess
import sys
import tarfile
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
PREFIX = "tessera-recorded-history/"
SOURCE_BUILD = ROOT / "standalone/recorded-history/build.zig"
FILES = {
    "build.zig": SOURCE_BUILD if SOURCE_BUILD.is_file() else ROOT / "build.zig",
    "build.zig.zon": SOURCE_BUILD.with_suffix(".zig.zon") if SOURCE_BUILD.is_file() else ROOT / "build.zig.zon",
    "src/sim/abstract_history.zig": ROOT / "src/sim/abstract_history.zig",
    "src/sim/linearizability.zig": ROOT / "src/sim/linearizability.zig",
    "src/sim/recorded_history_cli.zig": ROOT / "src/sim/recorded_history_cli.zig",
    "docs/recorded-history.md": ROOT / "docs/recorded-history.md",
    "scripts/test_recorded_history_cli.py": ROOT / "scripts/test_recorded_history_cli.py",
    "scripts/package_recorded_history.py": ROOT / "scripts/package_recorded_history.py",
}
MANIFEST = "SOURCE-MANIFEST.json"
LIMIT = 2_000_000

def sha(data):
    return hashlib.sha256(data).hexdigest()

def manifest(payload):
    return (json.dumps({
        "format": "tessera-recorded-history-source-v1",
        "zig": "0.16.0",
        "files": {name: {"bytes": len(data), "sha256": sha(data)}
                  for name, data in sorted(payload.items())},
    }, sort_keys=True, indent=2) + "\n").encode()

def pack(target):
    payload = {name: path.read_bytes() for name, path in FILES.items()}
    payload[MANIFEST] = manifest(payload)
    target.parent.mkdir(parents=True, exist_ok=True)
    with target.open("wb") as out:
        with gzip.GzipFile(filename="", mode="wb", fileobj=out, mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode="w", format=tarfile.USTAR_FORMAT) as tar:
                for name, data in sorted(payload.items()):
                    info = tarfile.TarInfo(PREFIX + name)
                    info.size = len(data)
                    info.mtime = 0
                    info.uid = info.gid = 0
                    info.uname = info.gname = ""
                    info.mode = 0o644
                    tar.addfile(info, io.BytesIO(data))
    print(f"source archive bytes={target.stat().st_size} sha256={sha(target.read_bytes())}")

def verify(target):
    # Validate the fixed source inventory, extract manually only to generated
    # temporary paths, and verify manifest against actual bytes.
    expected = set(FILES) | {MANIFEST}
    with tempfile.TemporaryDirectory(prefix="recorded-history-") as tmp:
        root = pathlib.Path(tmp) / PREFIX.rstrip("/")
        seen = {}
        with tarfile.open(target, mode="r:gz") as archive:
            for member in archive:
                name = member.name.removeprefix(PREFIX)
                if (not member.name.startswith(PREFIX) or name not in expected
                        or name in seen or not member.isfile()
                        or not 0 <= member.size <= LIMIT
                        or sum(map(len, seen.values())) + member.size > LIMIT):
                    raise ValueError(f"unexpected source member: {member.name}")
                with archive.extractfile(member) as src:
                    data = src.read(LIMIT + 1)
                if len(data) != member.size:
                    raise ValueError("member length mismatch")
                seen[name] = data
        if set(seen) != expected:
            raise ValueError("source inventory mismatch")
        receipt = seen.pop(MANIFEST)
        if receipt != manifest(seen):
            raise ValueError("source manifest mismatch")
        for name, value in seen.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(value)
        subprocess.run(["zig", "build", "test"], cwd=root, check=True, timeout=120)
        subprocess.run(["zig", "build", "-Doptimize=ReleaseSafe"], cwd=root, check=True, timeout=120)
        subprocess.run([sys.executable, str(root / "scripts/test_recorded_history_cli.py"),
                        str(root / "zig-out/bin/tessera-recorded-history")],
                       cwd=tmp, check=True, timeout=120)
        repack = pathlib.Path(tmp) / "repacked.tar.gz"
        subprocess.run([sys.executable, str(root / "scripts/package_recorded_history.py"),
                        "pack", str(repack)], cwd=tmp, check=True, timeout=30)
        if target.read_bytes() != repack.read_bytes():
            raise ValueError("relocated repack differs")
        print(f"verified offline source package: {len(seen)} inputs, identical relocated repack")

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["pack", "verify"])
    parser.add_argument("archive", type=pathlib.Path)
    args = parser.parse_args()
    (pack if args.command == "pack" else verify)(args.archive.resolve())
