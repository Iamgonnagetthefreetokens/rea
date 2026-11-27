#!/usr/bin/env python3
"""Run the real GUI client (BattleCatsClient.client.lua) against a mocked Roblox
API in Lua 5.1 and click through every screen: title -> lineup -> stage select
-> each chapter -> battles (deploying, worker, cannon, pause, speed) -> results.

    python tests/test_client.py
"""
import pathlib
import sys

from lupa import lua51

HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE.parent / "src"


def main() -> int:
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    M = L.execute((HERE / "mock_roblox.lua").read_text("utf-8"))
    L.execute("math.randomseed(7)")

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
    client = (SRC / "client" / "BattleCatsClient.client.lua").read_text("utf-8")

    L.execute(client)  # runs showTitle()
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
    return table.concat(log, "\\n")
    end
    """)
    print(sim(M))
    return 0


if __name__ == "__main__":
    sys.exit(main())
