#!/usr/bin/env python3
"""Run the real GUI client (BattleCatsClient.client.lua) against a mocked Roblox
API in Lua 5.1 and click through every screen: title -> lineup -> stage select
-> each chapter -> battles (deploying, worker, cannon, pause, speed) -> results.

    python tests/test_client.py
"""
import base64
import pathlib
import sys

import zstandard
from lupa import lua51

HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE.parent / "src"


def setup(L, M, no_editable=False, check=True):
    """Build ReplicatedStorage / ServerScriptService from src/ and start the client."""
    # Build the ReplicatedStorage tree from src/shared like Rojo does; `require`
    # runs the module source with `script` bound to its instance.
    make_module = L.eval("""
    function(M, cls, name, parent, src, chunkname)
      local inst = M.newInstance(cls)
      inst.Name = name
      inst.Parent = parent
      rawset(inst, "__src", src)
      rawset(inst, "__chunk", chunkname)
      return inst
    end""")
    L.execute("""
    local cache = {}
    function require(mod)
      if cache[mod] ~= nil then return cache[mod] end
      local src = rawget(mod, "__src")
      assert(src, "require on non-module " .. tostring(mod.Name))
      local fn = assert(loadstring(src, rawget(mod, "__chunk")))
      local env = setmetatable({ script = mod }, { __index = _G })
      setfenv(fn, env)
      local r = fn()
      cache[mod] = r
      return r
    end""")

    def build(folder: pathlib.Path, parent):
        for p in sorted(folder.iterdir()):
            if p.is_dir():
                init = p / "init.lua"
                if init.exists():
                    inst = make_module(M, "ModuleScript", p.name, parent, init.read_text("utf-8"), "@" + str(init))
                else:
                    inst = make_module(M, "Folder", p.name, parent, None, None)
                build(p, inst)
            elif p.suffix == ".lua" and p.name != "init.lua":
                make_module(M, "ModuleScript", p.stem, parent, p.read_text("utf-8"), "@" + str(p))

    build(SRC / "shared", M.service("ReplicatedStorage"))

    # host-side codecs for the mocked EncodingService
    host = L.table(
        b64decode=lambda h: base64.b64decode(bytes.fromhex(h)).hex(),
        zstd=lambda h: zstandard.ZstdDecompressor().decompress(bytes.fromhex(h)).hex(),
    )
    M.host = host
    if no_editable:  # simulate a published game without "Allow Mesh / Image APIs"
        M.disableEditable = True

    # Server side: SpriteData modules + the sprite server script, like Studio's ServerScriptService
    sss = M.service("ServerScriptService")
    has_sprites = (SRC / "server" / "SpriteData" / "Index.lua").exists()
    if has_sprites:
        build(SRC / "server", sss)
        server_src = (SRC / "server" / "SpriteServer.server.lua").read_text("utf-8")
        run_script = L.eval("""
        function(M, parent, src)
          local inst = M.newInstance("Script"); inst.Name = "SpriteServer"; inst.Parent = parent
          local fn = assert(loadstring(src, "@SpriteServer"))
          setfenv(fn, setmetatable({ script = inst }, { __index = _G }))
          fn()
        end""")
        run_script(M, sss, server_src)
        if check:
            check_decoder(L, M)

    client = (SRC / "client" / "BattleCatsClient.client.lua").read_text("utf-8")

    L.execute(client)  # runs showTitle()
    return has_sprites


