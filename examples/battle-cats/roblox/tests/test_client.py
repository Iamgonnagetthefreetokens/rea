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
    # the account profile service (v8) and the Cat vs Cat multiplayer server
    if sss.FindFirstChild(sss, "BattleCatsProfiles") is None:
        prof = SRC / "server" / "BattleCatsProfiles.lua"
        make_module(M, "ModuleScript", "BattleCatsProfiles", sss, prof.read_text("utf-8"), "@" + str(prof))
    ps_src = (SRC / "server" / "ProfileServer.server.lua").read_text("utf-8")
    # the test clicks through screens in zero wall time: lift the per-second request limit
    L.eval("function(M) require(M.service('ServerScriptService').BattleCatsProfiles).MAX_CALLS_PER_SECOND = 1e9 end")(M)
    L.eval("""function(M, parent, src)
      local inst = M.newInstance("Script"); inst.Name = "ProfileServer"; inst.Parent = parent
      local fn = assert(loadstring(src, "@ProfileServer"))
      setfenv(fn, setmetatable({ script = inst }, { __index = _G }))
      fn()
    end""")(M, sss, ps_src)
    vs_src = (SRC / "server" / "VersusServer.server.lua").read_text("utf-8")
    L.eval("""function(M, parent, src)
      local inst = M.newInstance("Script"); inst.Name = "VersusServer"; inst.Parent = parent
      local fn = assert(loadstring(src, "@VersusServer"))
      setfenv(fn, setmetatable({ script = inst }, { __index = _G }))
      fn()
    end""")(M, sss, vs_src)

    client = (SRC / "client" / "BattleCatsClient.client.lua").read_text("utf-8")

    L.execute(client)  # runs showTitle()
    return has_sprites


