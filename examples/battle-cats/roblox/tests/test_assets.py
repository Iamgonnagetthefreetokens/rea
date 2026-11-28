"""Every form of every cat must have its animated model (cID_F) and deploy icon (iID_F) in SpriteData.

Run after bc_roblox_sprites.py. Usage: python tests/test_assets.py
"""
import pathlib
import re
import sys

from lupa import lua51

HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE.parent / "src"


def main() -> int:
    index_file = SRC / "server" / "SpriteData" / "Index.lua"
    if not index_file.exists():
        print("SKIP: no SpriteData (run bc_roblox_sprites.py first)")
        return 0
    keys = set(re.findall(r'\["([^"]+)"\]\s*=', index_file.read_text("utf-8")))
    L = lua51.LuaRuntime()
    cats = {}
    for p in sorted((SRC / "shared" / "BattleCats" / "Data" / "Cats").glob("Part*.lua")):
        for k, v in L.execute(p.read_text("utf-8")).items():
            cats[int(k)] = v
    missing_model, missing_icon, forms = [], [], 0
    for cid, cat in sorted(cats.items()):
        for f in range(1, len(cat["f"]) + 1):
            forms += 1
            if f"c{cid}_{f}" not in keys:
                missing_model.append(f"{cid}/{f} {cat['n'][f]}")
            if f"i{cid}_{f}" not in keys:
                missing_icon.append(f"{cid}/{f} {cat['n'][f]}")
    print(f"{len(cats)} cats, {forms} forms: {len(missing_model)} without a model, {len(missing_icon)} without an icon")
    for what, lst in (("no model", missing_model), ("no icon", missing_icon)):
        if lst:
            print(f"  {what}: " + ", ".join(lst[:30]) + (" ..." if len(lst) > 30 else ""))
    ok = not missing_model and not missing_icon
    print("assets:", "ok" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
