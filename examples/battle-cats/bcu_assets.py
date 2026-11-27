#!/usr/bin/env python3
"""Fetch and unpack Battle Cats Ultimate (BCU) asset packs.

The Battle Cats APK only ships art for a handful of units: the rest is
downloaded from PONOS servers at runtime. The fan simulator BCU mirrors the
full game data (all unit/enemy sprites, animations, backgrounds) in the public
GitHub repo battlecatsultimate/bcu-assets as `.bcuzip` packs.

    python bcu_assets.py list                       # show packs in the repo
    python bcu_assets.py fetch <out dir> [pack ...] # download (default: 000001-000010)
    python bcu_assets.py unpack <file.bcuzip> <out dir> [--only REGEX]

.bcuzip format (BCU_java_util_common io/PackLoader.java):
    16 bytes  md5("battlecatsultimate")          magic
    16 bytes  AES-128 key                         (md5 of the pack password)
    4 bytes   little-endian length of the JSON descriptor
    N bytes   descriptor, AES-128-CBC, IV = md5("battlecatsultimate"), padded to 16
    then each file listed in descriptor.files[] at its `offset`, padded to 16,
    each encrypted separately (fresh CBC state, same key/IV); trailing pad bytes
    are dropped using the size from the descriptor.
"""

from __future__ import annotations

import hashlib
import json
import pathlib
import re
import struct
import subprocess
import sys

from Crypto.Cipher import AES

REPO = "battlecatsultimate/bcu-assets"
MAGIC = hashlib.md5(b"battlecatsultimate").digest()
IV = MAGIC


def regulate(n: int) -> int:
    return n if n % 16 == 0 else (n | 0xF) + 1


def _api(path: str, raw: bool = False) -> bytes:
    cmd = ["curl", "-sfL", "-m", "600", f"https://api.github.com/{path}"]
    if raw:
        cmd[1:1] = ["-H", "Accept: application/vnd.github.raw"]
    return subprocess.run(cmd, check=True, capture_output=True).stdout


def list_packs() -> list[dict]:
    return json.loads(_api(f"repos/{REPO}/contents/assets"))


def fetch(out: pathlib.Path, names: list[str]) -> list[pathlib.Path]:
    out.mkdir(parents=True, exist_ok=True)
    packs = {p["name"]: p for p in list_packs()}
    got = []
    for n in names:
        n = n if n.endswith(".bcuzip") else f"{n}.asset.bcuzip"
        p = packs[n]
        dst = out / n
        if not (dst.exists() and dst.stat().st_size == p["size"]):
            # git blob API serves files up to 100 MB (contents API stops at 1 MB)
            dst.write_bytes(_api(f"repos/{REPO}/git/blobs/{p['sha']}", raw=True))
        print(f"{n}: {dst.stat().st_size // 1024} KB")
        got.append(dst)
    return got


class BcuZip:
    def __init__(self, path: pathlib.Path):
        self.f = path.open("rb")
        head = self.f.read(16)
        if head != MAGIC:
            raise ValueError("not a bcuzip (header mismatch)")
        self.key = self.f.read(16)
        (size,) = struct.unpack("<i", self.f.read(4))
        raw = AES.new(self.key, AES.MODE_CBC, IV).decrypt(self.f.read(regulate(size)))
        self.desc = json.loads(raw[:size].decode("utf-8"))
        self.base = 16 + 16 + 4 + regulate(size)
        self.files = self.desc["files"]

    def read(self, fd: dict) -> bytes:
        self.f.seek(self.base + fd["offset"])
        data = AES.new(self.key, AES.MODE_CBC, IV).decrypt(self.f.read(regulate(fd["size"])))
        return data[: fd["size"]]


def unpack(path: pathlib.Path, out: pathlib.Path, only: str | None = None) -> int:
    z = BcuZip(path)
    rx = re.compile(only) if only else None
    n = 0
    for fd in z.files:
        p = fd["path"].lstrip("./")
        if rx and not rx.search(p):
            continue
        dst = out / p
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_bytes(z.read(fd))
        n += 1
    return n


def main() -> None:
    a = sys.argv[1:]
    if a[:1] == ["list"]:
        for p in list_packs():
            print(f"{p['name']:28} {p['size'] // 1024:>8} KB")
    elif a[:1] == ["fetch"] and len(a) >= 2:
        fetch(pathlib.Path(a[1]), a[2:] or [f"{i:06d}" for i in range(1, 11)])
    elif a[:1] == ["unpack"] and len(a) >= 3:
        only = a[a.index("--only") + 1] if "--only" in a else None
        print(unpack(pathlib.Path(a[1]), pathlib.Path(a[2]), only), "files")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
