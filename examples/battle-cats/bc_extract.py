#!/usr/bin/env python3
"""Decrypt and unpack The Battle Cats (EN) .list/.pack game-data archives.

Format (verified against 15.7.1, jp.co.ponos.battlecatsen):

  *.list  AES-128-ECB, key = ASCII of md5("pack").hexdigest()[:16]
          ("b484857901742afc"). Plaintext is text:
              <entry count>\n
              <file name>,<offset>,<size>\n   (one per entry)

  *.pack  Concatenated blobs addressed by the matching .list.
          - ImageDataLocal*.pack: stored as plaintext (PNGs / imgcut / mamodel...)
          - everything else: each blob is AES-128-CBC, PKCS#7 padded, with the
            region key/IV below. Each blob is decrypted independently (the
            CBC chain restarts at every entry offset).

Usage:
    pip install pycryptodome
    python bc_extract.py <assets dir> <output dir> [--region en|jp|kr|tw]
"""

from __future__ import annotations

import argparse
import hashlib
import pathlib
import sys

from Crypto.Cipher import AES

LIST_KEY = hashlib.md5(b"pack").hexdigest()[:16].encode()

# Per-region pack keys. "en" verified against 15.7.1; others are the
# community-documented values for the other regional builds.
PACK_KEYS = {
    "en": ("0ad39e4aeaf55aa717feb1825edef521", "d1d7e708091941d90cdf8aa5f30bb0c2"),
    "jp": ("d754868de89d717fa9e7b06da45ae9e3", "40b2131a9f388ad4e5002a98118f6128"),
    "kr": ("bea585eb993216ef4dcb88b625c3df98", "9b13c2121d39f1353a125fed98696649"),
    "tw": ("313d9858a7fb939def1d7d859629087d", "0e3743eb53bf5944d1ae7e10c2e54bdf"),
}


def decrypt_list(data: bytes) -> list[tuple[str, int, int]]:
    text = AES.new(LIST_KEY, AES.MODE_ECB).decrypt(data)
    text = unpad(text).decode("utf-8")
    lines = text.splitlines()
    count = int(lines[0])
    entries = []
    for line in lines[1 : count + 1]:
        name, off, size = line.rsplit(",", 2)
        entries.append((name, int(off), int(size)))
    return entries


def unpad(data: bytes) -> bytes:
    if not data:
        return data
    n = data[-1]
    if 1 <= n <= 16 and data[-n:] == bytes([n]) * n:
        return data[:-n]
    return data


def is_plain_pack(pack_name: str) -> bool:
    return pack_name.lower().startswith("imagedatalocal")


def extract_pack(pack: pathlib.Path, out_root: pathlib.Path, region: str) -> int:
    lst = pack.with_suffix(".list")
    if not lst.exists():
        print(f"  ! no .list for {pack.name}, skipping", file=sys.stderr)
        return 0
    entries = decrypt_list(lst.read_bytes())
    blob = pack.read_bytes()
    key, iv = (bytes.fromhex(x) for x in PACK_KEYS[region])
    plain = is_plain_pack(pack.stem)
    out_dir = out_root / pack.stem
    out_dir.mkdir(parents=True, exist_ok=True)
    for name, off, size in entries:
        chunk = blob[off : off + size]
        if not plain:
            chunk = unpad(AES.new(key, AES.MODE_CBC, iv).decrypt(chunk))
        (out_dir / name).write_bytes(chunk)
    return len(entries)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("assets", type=pathlib.Path)
    ap.add_argument("out", type=pathlib.Path)
    ap.add_argument("--region", default="en", choices=sorted(PACK_KEYS))
    args = ap.parse_args()

    total = 0
    for pack in sorted(args.assets.glob("*.pack")):
        n = extract_pack(pack, args.out, args.region)
        print(f"{pack.name:32} {n:6d} files")
        total += n
    print(f"total: {total} files -> {args.out}")


if __name__ == "__main__":
    main()