def main() -> int:
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    M = L.execute((HERE / "mock_roblox.lua").read_text("utf-8"))
    L.execute("math.randomseed(7)")

    has_sprites = setup(L, M, "--no-editable" in sys.argv)
    M.verbose = "-v" in sys.argv
    sim = L.execute("""
    return function(...)
    local M = ...
    local log = {}
    local function say(s) log[#log + 1] = s; if M.verbose then print(string.format("[%6.1f] ", os.clock()) .. s) end end
    if os.getenv("TC_WATCHDOG") then
      local limit, t0 = tonumber(os.getenv("TC_WATCHDOG")), os.time()
      debug.sethook(function()
        if os.time() - t0 > limit then debug.sethook(); error(debug.traceback("WATCHDOG: still running after " .. limit .. " s"), 2) end
      end, "", 1000000)
    end
    local gui = M.PlayerGui.BattleCats
    local function frames(n, dt)
      for i = 1, n do M.RunService.RenderStepped:Fire(dt or 1/60); M.runTasks(dt or 1/60) end
    end
    local function one(text)
      -- an exact label first (so "Back" doesn't hit a deploy button like "Power Backhoe Cat"), else a partial match
      local b = M.findAll(gui, function(c) return c.ClassName == "TextButton" and M.textOf(c) == text end)
      if #b == 0 then b = M.buttons(gui, text) end
      if #b == 0 then
        local all = {}
        for _, x in ipairs(M.buttons(gui)) do all[#all + 1] = M.textOf(x) end
        error("no button with text: " .. text .. "; buttons: " .. table.concat(all, " | "):sub(1, 400))
      end
      M.click(b[1])
      M.runTasks(0)
      -- v9: spending / quitting asks first - say yes
      local yes = M.findAll(gui, function(c) return c.Name == "ConfirmYes" end)
      if #yes > 0 then M.click(yes[1]); M.runTasks(0) end
    end
    M.runTasks(0)
    say("title buttons: " .. #M.buttons(gui))

    -- lineup editor (v11: your saved active team - only cats you own): search, assign, cycle form, combos
    one("LINEUP")
    local search = M.findAll(gui, function(c) return c.ClassName == "TextBox" end)[1]
    search.Text = "Bahamut"
    local unowned = #M.findAll(gui, function(c) return c.ClassName == "TextButton" and string.find(M.textOf(c), "Bahamut", 1, true) end)
    search.Text = "Tank"
    local results = M.findAll(gui, function(c) return c.ClassName == "TextButton" and string.find(M.textOf(c), "Tank Cat", 1, true) and string.find(M.textOf(c), "HP", 1, true) end)
    say("team editor: 'Bahamut' (not owned) -> " .. unowned .. " cats, 'Tank' -> " .. #results)
    M.teamOwnedOnly = unowned == 0 and #results >= 1
    M.click(results[1])
    one("Form N >")
    one("Combos"); frames(1)
    local comboRows = #M.findAll(gui, function(c) return c.ClassName == "TextLabel" and c.Text and string.find(c.Text, "Cat Combos:", 1, true) end)
    say("combos window: " .. comboRows)
    M.combosWindow = comboRows == 1
    one("Close")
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
      local rows = M.buttons(gui, " XP +")
      say(t .. ": stage rows on first map = " .. #rows)
    end

    -- play: PAC-MAN chapter, first stage, at x4 speed
    one("PAC-MAN Collab")
    M.click(M.buttons(gui, "1. Pac-Dots in the Maze | ")[1]); M.runTasks(0)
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
    say("back on stage select: " .. tostring(#M.buttons(gui, "Team: ") > 0))

    -- a hard stage, lose it quickly
    one("Uncanny Legends")
    M.click(M.buttons(gui, " XP +")[1]); M.runTasks(0)
    for i = 1, 6000 do frames(1, 1/30); if #M.buttons(gui, "Retry") > 0 then break end end
    local defeat = #M.findAll(gui, function(c) return c.ClassName == "TextLabel" and c.Text == "DEFEAT..." end) > 0
    say("idle on Uncanny Legends -> defeat screen: " .. tostring(defeat))
    -- v10: a defeat points the way forward
    M.defeatTips = #M.buttons(gui, "Team Tips") > 0 and #M.buttons(gui, "Power Up") > 0
      and #M.findAll(gui, function(c) return c.Name == "DefeatTip" and c.Text ~= "" end) > 0
    say("defeat tips: " .. tostring(M.defeatTips))
    one("Retry"); frames(30); one("Pause"); one("Quit"); one("Back")

    -- ROGUELIKE: start a run, fight the first wave, buy a Gacha Ball and roll the capsule machine
    local function play(maxFrames, doneText)
      for i = 1, maxFrames do
        frames(1, 1/30)
        for _, b in ipairs(M.buttons(gui)) do
          local txt = M.textOf(b)
          if txt:find("Worker") or txt == "FIRE!" then M.click(b) end
          if b.LayoutOrder and b.LayoutOrder >= 1 and b.Parent and b.Parent.ClassName == "Frame" and b.Parent.Parent and b.Parent.Parent.BackgroundColor3 and #M.buttons(b.Parent) >= 5 then M.click(b) end
        end
        for _, t in ipairs(doneText) do if #M.buttons(gui, t) > 0 then return t, i end end
      end
      return nil, maxFrames
    end
    local function hasText(t) return #M.findAll(gui, function(c) return c.ClassName == "TextLabel" and c.Text and string.find(c.Text, t, 1, true) end) > 0 end
    -- (start the run with 2 Gacha Balls so the capsule machine can be tested right away)
    local R = require(M.service("ReplicatedStorage").BattleCats.Roguelike)
    local newRun = R.new
    R.new = function(...) local r = newRun(...); r.balls = 2; return r end
    one("ROGUELIKE"); one("Start Run")
    R.new = newRun
    say("roguelike hub: next wave=" .. #M.buttons(gui, "Next Wave") .. " gacha=" .. #M.buttons(gui, "Gacha (") .. " lineup=" .. #M.buttons(gui, "Lineup / Upgrade"))
    one("Next Wave")
    local got, n = play(6000, { "Continue", "New Run" })
    say("roguelike wave 1: " .. tostring(got) .. " after " .. n .. " renders, cleared text: " .. tostring(hasText("Wave 1 cleared")))
    M.rogueWave = (got == "Continue") and hasText("Wave 1 cleared")
    if got then one(got) end
    one("Lineup / Upgrade"); frames(3)
    say("roguelike lineup shows only owned cats: " .. tostring(#M.findAll(gui, function(c) return c.ClassName == "TextButton" and string.find(M.textOf(c), "Bahamut", 1, true) end) == 0))
    one("Done")
    one("Gacha ("); frames(2)
    say("gacha banners: " .. #M.findAll(gui, function(c) return c.ClassName == "TextButton" and c.LayoutOrder and c.LayoutOrder >= 1 and c.LayoutOrder <= 3 and c.Size.Y.Scale > 0.3 end))
    one("Buy Ball"); say("buy ball with too little Cat Food: " .. tostring(hasText("Not enough Cat Food"))); one("Roll (1 Gacha Ball)")
    frames(600, 1/30)
    local rolled = M.findAll(gui, function(c) return c.Name == "GachaResult" and c.Text ~= "" end)
    local machine = rolled[1] and rolled[1].Text or "-"
    say("capsule roll result: " .. machine)
    M.gachaRoll = #rolled > 0 and not machine:find("No Gacha")
    one("Back"); one("Back")

    collectgarbage("collect")
    -- CAT VS CAT against the computer (Lv 5)
    one("CAT VS CAT")
    say("cat vs cat menu: find=" .. #M.buttons(gui, "Find Opponent") .. " ai levels=" .. #M.buttons(gui, "Lv "))
    one("Lv 5")
    got, n = play(30 * 60 * 6, { "Play Again" })
    say("vs computer: ended=" .. tostring(got) .. " after " .. n .. " renders, " .. (hasText("You win!") and "win" or (hasText("Draw") and "draw" or "lose")))
    M.vsAI = got == "Play Again"
    one("Back")

    collectgarbage("collect")
    -- CAT VS CAT online: the real VersusServer with a second (scripted) player
    local Players = M.service("Players")
    local p2 = M.newInstance("Player"); p2.Name = "Rival"; p2.Parent = Players
    rawget(p2, "__props").DisplayName = "Rival"
    rawget(p2, "__props").UserId = 2002
    rawset(p2, "__inbox", {})
    local remote = M.service("ReplicatedStorage"):FindFirstChild("BattleCatsVersus")
    remote.OnServerEvent:Fire(p2, "queue", { { 0, 1, 10 }, { 1, 1, 10 }, { 2, 1, 10 } })
    local hb = M.RunService.Heartbeat
    one("Find Opponent"); M.runTasks(0); M.runTasks(0)
    local started = false
    for _, m in ipairs(rawget(p2, "__inbox")) do if m[1] == "start" then started = true end end
    say("online match started for both players: " .. tostring(started))
    remote.OnServerEvent:Fire(p2, "ready")
    local deploys2 = 0
    local endMsg
    for i = 1, 30 * 60 * 6 do
      hb:Fire(1/30)
      frames(1, 1/30)
      if i % 45 == 0 then remote.OnServerEvent:Fire(p2, "input", "deploy", (i / 45) % 3 + 1); deploys2 = deploys2 + 1 end
      -- this player presses its buttons too (they go to the server)
      if i % 30 == 0 then
        for _, b in ipairs(M.buttons(gui)) do
          if b.LayoutOrder and b.LayoutOrder >= 1 and b.Parent and b.Parent.ClassName == "Frame" and b.Parent.Parent and b.Parent.Parent.BackgroundColor3 and #M.buttons(b.Parent) >= 5 then M.click(b) end
        end
      end
      for _, m in ipairs(rawget(p2, "__inbox")) do if m[1] == "end" then endMsg = m end end
      rawset(p2, "__inbox", {})
      if #M.buttons(gui, "Play Again") > 0 then break end
    end
    local onlineWin = hasText("You win!") and "win" or (hasText("Draw") and "draw" or "lose")
    say("online match: client result=" .. onlineWin .. ", rival got end=" .. tostring(endMsg and endMsg[2]) .. " (" .. tostring(endMsg and endMsg[3]) .. ")")
    M.online = started and endMsg ~= nil and #M.buttons(gui, "Play Again") > 0 and ((onlineWin == "win") == (endMsg[2] == "lose"))
    one("Back"); one("Back")

    collectgarbage("collect")
    -- CAT VS CAT game modes vs the computer: Gacha Battle (10 capsule rolls each, shown, then FIGHT!)
    one("CAT VS CAT"); one("Gacha Battle")
    say("mode description shown: " .. tostring(hasText("Both players roll")))
    one("Lv 1"); M.runTasks(0)
    local cards = M.findAll(gui, function(c) return c.ClassName == "Frame" and c.LayoutOrder and c.LayoutOrder >= 1 and c.Visible ~= false and #c:GetChildren() >= 3 end)
    say("gacha battle reveal: " .. #cards .. " capsule cards, fight button=" .. #M.buttons(gui, "FIGHT!"))
    local revealOk = #cards >= 20 and #M.buttons(gui, "FIGHT!") == 1
    one("FIGHT!"); M.runTasks(0)
    frames(300, 1/30)
    local gachaBattle = #M.buttons(gui, "Pause") > 0
    one("Pause"); one("Quit")
    collectgarbage("collect")
    -- Roulette vs the computer, played to the end (slots spin into new cats)
    one("Roulette"); one("Lv 1"); M.runTasks(0)
    local firstNames = {}
    for _, l in ipairs(M.findAll(gui, function(c) return c.ClassName == "TextLabel" and c.Parent and c.Parent.ClassName == "TextButton" and c.Parent.LayoutOrder and c.Parent.LayoutOrder >= 1 end)) do firstNames[#firstNames + 1] = l.Text end
    got, n = play(30 * 60 * 6, { "Play Again" })
    say("roulette vs computer: ended=" .. tostring(got) .. " after " .. n .. " renders")
    M.vsModes = revealOk and gachaBattle and got == "Play Again"
    one("Back")

    -- online with a game mode: both pick Gacha Battle -> both rolls shown -> the match starts
    rawset(p2, "__inbox", {})
    remote.OnServerEvent:Fire(p2, "queue", { { 0, 1, 10 } }, "gacha")
    one("Gacha Battle"); one("Find Opponent"); M.runTasks(0); M.runTasks(0)
    local startMsg
    for _, m in ipairs(rawget(p2, "__inbox")) do if m[1] == "start" then startMsg = m end end
    remote.OnServerEvent:Fire(p2, "ready")
    for i = 1, 400 do hb:Fire(1/30); frames(1, 1/30) end
    local inBattle = #M.buttons(gui, "Pause") > 0
    remote.OnServerEvent:Fire(p2, "leave")
    for i = 1, 120 do hb:Fire(1/30); frames(1, 1/30); if #M.buttons(gui, "Play Again") > 0 then break end end
    local info = startMsg and startMsg[2]
    say(string.format("online gacha battle: mode=%s pulls=%s banner=%s, battle started=%s, rival left -> %s",
      tostring(info and info.mode), tostring(info and info.pulls and #info.pulls.cat), tostring(info and info.banner),
      tostring(inBattle), hasText("You win!") and "win" or "?"))
    M.onlineMode = info ~= nil and info.mode == "gacha" and info.pulls ~= nil and #info.pulls.cat == 10 and inBattle and hasText("You win!")
    one("Back"); one("Classic"); one("Back")

    collectgarbage("collect")
    -- SANDBOX: spawn a Bahamut on the enemy side and 3 Doges on yours, flip the switches
    one("SANDBOX"); one("Start Sandbox"); M.runTasks(0); frames(5, 1/30)
    local function rows() return M.findAll(gui, function(c) return c.Name == "SandboxRow" end) end
    local catRows = #rows()
    local box = M.findAll(gui, function(c) return c.ClassName == "TextBox" end)[1]
    box.Text = "bahamut"; frames(1)
    local r = rows()
    say("sandbox: " .. catRows .. " cat rows, search 'bahamut' -> " .. #r .. " (" .. (r[1] and M.textOf(r[1]) or "-") .. ")")
    M.click(r[1]); one("Lv +10"); one("Form 1/"); one("SPAWN"); M.runTasks(0)
    one("Enemies"); box.Text = "doge"; frames(1)
    r = rows()
    M.click(r[1]); one("For: Enemy side"); one("Strength 100%"); one("Amount: 1"); one("SPAWN"); M.runTasks(0)
    frames(20, 1/30)
    local units = #M.findAll(gui, function(c) return string.match(c.Name or "", "^Unit%d+$") ~= nil end)
    one("Free Money: ON"); one("Unbreakable Bases: off"); one("Instant Recharge: off"); one("Enemy AI: off")
    frames(300, 1/30)
    local switches = #M.buttons(gui, "Free Money: off") + #M.buttons(gui, "Unbreakable Bases: ON") + #M.buttons(gui, "Enemy AI: Lv 1")
    one("Clear Enemies"); one("Clear Cats"); one("Heal Bases"); one("Fill Cannon"); frames(90, 1/30)
    local left = #M.findAll(gui, function(c) return string.match(c.Name or "", "^Unit%d+$") ~= nil end)
    one("Hide Sandbox"); one("Show Sandbox")
    say(string.format("sandbox: %d units after spawning, switches flipped %d/3, %d units left after Clear (AI may have sent more)", units, switches, left))
    M.sandbox = catRows > 20 and #r > 0 and units >= 4 and switches == 3
    one("Pause"); one("Quit"); one("Back")

    collectgarbage("collect")
    -- BOSS RUSH (Easy): the story's bosses one after another
    one("BOSS RUSH"); one("Easy  -  6 bosses"); M.runTasks(0)
    got, n = play(30 * 60 * 8, { "Try Again" })
    local banner = M.findAll(gui, function(c) return c.Name == "BossBanner" end)[1]
    say("boss rush: ended=" .. tostring(got) .. " after " .. n .. " renders, " ..
      (hasText("All 6 bosses defeated") and "all bosses beaten" or "lost") .. ", last banner: " .. tostring(banner and banner.Text))
    M.bossRush = got == "Try Again"
    one("Back"); one("Back")

    collectgarbage("collect")
    -- (v7) catch every new battle so the endless / daily tests can end one early
    local BattleMod = require(M.service("ReplicatedStorage").BattleCats.Battle)
    local origNew = BattleMod.new
    BattleMod.new = function(...) local bt = origNew(...); M.lastBattle = bt; return bt end
    local function forceEnd(r)
      local bt = M.lastBattle
      if bt and not bt.result then bt.result = r; bt:emit("result", r) end
    end
    local function guideRows() return M.findAll(gui, function(c) return type(c.Name) == "string" and c.Name:sub(1, 8) == "GuideCat" end) end

    collectgarbage("collect")
    -- CAT GUIDE: search, open a cat, flip its forms, filter by rarity, put it in the lineup
    one("CAT GUIDE"); frames(2)
    local allRows = #guideRows()
    local gbox = M.findAll(gui, function(c) return c.ClassName == "TextBox" end)[1]
    gbox.Text = "bahamut"; frames(1)
    local rows = guideRows()
    if rows[1] then M.click(rows[1]); M.runTasks(0) end
    frames(3)
    local tabs = #M.buttons(gui, " form")
    local hadAbilities = hasText("Immune") or hasText("Strong") or hasText("No special abilities") or hasText("Long distance") or hasText("Critical")
    one("Evolved form"); frames(2)
    local evolvedName = hasText("Crazed Bahamut") or hasText("Awakened Bahamut")
    gbox.Text = ""; frames(1)
    one("Uber Rare"); frames(1)
    local ubers = #guideRows()
    one("Put in Lineup slot"); frames(1)
    say("cat guide: " .. allRows .. " rows, 'bahamut' -> " .. #rows .. ", form tabs " .. tabs .. ", evolved name shown " .. tostring(evolvedName) ..
      ", abilities " .. tostring(hadAbilities) .. ", uber filter -> " .. ubers .. " rows")
    M.guide = #rows >= 1 and tabs >= 3 and evolvedName and allRows > 700 and ubers > 100 and ubers < allRows
    one("Back")

    collectgarbage("collect")
    -- ENDLESS SURVIVAL: survive a few waves, then lose on purpose to see the result screen
    one("ENDLESS"); one("Start Endless"); M.runTasks(0)
    got, n = play(30 * 60 * 3, { "Play Again" })
    local eb = M.findAll(gui, function(c) return c.Name == "EndlessBanner" end)[1]
    local bannerText = tostring(eb and eb.Text)
    if not got then forceEnd("lose"); got, n = play(300, { "Play Again" }) end
    say("endless: ended=" .. tostring(got) .. ", banner before the end: " .. bannerText .. ", result says survived: " .. tostring(hasText("Survived")))
    M.endless = got == "Play Again" and hasText("Survived") and (bannerText:find("Wave") ~= nil)
    one("Back"); one("Back")

    collectgarbage("collect")
    -- DAILY CHALLENGE: today's stage with its twist; claim the reward
    one("DAILY CHALLENGE")
    local twist = M.findAll(gui, function(c) return c.ClassName == "TextLabel" and c.Text and c.Text:sub(1, 7) == "Twist: " end)[1]
    one("Start Challenge"); M.runTasks(0)
    got, n = play(30 * 60 * 4, { "Try Again" })
    if not got then forceEnd("win"); got, n = play(300, { "Try Again" }) end
    local claimed = hasText("Daily Challenge complete") or hasText("So close")
    say("daily: " .. tostring(twist and twist.Text) .. ", ended=" .. tostring(got) .. " after " .. n .. " renders, result text " .. tostring(claimed))
    one("Back")
    local doneNote = hasText("Done for today") or #M.buttons(gui, "Start Challenge") > 0
    M.daily = twist ~= nil and got == "Try Again" and claimed and doneNote
    one("Back")

    collectgarbage("collect")
    -- (v8) the account: rewards from the modes above, GACHA, MY CATS & TEAMS, RAIDS
    local RS = M.service("ReplicatedStorage")
    local Cats = require(RS.BattleCats.Data.Cats)
    local remote = RS:FindFirstChild("BattleCatsProfile")
    -- read the profile on the server side (the remote has a per-second rate limit, and the test clicks in zero time)
    local Profiles = require(M.service("ServerScriptService").BattleCatsProfiles)
    local lp = M.service("Players").LocalPlayer
    local function prof() return Profiles.get(lp) end
    local function countCats() local n = 0; for _ in pairs(prof().cats) do n = n + 1 end; return n end
    local p0 = prof()
    local claimedKinds = {}
    for k in pairs(p0.claims) do claimedKinds[#claimedKinds + 1] = k end
    table.sort(claimedKinds)
    say("account after the other modes: Cat Food " .. p0.food .. ", XP " .. p0.xp .. ", rewards from: " .. table.concat(claimedKinds, ", ") .. ", daily day " .. tostring(p0.daily))
    M.rewards = #claimedKinds >= 3 and p0.food > 1500
    local food0, owned0 = p0.food, countCats()
    one("GACHA"); frames(2)
    local wallet0 = (M.findAll(gui, function(c) return c.Name == "Wallet" end)[1] or {}).Text
    one("Roll x11")
    -- the capsule machine animation plays first (longer with the real art), then the results window opens
    for i = 1, 900 do frames(1, 1/30); if #M.buttons(gui, "OK") > 0 then break end end
    local gotResults = #M.buttons(gui, "OK") > 0 and #M.findAll(gui, function(c) return c.ClassName == "TextLabel" and string.find(c.Text or "", "You got", 1, true) end) > 0
    local owned1 = countCats()
    say("gacha: wallet '" .. tostring(wallet0) .. "', 11-roll results shown " .. tostring(gotResults) .. ", cats " .. owned0 .. " -> " .. owned1 .. ", Cat Food " .. food0 .. " -> " .. prof().food)
    M.gacha8 = gotResults and owned1 > owned0 and prof().food < food0 and prof().stats.pulls == 11
    one("OK"); frames(1)
    one("Back")

    -- put a pulled cat in the team (only owned cats are offered), star it up, level it up
    local newId
    for k in pairs(prof().cats) do local id = tonumber(k); if id > 8 and (not newId or id < newId) then newId = id end end
    one("MY CATS & TEAMS"); frames(2)
    local tp = M.findAll(gui, function(c) return c.Name == "TeamPower" end)[1]
    local power0 = tp and tp.Text
    one("Edit Team"); frames(2)
    local box = M.findAll(gui, function(c) return c.ClassName == "TextBox" end)[1]
    local offered = M.findAll(gui, function(c) return c.ClassName == "TextButton" and string.find(M.textOf(c), "Bahamut", 1, true) end)
    box.Text = Cats[newId].n[1]; frames(1)
    local pick = M.findAll(gui, function(c) return c.ClassName == "TextButton" and M.textOf(c):sub(1, #Cats[newId].n[1] + 3) == Cats[newId].n[1] .. " | " end)[1]
      or M.findAll(gui, function(c) return c.ClassName == "TextButton" and string.find(M.textOf(c), Cats[newId].n[1], 1, true) end)[1]
    if pick then M.click(pick); M.runTasks(0) end
    one("Done"); frames(2)
    local inTeam = false
    for _, e in ipairs(prof().teams[prof().team].slots) do if e[1] == newId then inTeam = true end end
    local lv0 = prof().cats[tostring(newId)].lv
    one(Cats[newId].n[1]); frames(1)
    one("Star Up"); frames(1)
    local note = M.findAll(gui, function(c) return c.Name == "TeamNote" end)[1]
    one("Upgrade / Evolve"); frames(5)
    one("Upgrade"); frames(3)
    local lv1 = prof().cats[tostring(newId)].lv
    one("Back"); frames(2)
    say("teams: power '" .. tostring(power0) .. "', Bahamut offered (not owned) " .. #offered .. ", " .. Cats[newId].n[1] .. " put in team " .. tostring(inTeam) ..
      ", star note '" .. tostring(note and note.Text) .. "', level " .. lv0 .. " -> " .. lv1 .. " (server)")
    M.teams8 = power0 ~= nil and #offered == 0 and inTeam and note ~= nil and note.Text ~= "" and lv1 == lv0 + 1
    one("Back")

    -- RAIDS: this week's boss on Normal with the team, then a locked tier
    one("RAIDS"); frames(2)
    local bossLabel = M.findAll(gui, function(c) return c.Name == "RaidBoss" end)[1]
    one("Normal"); M.runTasks(0)
    got, n = play(30 * 60 * 3, { "Try Again" })
    local rbanner = M.findAll(gui, function(c) return c.Name == "RaidBanner" end)[1]
    local rtext = tostring(rbanner and rbanner.Text)
    if not got then forceEnd("lose"); got, n = play(300, { "Try Again" }) end
    local medalText = hasText("medal")
    say("raid: " .. tostring(bossLabel and bossLabel.Text) .. ", ended=" .. tostring(got) .. " after " .. n .. " renders, banner '" .. rtext ..
      "', medal text " .. tostring(medalText) .. ", raids played " .. tostring(prof().stats.raids))
    M.raid8 = bossLabel ~= nil and got == "Try Again" and medalText and rtext:find("HP") ~= nil and (prof().stats.raids or 0) >= 1
    one("Back"); frames(1)
    one("Mythic"); frames(1)
    local rs = M.findAll(gui, function(c) return c.Name == "RaidStatus" end)[1]
    say("locked raid tier: " .. tostring(rs and rs.Text))
    M.raidLock = rs ~= nil and rs.Text:find("needs") ~= nil
    one("Back")

    collectgarbage("collect")
    -- (v10) POWER UP: Cat Base Lv 2 (the server checks it); the next story battle has the bigger base
    local Prog = require(RS.BattleCats.Progression)
    local function named(n) return M.findAll(gui, function(c) return c.Name == n end)[1] end
    one("POWER UP"); frames(2)
    local hp0, lvB0, xpB0 = Prog.power(prof()).catBaseHp, Prog.powerLevel(prof(), "base"), prof().xp
    M.click(named("PowerUp_base")); M.runTasks(0); frames(2)
    local hp1 = Prog.power(prof()).catBaseHp
    local baseText = tostring((named("BaseHp") or {}).Text)
    say("power up: Cat Base Lv " .. lvB0 .. " -> " .. Prog.powerLevel(prof(), "base") .. ", base " .. hp0 .. " -> " .. hp1 .. " HP, XP " .. xpB0 .. " -> " .. prof().xp .. ", label '" .. baseText .. "'")
    one("Back"); frames(1)
    one("PLAY"); one("Empire of Cats"); frames(2)
    M.click(M.buttons(gui, " XP +")[1]); M.runTasks(0); frames(5)
    local bmax = M.lastBattle and M.lastBattle.catBase.maxHp
    say("story battle base: " .. tostring(bmax) .. " HP")
    M.power10 = hp1 == hp0 + 4000 and prof().xp < xpB0 and bmax == hp1 and baseText:find("HP") ~= nil
    one("Pause"); one("Quit"); frames(2)

    -- TEAM TIPS for a stage: the best lineup (any cat), then the best of your own cats saved as your team
    one("Tips"); frames(2)
    local summary = tostring((named("Summary") or {}).Text)
    local whys = #M.findAll(gui, function(c) return c.Name == "Why" end)
    one("Use as Lineup"); frames(1)
    one("Showing: all cats"); frames(2)
    local mineWhys = #M.findAll(gui, function(c) return c.Name == "Why" end)
    one("Use as Lineup"); M.runTasks(0)
    local saved = #prof().teams[prof().team].slots
    say("team tips: '" .. summary .. "', " .. whys .. " cats (any) / " .. mineWhys .. " (mine), saved team of " .. saved)
    M.tips10 = summary:find("Mostly") ~= nil and whys == 10 and mineWhys >= 9 and saved == mineWhys
    one("Back"); frames(1); one("Back"); frames(1)

    -- RANKED vs the computer: a rating, a result line, the leaderboard
    one("RANKED"); frames(2)
    local tierText = tostring((named("Tier") or {}).Text)
    one("Ranked vs Computer"); M.runTasks(0)
    got, n = play(30 * 60 * 6, { "Play Again" })
    if not got then forceEnd("win"); got, n = play(300, { "Play Again" }) end
    local rk = prof().rank
    local ratingLine = hasText("Rating ")
    say("ranked vs computer: tier '" .. tierText .. "', ended=" .. tostring(got) .. ", rating " .. tostring(rk and rk.elo) ..
      " (W" .. tostring(rk and rk.w) .. " L" .. tostring(rk and rk.l) .. " D" .. tostring(rk and rk.d) .. "), result line " .. tostring(ratingLine))
    M.rankedAI = got == "Play Again" and rk ~= nil and (rk.w + rk.l + (rk.d or 0)) == 1 and ratingLine
    one("Back"); frames(2)
    local lpName = lp.DisplayName or lp.Name
    M.leaderboard = hasText(lpName) and hasText("Rating ")
    say("leaderboard shows you: " .. tostring(M.leaderboard))

    -- RANKED online vs a second player (who gives up): both ratings move
    local vremote = RS:FindFirstChild("BattleCatsVersus")
    rawset(p2, "__inbox", {})
    vremote.OnServerEvent:Fire(p2, "queue", { { 0, 1, 10 } }, "classic", { ranked = true })
    one("Ranked Online"); M.runTasks(0); M.runTasks(0)
    local rstart
    for _, m in ipairs(rawget(p2, "__inbox")) do if m[1] == "start" then rstart = m[2] end end
    vremote.OnServerEvent:Fire(p2, "ready")
    for i = 1, 60 do M.RunService.Heartbeat:Fire(1/30); frames(1, 1/30) end
    local wBefore = prof().rank.w
    vremote.OnServerEvent:Fire(p2, "leave")
    for i = 1, 600 do frames(1, 1/30); if #M.buttons(gui, "Play Again") > 0 then break end end
    local p2rank = Profiles.get(p2).rank
    say("ranked online: started " .. tostring(rstart ~= nil) .. " (ranked " .. tostring(rstart and rstart.ranked) .. "), you W " .. wBefore .. " -> " .. prof().rank.w ..
      ", rival L " .. tostring(p2rank and p2rank.l) .. ", rating line " .. tostring(hasText("Rating ")))
    M.rankedOnline = rstart ~= nil and rstart.ranked == true and prof().rank.w == wBefore + 1 and p2rank ~= nil and p2rank.l == 1 and hasText("Rating ")
    one("Back"); frames(2); one("Back"); frames(1)

    -- CAT VS CAT: live queue counts, and a PRIVATE ROOM with a friend who has the code
    one("CAT VS CAT"); frames(3)
    local qi = tostring((named("QueueInfo") or {}).Text)
    M.status10 = qi:find("in this server") ~= nil
    rawset(p2, "__inbox", {})
    vremote.OnServerEvent:Fire(p2, "queue", { { 0, 1, 10 } }, "classic", { room = "4321" })
    one("Private Room"); frames(1)
    named("RoomCode").Text = "4321"
    one("Join Room"); M.runTasks(0); M.runTasks(0)
    local roomStart
    for _, m in ipairs(rawget(p2, "__inbox")) do if m[1] == "start" then roomStart = m[2] end end
    vremote.OnServerEvent:Fire(p2, "ready")
    for i = 1, 30 do M.RunService.Heartbeat:Fire(1/30); frames(1, 1/30) end
    vremote.OnServerEvent:Fire(p2, "leave")
    for i = 1, 600 do frames(1, 1/30); if #M.buttons(gui, "Play Again") > 0 then break end end
    say("queue info: '" .. qi .. "'; private room: started " .. tostring(roomStart ~= nil) .. " (room " .. tostring(roomStart and roomStart.room) .. "), result shown " .. tostring(#M.buttons(gui, "Play Again") > 0))
    M.room10 = roomStart ~= nil and roomStart.room == "4321" and #M.buttons(gui, "Play Again") > 0
    one("Back"); frames(2); one("Back"); frames(1)

    -- META TEAM: fill a team with your strongest cats
    one("MY CATS & TEAMS"); frames(2)
    one("Meta Team"); M.runTasks(0); frames(2)
    local metaN = #prof().teams[prof().team].slots
    local owned = 0; for _ in pairs(prof().cats) do owned = owned + 1 end
    say("meta team: " .. metaN .. " cats (owned " .. owned .. "), note shown " .. tostring(hasText("Meta team set")))
    M.meta10 = metaN == math.min(10, owned) and hasText("Meta team set")
    one("Back"); frames(1)
    collectgarbage("collect")
    -- v11 AI ARENA: an exhibition with a picked deck, the AI League and Stage Trials
    local function byName(n) return M.findAll(gui, function(c) return c.Name == n end)[1] end
    local function clickName(n)
      local b = byName(n); if not b then error("no element named " .. n) end; M.click(b); M.runTasks(0)
      local yes = byName("ConfirmYes"); if yes then M.click(yes); M.runTasks(0) end
    end
    one("AI ARENA"); frames(1)
    one("Exhibition"); frames(1)
    clickName("ArenaLevel_a")
    local lvText = byName("ArenaLevel_a").Text
    clickName("ArenaPick_b"); frames(2)
    local freeLv = hasText("All cats Lv 30")
    local rf = byName("RarityFilter")
    clickName("RarityFilter"); frames(1)
    local rfText = byName("RarityFilter").Text
    one("Done"); frames(1)
    local deckText = byName("ArenaDeck_b").Text
    one("Watch Match"); M.runTasks(0)
    local deployed0 = M.lastBattle and #M.lastBattle.units or -1
    got, n = play(30 * 60 * 2, { "Watch Again" })
    if not got then forceEnd("win"); got, n = play(300, { "Watch Again" }) end
    local spectated = hasText("MATCH OVER") and hasText("wins!")
    say("arena exhibition: level '" .. lvText .. "', picked deck '" .. deckText .. "', free levels " .. tostring(freeLv) ..
      ", rarity filter '" .. rfText .. "', ended " .. tostring(got) .. ", spectator result " .. tostring(spectated))
    M.arenaExhibition = lvText:find("Champion") ~= nil and deckText:find("Picked") ~= nil and freeLv and rf ~= nil
      and rfText:find("Normal") ~= nil and got == "Watch Again" and spectated
    one("Back"); frames(1); one("Back"); frames(1)
    one("AI League"); frames(1)
    one("32 AIs"); frames(1)
    one("Next Match"); frames(1)
    local st1 = byName("LeagueStatus").Text
    local w
    for i = 1, 16 do local b = byName("Watch_" .. i); if b and b.Visible then w = b; break end end
    M.click(w); M.runTasks(0)
    frames(30, 1/30); forceEnd("lose")
    got = play(300, { "Back to League" })
    local beat = hasText(" beats ")
    one("Back to League"); frames(1)
    local st2 = byName("LeagueStatus").Text
    local tbl = byName("LeagueTable").Text
    say("arena league: '" .. st1 .. "' -> '" .. st2 .. "', table has styles " .. tostring(tbl:find("Wins by style") ~= nil))
    M.arenaLeague = st1:find("1 / 31") ~= nil and st2:find("2 / 31") ~= nil and beat and tbl:find("Wins by level") ~= nil
    one("Back"); frames(1)
    one("Stage Trials"); frames(1)
    one("16 AIs"); frames(1)
    one("Run 1"); frames(1)
    local ts = byName("TrialsStatus").Text
    say("stage trials: " .. ts)
    M.arenaTrials = ts:find("1 / 16 tried") ~= nil
    one("Back"); frames(1); one("Back"); frames(1)

    collectgarbage("collect")
    -- v11 STAGE MAKER: build a stage, save it, play it, share it and import the code
    one("STAGE MAKER"); frames(1)
    one("New Stage"); frames(2)
    clickName("AddEnemy_0"); frames(1)
    clickName("EnemyMag_2"); clickName("EnemyCount_2"); clickName("StageBase")
    local magText = byName("EnemyMag_2").Text
    one("Save"); frames(1)
    local saved = prof().custom and #prof().custom or 0
    clickName("PlayCustom_1"); M.runTasks(0)
    got = play(30 * 60 * 2, { "Try Again" })
    if not got then forceEnd("win"); got = play(300, { "Try Again" }) end
    local customResult = got == "Try Again" and (hasText("Stage cleared!") or hasText("Defeated"))
    one("Back"); frames(1)
    clickName("EditCustom_1"); frames(2)
    clickName("ShareStage")
    local code = byName("ShareCode").Text
    one("Back"); frames(1)
    byName("ImportCode").Text = code
    clickName("ImportStage"); frames(1)
    local afterImport = #prof().custom
    clickName("DeleteCustom_2"); frames(1)
    say("stage maker: saved " .. saved .. " (enemy strength " .. magText .. "), played " .. tostring(got) .. ", code " .. code ..
      ", after import " .. afterImport .. ", after delete " .. #prof().custom)
    M.stageMaker = saved == 1 and magText == "150%" and customResult and code:sub(1, 5) == "BCS1:" and afterImport == 2 and #prof().custom == 1
      and #prof().custom[1].en == 2
    one("Back"); frames(1)

    collectgarbage("collect")
    -- v11 XP STAGES (from Stage Select) and Cat Attack Up on Power Up
    one("PLAY"); frames(2)
    clickName("XpStages"); frames(1)
    local xp0 = prof().xp
    clickName("XpPlay_1"); M.runTasks(0)
    got = play(30 * 20, { "Try Again" })
    forceEnd("win"); got = play(300, { "Try Again" })
    local xpWon = hasText("Cleared!")
    local xpGain = prof().xp - xp0
    one("Back"); frames(1)
    local leftText = byName("XpLeft").Text
    one("Back"); frames(1); one("Back"); frames(1)
    one("POWER UP"); frames(2)
    local atk0 = Profiles.get(lp).power.atk or 1
    clickName("PowerUp_atk"); frames(1)
    local atk1 = Profiles.get(lp).power.atk or 1
    say("xp stages: won " .. tostring(xpWon) .. ", +" .. xpGain .. " XP, '" .. leftText:sub(1, 120) .. "'; Cat Attack Up " .. atk0 .. " -> " .. atk1)
    M.xpStages = xpWon and xpGain >= 30000 and leftText:find("5 left") ~= nil and atk1 == atk0 + 1
    one("Back"); frames(1)

    collectgarbage("collect")
    -- v12 SANDBOX STORY: the old story mode (any cat, every stage open, sandbox XP)
    one("SANDBOX STORY"); frames(2)
    local sbOpen = hasText("Sandbox Story") and byName("SandboxXp") ~= nil and #M.buttons(gui, "Lineup (any cat)") == 1
    local xpBefore = byName("SandboxXp").Text
    local sbRows = M.buttons(gui, "sandbox XP")
    M.click(sbRows[1]); M.runTasks(0)
    frames(30, 1/30); forceEnd("win")
    got = play(300, { "Stages" })
    local sbWin = hasText("Stage cleared!") and (#M.buttons(gui, "Next Stage") > 0 or #M.buttons(gui, "Retry") > 0)
    one("Stages"); frames(2)
    local xpAfter = byName("SandboxXp").Text
    local sbTag = #M.findAll(gui, function(c) return c.Name == "Tag" and c.Text == "CLEARED" end) > 0
    say("sandbox story: rows " .. #sbRows .. ", won " .. tostring(sbWin) .. ", '" .. xpBefore .. "' -> '" .. xpAfter .. "', cleared tag " .. tostring(sbTag))
    M.sandboxStory = sbOpen and #sbRows > 0 and sbWin and xpAfter ~= xpBefore and sbTag
    one("Back"); frames(1)

    collectgarbage("collect")
    -- v12 CPU FARM: make a CPU, train it (watched + quick), stages & jobs, customise, brain, spar
    one("CPU FARM"); frames(1)
    clickName("BotFirst"); frames(1)
    clickName("Preset_rusher"); frames(1)
    local nBots = #prof().bots.list
    clickName("BotTrain"); frames(1)
    clickName("BotWatchTrain"); M.runTasks(0)
    frames(30, 1/30); forceEnd("win")
    got = play(300, { "Watch Another" })
    local watchedCount = prof().bots.list[1].m
    one("Back"); frames(1)
    prof().bots.trainNext = 0
    clickName("BotQuickTrain"); frames(1)
    local trained = prof().bots.list[1].m
    local logged = hasText("WIN ") or hasText("LOSS")
    one("Back"); frames(1)
    clickName("BotStages"); frames(2)
    clickName("BotQuickStage"); frames(1)
    local b1 = prof().bots.list[1]
    local stageRun = b1.m == trained + 1
    local cleared1 = b1.cl["EoC:1:1"] ~= nil
    clickName("BotFarm"); frames(1)
    local farmJob = prof().bots.list[1].job and prof().bots.list[1].job.kind
    clickName("BotExplore"); frames(1)
    local exploreJob = prof().bots.list[1].job and prof().bots.list[1].job.kind
    one("Back"); frames(1)
    local jobLine = byName("BotJob").Text
    clickName("BotEdit"); frames(1)
    clickName("Color_3"); clickName("TraitUp_aggro"); clickName("TraitLock_range"); clickName("EditLearn")
    clickName("BotSave"); frames(1)
    b1 = prof().bots.list[1]
    local edited = b1.c == 3 and b1.lock.range == true and b1.lr == 3 and b1.set.aggro == 100
    clickName("BotBrain"); frames(1)
    local brain = hasText("Skill: thinks every")
    one("Close"); frames(1)
    clickName("BotSpar"); M.runTasks(0)
    frames(30, 1/30); forceEnd("win")
    got = play(300, { "Play Again" })
    local sparred = hasText("You win!") and prof().bots.list[1].sl == 1
    one("Back"); frames(1)
    say("cpu farm: bots " .. nBots .. ", watched " .. watchedCount .. ", trained " .. trained .. ", stage run " .. tostring(stageRun) .. " (cleared " .. tostring(cleared1) ..
      "), jobs " .. tostring(farmJob) .. "/" .. tostring(exploreJob) .. ", '" .. jobLine:sub(1, 60) .. "', edited " .. tostring(edited) .. ", brain " .. tostring(brain) .. ", spar " .. tostring(sparred))
    M.cpuFarm = nBots == 1 and watchedCount == 1 and trained == 1 + 5 and logged and stageRun and (farmJob == "farm" or not cleared1)
      and exploreJob == "explore" and jobLine:find("Exploring") ~= nil and edited and brain and sparred
    one("Back"); frames(1)

    -- v12 BOT CUPS: enter the Kitten Cup, play a round, watch your next match
    one("BOT CUPS"); frames(1)
    clickName("Cup_kitten"); frames(1)
    clickName("CupEnter"); frames(1)
    local inCup = prof().bots.cup ~= nil and byName("CupPlay") ~= nil
    clickName("CupPlay"); frames(1)
    local r1 = prof().bots.cup.res[1] ~= nil and #prof().bots.cup.res[1] == 4
    local watchedCup = "finished"
    if not prof().bots.cup.place then
      prof().bots.busy = nil
      clickName("CupWatch"); M.runTasks(0)
      frames(30, 1/30); forceEnd("win")
      got = play(300, { "Bracket" })
      watchedCup = tostring(got)
      one("Bracket"); frames(1)
    end
    local cupStatus = byName("CupStatus").Text
    say("bot cups: entered " .. tostring(inCup) .. ", round 1 " .. tostring(r1) .. ", watched " .. watchedCup .. ", '" .. cupStatus .. "'")
    M.botCups = inCup and r1 and (watchedCup == "Bracket" or watchedCup == "finished") and prof().bots.cup.res[2] ~= nil or (prof().bots.cup.place ~= nil and r1)
    one("Back"); frames(1); one("Back"); frames(1)

    BattleMod.new = origNew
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
    for flag, what in (("rogueWave", "the first roguelike wave was not cleared"), ("gachaRoll", "the capsule machine did not roll"),
                       ("vsAI", "the match against the computer did not finish"), ("online", "the online match did not work"),
                       ("vsModes", "the Gacha Battle / Roulette modes did not work"), ("onlineMode", "the online Gacha Battle did not work"),
                       ("sandbox", "the sandbox did not work"), ("bossRush", "Boss Rush did not finish"),
                       ("guide", "the Cat Guide did not work"), ("endless", "Endless Survival did not work"),
                       ("daily", "the Daily Challenge did not work"), ("rewards", "the modes did not pay account rewards"),
                       ("gacha8", "the account gacha did not work"), ("teams8", "My Cats & Teams did not work"),
                       ("raid8", "the raid did not work"), ("raidLock", "locked raid tiers did not explain themselves"),
                       ("defeatTips", "a story defeat did not offer Power Up / Team Tips"),
                       ("power10", "Power Up did not raise the base's health in battle"), ("tips10", "Team Tips did not work"),
                       ("rankedAI", "ranked vs the computer did not work"), ("leaderboard", "the leaderboard did not show the player"),
                       ("rankedOnline", "online ranked did not work"), ("status10", "the Cat vs Cat queue info did not show"),
                       ("room10", "the private room did not work"), ("meta10", "Meta Team did not work"),
                       ("teamOwnedOnly", "the team editor offered cats you don't own"), ("combosWindow", "the Cat Combos window did not open"),
                       ("arenaExhibition", "the AI Arena exhibition did not work"), ("arenaLeague", "the AI League did not work"),
                       ("arenaTrials", "Stage Trials did not work"), ("stageMaker", "the Stage Maker did not work"), ("xpStages", "XP Stages / Cat Attack Up did not work"),
                       ("sandboxStory", "Sandbox Story did not work"), ("cpuFarm", "the CPU Farm did not work"), ("botCups", "Bot Cups did not work")):
        if not M[flag]:
            print("FAIL:", what)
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
        sys.path.insert(0, str(HERE.parents[1]))
        import bc_roblox_sprites as S
        ref = S.model_sections(zstandard.ZstdDecompressor().decompress(unpack_text(entry.md)))
        lua_secs = [model.c, model.p, model.i] + [model.a[i] for i in range(1, len(model.a) + 1)]
        ref_secs = [ref[0], ref[1], ref[2]] + ref[5:]
        for li, rs in zip(lua_secs, ref_secs):
            assert [li[k] for k in range(1, len(li) + 1)] == rs, "model numbers differ (Lua vs Python decoder)"
        print(f"model check: c0_1 {len(model.c) // (model.cs or 6)} cuts, {len(model.p) // 13} parts, anims {[model.a[i][1] for i in range(1, 5)]}")
    print(f"decoder check: c0_1 {w}x{h}, {opaque} opaque pixels, Lua == Python")


if __name__ == "__main__":
    sys.exit(main())
