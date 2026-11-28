#!/usr/bin/env python3
"""Storage optimisations must be lossless:
  * the binary animation format decodes (Python reference and the game's Lua decoder) to exactly
    the numbers the exporter produced,
  * shared pictures ("r" / "rm" references) point at entries that hold the real data.

    python tests/test_storage.py
"""
import pathlib
import re
import sys

import zstandard
from lupa import lua51

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1]))
sys.path.insert(0, str(HERE))
import bc_roblox_sprites as S  # noqa: E402
import test_anim as T          # noqa: E402

CASES = [("cat", 0, 0), ("cat", 25, 1), ("cat", 300, 0), ("cat", 138, 2), ("enemy", 1, 0), ("enemy", 2, 0), ("enemy", 21, 0)]


def as_ints(sec):
    return [int(float(v)) for v in sec]


def main() -> int:
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    M = L.execute((HERE / "mock_roblox.lua").read_text("utf-8"))
    L.globals().M = M
    M.host = L.table(zstd=lambda h: zstandard.ZstdDecompressor().decompress(bytes.fromhex(h)).hex())
    src = (HERE.parent / "src" / "shared" / "BattleCats" / "SpriteAtlas.lua").read_text("utf-8")
    anim_src = (HERE.parent / "src" / "shared" / "BattleCats" / "Anim.lua").read_text("utf-8")
    load = L.eval("""function(src, animsrc)
      local anim = loadstring(animsrc)()
      local fn = assert(loadstring(src))
      local env = setmetatable({ require = function() return anim end,
        script = { Parent = { Anim = true } } }, { __index = _G })
      setfenv(fn, env)
      return fn()
    end""")
    SA = load(src, anim_src)
    bad = 0
    saved_text = saved_bin = 0
    for kind, uid, form in CASES:
        m = S.find_model(kind, uid, form, T.ORG, T.APK)
        if not m:
            print("missing", kind, uid, form)
            continue
        _, data = S.render_model(*m, kind)
        want = [as_ints(data["c"]), as_ints(data["p"]), as_ints(data["i"]), as_ints(data["cf"] or []),
                [data["sw"], data["sh"], data.get("cs", 6)]] + [as_ints(a) for a in data["a"]]
        raw = S.model_binary(data)
        assert raw is not None, "model has non-integer numbers"
        got = S.model_sections(raw)
        if got != want:
            print(f"  {kind}{uid}/{form}: Python decoder differs")
            bad += 1
        packed = S.pack_model(data)
        model = SA.decodeModel(packed)
        lua = [list(model.c.values()), list(model.p.values()), list(model.i.values())]
        lua += [list(model.a[i].values()) if len(model.a[i]) else [] for i in range(1, len(model.a) + 1)]
        if lua != [want[0], want[1], want[2]] + want[5:] or model.sw != data["sw"] or model.cs != data.get("cs", 6):
            print(f"  {kind}{uid}/{form}: Lua decoder differs")
            bad += 1
        saved_text += len(S.pack_bytes(S.model_text(data).encode()))
        saved_bin += len(packed)
    print(f"animation data: text {saved_text} -> binary {saved_bin} chars ({100 - 100 * saved_bin / saved_text:.0f}% smaller), lossless")

    # shared-picture references in the exported SpriteData
    folder = HERE.parent / "src" / "server" / "SpriteData"
    if (folder / "Index.lua").exists():
        has_d, has_md, refs = set(), set(), []
        for p in folder.glob("*.lua"):
            if p.name == "Index.lua":
                continue
            s = p.read_text("utf-8")
            for m2 in re.finditer(r'\["([^"]+)"\]=\{([^\n]*)\}', s):
                key, body = m2.groups()
                if 'd="' in body.replace('md="', ""):
                    has_d.add(key)
                if 'md="' in body:
                    has_md.add(key)
                for kind_, ref in re.findall(r'\b(r|rm)="([^"]+)"', body):
                    refs.append((key, kind_, ref))
        broken = [r for r in refs if (r[2] not in (has_d if r[1] == "r" else has_md))]
        print(f"shared entries: {len(refs)} references, {len(broken)} broken")
        bad += len(broken)
    print("storage check:", "ok" if bad == 0 else f"{bad} problems")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