def main() -> int:
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    M = L.execute((HERE / "mock_roblox.lua").read_text("utf-8"))
    L.execute("math.randomseed(7)")

    has_sprites = setup(L, M, "--no-editable" in sys.argv)
    sim = L.execute("""
    return function(...)
    local M = ...
    local log = {}
    local function say(s) log[#log + 1] = s end
    local gui = M.PlayerGui.BattleCats
    local function frames(n, dt)
      for i = 1, n do M.RunService.RenderStepped:Fire(dt or 1/60); M.runTasks(dt or 1/60) end
    end
    local function one(text)
      local b = M.buttons(gui, text)
      assert(#b > 0, "no button with text: " .. text)
      M.click(b[1])
      M.runTasks(0)
    end
    M.runTasks(0)
    say("title buttons: " .. #M.buttons(gui))

    -- lineup editor: search, assign to slots, cycle form, change level
    one("LINEUP")
    local search = M.findAll(gui, function(c) return c.ClassName == "TextBox" end)[1]
    search.Text = "Bahamut"
    local results = M.findAll(gui, function(c) return c.ClassName == "TextButton" and string.find(M.textOf(c), "Bahamut", 1, true) end)
    say("search 'Bahamut' -> " .. #results .. " cats, first: " .. M.textOf(results[1]))
    M.click(results[1])
    search.Text = "PAC-MAN"
    M.click(M.findAll(gui, function(c) return c.ClassName == "TextButton" and M.textOf(c):sub(1, 10) == "PAC-MAN | " end)[1])
    one("Form N >")
    one("+"); one("+")
    -- the Upgrade / Catfruit Evolution screen for the selected slot's cat
    one("Upgrade / Evolve"); frames(5)
    say(string.format("upgrade screen: upgrade=%d evolve=%d back=%d", #M.buttons(gui, "Upgrade"), #M.buttons(gui, "Evolve"), #M.buttons(gui, "Back")))
    M.upgradeScreen = #M.buttons(gui, "Upgrade") > 0 and #M.buttons(gui, "Back") > 0
    one("Upgrade"); frames(3)
    if #M.buttons(gui, "Evolve") > 0 then
      one("Evolve"); frames(5)
      local evo = #M.buttons(gui, "Evolve now") > 0
      say("evolve window open: " .. tostring(evo))
      if evo then one("Close") else frames(200, 1/30) end
    end
    one("Back"); frames(2)
    one("Done")

    one("PLAY")
    local tabs = { "Empire of Cats", "Stories of Legend", "Uncanny Legends", "Zero Legends", "PAC-MAN Collab" }
    for _, t in ipairs(tabs) do
      one(t)
      frames(1)
      local rows = M.buttons(gui, "Base ")
      say(t .. ": stage rows on first map = " .. #rows)
    end

    -- play: PAC-MAN chapter, first stage, at x4 speed
    one("PAC-MAN Collab")
    M.click(M.buttons(gui, "1. Pac-Dots in the Maze | Base")[1]); M.runTasks(0)
    one("x1"); one("x2")  -- -> x4
    local deploys = M.findAll(gui, function(c) return c.ClassName == "TextButton" and string.find(M.textOf(c), "c$") end)
    local t = 0
    for i = 1, 4000 do
      frames(1, 1/30)
      for _, b in ipairs(M.buttons(gui)) do
        local txt = M.textOf(b)
        if txt:find("Worker") or txt == "FIRE!" then M.click(b) end
      end
      -- slot buttons are those inside the bottom bar grid
      for _, b in ipairs(M.buttons(gui)) do
        if b.LayoutOrder and b.LayoutOrder >= 1 and b.Parent and b.Parent.ClassName == "Frame" and b.Parent.Parent and b.Parent.Parent.BackgroundColor3 and #M.buttons(b.Parent) >= 5 then M.click(b) end
      end
      if #M.buttons(gui, "Retry") > 0 then t = i; break end
      if i == 300 then
        local art = #M.findAll(gui, function(c) return c.ClassName == "ImageLabel" and rawget(c, "__props").ImageContent ~= nil end)
        say("mid-battle: image labels showing embedded art = " .. art)
        -- layout check: Roblox draws a 0-width/0-height box as nothing (a UIAspectRatioConstraint can't grow it)
        local function zero(c) local sz = rawget(c, "__props").Size; return sz and ((sz.X.Scale == 0 and sz.X.Offset == 0) or (sz.Y.Scale == 0 and sz.Y.Offset == 0)) end
        local collapsed = M.findAll(gui, function(c)
          if not c:IsA("GuiObject") or not zero(c) then return false end
          for _, ch in ipairs(c:GetChildren()) do if ch.ClassName == "UIAspectRatioConstraint" then return true end end
          return string.match(c.Name or "", "^Unit%d+$") ~= nil
        end)
        local units = M.findAll(gui, function(c) return string.match(c.Name or "", "^Unit%d+$") ~= nil end)
        say("layout: units on field = " .. #units .. ", zero-size (invisible) objects = " .. #collapsed)
        M.collapsed = #collapsed
        one("Pause"); frames(10); one("Resume")
        M.UIS.InputBegan:Fire({ KeyCode = Enum.KeyCode.One }, false)
        M.UIS.InputBegan:Fire({ KeyCode = Enum.KeyCode.Q }, false)
        M.UIS.InputBegan:Fire({ KeyCode = Enum.KeyCode.E }, false)
      end
    end
    local victory = #M.findAll(gui, function(c) return c.ClassName == "TextLabel" and c.Text == "VICTORY!" end) > 0
    say(string.format("battle ended after %d renders, victory=%s, next=%d", t, tostring(victory), #M.buttons(gui, "Next Stage")))
    if #M.buttons(gui, "Next Stage") > 0 then one("Next Stage"); frames(200, 1/30); say("next stage running") end
    one("Pause"); one("Quit")
    say("back on stage select: " .. tostring(#M.buttons(gui, "Lineup (Lv") > 0))

    -- a hard stage, lose it quickly
    one("Uncanny Legends")
    M.click(M.buttons(gui, "Base ")[1]); M.runTasks(0)
    for i = 1, 6000 do frames(1, 1/30); if #M.buttons(gui, "Retry") > 0 then break end end
    local defeat = #M.findAll(gui, function(c) return c.ClassName == "TextLabel" and c.Text == "DEFEAT..." end) > 0
    say("idle on Uncanny Legends -> defeat screen: " .. tostring(defeat))
    one("Retry"); frames(30); one("Pause"); one("Quit"); one("Back")
    say("instances created " .. M.instances .. ", alive " .. M.alive)
    local SA = require(M.service("ReplicatedStorage").BattleCats.SpriteAtlas)
    local withArt = #M.findAll(gui, function(c) return c.ClassName == "ImageLabel" and rawget(c, "__props").ImageContent ~= nil end)
    say("sprites decoded: " .. SA.decoded .. ", editable images: " .. #M.editables .. ", status: " .. SA.status ..
        ", sprite labels on screen now: " .. withArt .. ", warnings: " .. tostring(M.warnings or 0))
    return table.concat(log, "\\n")
    end
    """)
    out = sim(M)
    print(out)
    if "upgrade screen: upgrade=" not in out or not M.upgradeScreen:
        print("FAIL: the Upgrade screen did not open")
        return 1
    if "invisible) objects = 0" not in out:
        print("FAIL: some battle objects have zero size and would be invisible in Roblox")
        return 1
    if has_sprites and "sprites decoded: 0" in out and "--no-editable" not in sys.argv:
        print("FAIL: no sprites were decoded")
        return 1
    return 0


def unpack_text(s: str) -> bytes:
    if s.startswith("~"):
        sys.path.insert(0, str(SRC.parent.parent))
        import bc_roblox_sprites
        return bc_roblox_sprites.unb85(s)
    return base64.b64decode(s)


def py_decode(b64: str):
    raw = zstandard.ZstdDecompressor().decompress(unpack_text(b64))
    w, h, n = raw[0] | raw[1] << 8, raw[2] | raw[3] << 8, raw[4]
    pal = [raw[5 + 4 * i: 9 + 4 * i] for i in range(n + 1)]
    off = 5 + 4 * (n + 1)
    return w, h, b"".join(pal[c] for c in raw[off: off + w * h])


def check_decoder(L, M):
    """SpriteAtlas.decode (Lua) must reproduce the reference decoder byte for byte."""
    folder = SRC / "server" / "SpriteData"
    entry = L.execute((folder / "Cats1.lua").read_text("utf-8"))["c0_1"]
    SA = L.eval("function(M) return require(M.service('ReplicatedStorage').BattleCats.SpriteAtlas) end")(M)
    w, h, px, _, _ = SA.decode(entry.d)
    hexpx = L.globals().buffer.tohex(px)
    rw, rh, ref = py_decode(entry.d)
    assert (w, h) == (rw, rh), ((w, h), (rw, rh))
    assert bytes.fromhex(hexpx) == ref, "Lua decode differs from reference"
    opaque = sum(1 for i in range(3, len(ref), 4) if ref[i] > 0)
    # mirrored copy (used for flipped body parts)
    w2, h2, px2, W2, H2 = SA.decode(entry.d, "x")
    m = bytes.fromhex(L.globals().buffer.tohex(px2))
    assert (W2, H2) == (2 * w, h)
    for y in (0, h // 2, h - 1):
        row = m[y * W2 * 4:(y + 1) * W2 * 4]
        left = [row[i * 4:i * 4 + 4] for i in range(w)]
        right = [row[i * 4:i * 4 + 4] for i in range(w, 2 * w)]
        assert left == right[::-1], "mirrored sheet is not a mirror"
    # model data: Lua unpack of the packed numbers == Python's
    if entry.md:
        model = SA.decodeModel(entry.md)
        assert model.sw == w and model.sh == h, (model.sw, model.sh, w, h)
        assert len(model.a) == 4, len(model.a)
        ref_md = zstandard.ZstdDecompressor().decompress(unpack_text(entry.md)).decode()
        assert len(model.c) == len(ref_md.split(";")[0].split(",")), "model cuts differ"
        print(f"model check: c0_1 {len(model.c) // 6} cuts, {len(model.p) // 13} parts, anims {[model.a[i][1] for i in range(1, 5)]}")
    print(f"decoder check: c0_1 {w}x{h}, {opaque} opaque pixels, Lua == Python")


if __name__ == "__main__":
    sys.exit(main())
