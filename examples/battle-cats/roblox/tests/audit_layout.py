"""Layout audit: open every screen of the real client (mocked Roblox, like test_client.py),
lay the GUI out the way Roblox does at 1280 x 720, and report layout bugs:

  CUT       a button / text sticks out past the edge of the screen
  OUTSIDE   a button / text sticks out of the panel it sits on
  OVERLAP   two buttons / texts are drawn on top of each other
  TIGHT     two buttons touch (less than 3 px apart)
  TINY      text is drawn smaller than 11 px (hard to read)
  OVERFLOW  fixed-size text does not fit its box
  SMALL     a button is too small to hit comfortably

    python tests/audit_layout.py [--only "Title,Teams"] [--strict]

--strict exits 1 when anything is reported (used by the tests).
"""
from __future__ import annotations

import argparse
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import test_client  # noqa: E402

AUDIT_LUA = r"""
local M = ...
local W, H = _G.AUDIT_W or 1280, _G.AUDIT_H or 720
local function P(i) return rawget(i, "__props") end
local GUI = { Frame = 1, TextLabel = 1, TextButton = 1, TextBox = 1, ImageLabel = 1, ImageButton = 1, ScrollingFrame = 1, CanvasGroup = 1 }
local TEXT = { TextLabel = 1, TextButton = 1, TextBox = 1 }

local function childOf(i, cls)
  for _, c in ipairs(i.__children) do if P(c).ClassName == cls then return c end end
end
local function udim(u, ref) return (u and (u.Scale * ref + u.Offset)) or 0 end

local function sizeOf(c, w, h)
  local cp = P(c)
  local S = cp.Size
  local sc = tostring(cp.SizeConstraint or "")
  local cw = S.X.Scale * (sc:find("RelativeYY") and h or w) + S.X.Offset
  local ch = S.Y.Scale * (sc:find("RelativeXX") and w or h) + S.Y.Offset
  local ar = childOf(c, "UIAspectRatioConstraint")
  if ar then
    local a = P(ar).AspectRatio or 1
    if ch > 0 and cw / ch > a then cw = ch * a elseif a > 0 then ch = cw / a end
  end
  return cw, ch
end

-- strip rich text and measure how big Roblox would draw this text (FredokaOne: ~0.55 em per char, 1.2 em lines)
local CW, LH = 0.55, 1.2
local function lines(text) local t = {}; for l in (text .. "\n"):gmatch("(.-)\n") do t[#t + 1] = l end; return t end
local function wrappedLines(ls, chars)
  local n = 0
  for _, l in ipairs(ls) do n = n + math.max(1, math.ceil(#l / math.max(1, chars))) end
  return n
end
local function fitted(text, w, h, wrapped)
  local ls = lines(text)
  if not wrapped then
    local longest = 1
    for _, l in ipairs(ls) do longest = math.max(longest, #l) end
    return math.min(100, h / (#ls * LH), w / (longest * CW))
  end
  local lo, hi = 1, 100
  for _ = 1, 30 do
    local s = (lo + hi) / 2
    if wrappedLines(ls, math.floor(w / (CW * s))) * LH * s <= h then lo = s else hi = s end
  end
  return lo
end

return function(screen, report)
  local root = M.PlayerGui.BattleCats
  local items = {}
  local function walk(inst, x, y, w, h, clip, chain, panel)
    local p = P(inst)
    if p.Visible == false then return end
    local cls = p.ClassName
    -- content box (UIPadding)
    local cx, cy, cw, ch = x, y, w, h
    local pad = childOf(inst, "UIPadding")
    if pad then
      local pp = P(pad)
      local l, r = udim(pp.PaddingLeft, w), udim(pp.PaddingRight, w)
      local t, b = udim(pp.PaddingTop, h), udim(pp.PaddingBottom, h)
      cx, cy, cw, ch = x + l, y + t, math.max(0, w - l - r), math.max(0, h - t - b)
    end
    if TEXT[cls] or cls == "ImageButton" then
      local text = tostring(p.Text or ""):gsub("<[^>]+>", "")
      if cls ~= "TextLabel" or text:match("%S") then
        items[#items + 1] = { inst = inst, cls = cls, x = x, y = y, w = w, h = h, text = text, clip = clip, chain = chain, panel = panel,
          tx = cw, ty = ch, scaled = p.TextScaled, wrapped = p.TextWrapped, size = p.TextSize or 14 }
      end
    end
    local myClip = clip
    if cls == "ScrollingFrame" then
      myClip = { math.max(clip[1], x), math.max(clip[2], y), math.min(clip[3], x + w), math.min(clip[4], y + h), scroll = true }
    end
    local myPanel = panel
    if (cls == "Frame" or cls == "ScrollingFrame") and inst ~= root and (p.BackgroundTransparency or 0) < 0.9 and w < W * 0.98 then
      myPanel = { x, y, w, h, inst = inst }
    end
    local kids = {}
    for n, c in ipairs(inst.__children) do if GUI[P(c).ClassName] and P(c).Visible ~= false then kids[#kids + 1] = c end end
    local newChain = {}
    for i, a in ipairs(chain) do newChain[i] = a end
    newChain[#newChain + 1] = inst
    local grid, list = childOf(inst, "UIGridLayout"), childOf(inst, "UIListLayout")
    if grid or list then table.sort(kids, function(a, b) return (P(a).LayoutOrder or 0) < (P(b).LayoutOrder or 0) end) end
    if grid then
      local gp = P(grid)
      local gw, gh = udim(gp.CellSize.X, cw), udim(gp.CellSize.Y, ch)
      local px, py = udim(gp.CellPadding.X, cw), udim(gp.CellPadding.Y, ch)
      local per = math.max(1, math.floor((cw + px) / (gw + px)))
      for n, c in ipairs(kids) do
        local i = n - 1
        walk(c, cx + (i % per) * (gw + px), cy + math.floor(i / per) * (gh + py), gw, gh, myClip, newChain, myPanel)
      end
    elseif list then
      local lp = P(list)
      local horiz = tostring(lp.FillDirection):find("Horizontal")
      local padv = udim(lp.Padding, horiz and cw or ch)
      local sizes, total = {}, 0
      for n, c in ipairs(kids) do
        local a, b = sizeOf(c, cw, ch); sizes[n] = { a, b }
        total = total + (horiz and a or b) + (n > 1 and padv or 0)
      end
      local ha, va = tostring(lp.HorizontalAlignment or ""), tostring(lp.VerticalAlignment or "")
      local cur
      if horiz then cur = cx + ((ha:find("Right") and cw - total) or (ha:find("Center") and (cw - total) / 2) or 0)
      else cur = cy + ((va:find("Bottom") and ch - total) or (va:find("Center") and (ch - total) / 2) or 0) end
      for n, c in ipairs(kids) do
        local a, b = sizes[n][1], sizes[n][2]
        if horiz then
          local yy = cy + ((va:find("Bottom") and ch - b) or (va:find("Center") and (ch - b) / 2) or 0)
          walk(c, cur, yy, a, b, myClip, newChain, myPanel); cur = cur + a + padv
        else
          local xx = cx + ((ha:find("Right") and cw - a) or (ha:find("Center") and (cw - a) / 2) or 0)
          walk(c, xx, cur, a, b, myClip, newChain, myPanel); cur = cur + b + padv
        end
      end
    else
      for _, c in ipairs(kids) do
        local cp = P(c)
        local a, b = sizeOf(c, cw, ch)
        local Pp, A = cp.Position, cp.AnchorPoint
        local nx = cx + Pp.X.Scale * cw + Pp.X.Offset - (A and A.X * a or 0)
        local ny = cy + Pp.Y.Scale * ch + Pp.Y.Offset - (A and A.Y * b or 0)
        walk(c, nx, ny, a, b, myClip, newChain, myPanel)
      end
    end
  end
  local game = root:FindFirstChild("Game") or root
  for _, c in ipairs(root.__children) do
    if c.Name ~= "Game" then
      -- the letterbox: find the Game frame inside it
      for _, g in ipairs(c.__children) do if g.Name == "Game" then game = g end end
    end
  end
  walk(game, 0, 0, W, H, { 0, 0, W, H }, {}, nil)

  local function name(it) return string.format("%s '%s'", it.cls, (it.text:gsub("\n", " / ")):sub(1, 48)) end
  local function visibleIn(it)
    local c = it.clip
    return it.x + it.w > c[1] + 1 and it.x < c[3] - 1 and it.y + it.h > c[2] + 1 and it.y < c[4] - 1
  end
  local shown = {}
  for _, it in ipairs(items) do if visibleIn(it) and it.w > 0 and it.h > 0 then shown[#shown + 1] = it end end

  local function onField(it) for _, a in ipairs(it.chain) do if a.Name == "Field" then return true end end return false end
  for _, it in ipairs(shown) do
    -- off the screen (inside a scrolling list only the part you can scroll to counts)
    local vx0, vy0 = math.max(it.x, it.clip[1]), math.max(it.y, it.clip[2])
    local vx1, vy1 = math.min(it.x + it.w, it.clip[3]), math.min(it.y + it.h, it.clip[4])
    if onField(it) then
    elseif vx0 < -3 or vy0 < -3 or vx1 > W + 3 or vy1 > H + 3 then
      report(screen, "CUT", name(it), string.format("at %d,%d size %dx%d", it.x, it.y, it.w, it.h))
    elseif it.panel and not it.clip.scroll then
      local px, py, pw, ph = it.panel[1], it.panel[2], it.panel[3], it.panel[4]
      if it.x < px - 4 or it.y < py - 4 or it.x + it.w > px + pw + 4 or it.y + it.h > py + ph + 4 then
        report(screen, "OUTSIDE", name(it), string.format("%dx%d at %d,%d; panel %dx%d at %d,%d", it.w, it.h, it.x, it.y, pw, ph, px, py))
      end
    end
    -- text size
    if it.cls ~= "ImageButton" and it.text:match("%S") and not onField(it) then
      if it.scaled then
        local s = fitted(it.text, it.tx, it.ty, it.wrapped)
        if s < 11 then report(screen, "TINY", name(it), string.format("text ~%.0f px in a %dx%d box", s, it.tx, it.ty)) end
      else
        local s = it.size
        if s < 11 then report(screen, "TINY", name(it), "TextSize " .. s) end
        local need
        if it.wrapped then need = wrappedLines(lines(it.text), math.floor(it.tx / (CW * s))) * LH * s
        else
          local longest = 0
          for _, l in ipairs(lines(it.text)) do longest = math.max(longest, #l) end
          need = #lines(it.text) * LH * s
          if longest * CW * s > it.tx * 1.08 then report(screen, "OVERFLOW", name(it), string.format("needs %d px wide, has %d", longest * CW * s, it.tx)) end
        end
        if need > it.ty * 1.15 + 2 then report(screen, "OVERFLOW", name(it), string.format("needs %d px tall, has %d", need, it.ty)) end
      end
    end
    if (it.cls == "TextButton" or it.cls == "ImageButton") and (it.h < 22 or it.w < 36) then
      report(screen, "SMALL", name(it), string.format("%dx%d", it.w, it.h))
    end
  end
  -- pairs
  local function covers(f, it)
    local fp = P(f)
    if fp.ClassName ~= "Frame" or (fp.BackgroundTransparency or 0) >= 0.95 then return false end
    return true
  end
  local function inChain(chain, inst) for _, a in ipairs(chain) do if a == inst then return true end end return false end
  for i = 1, #shown do
    local a = shown[i]
    for j = i + 1, #shown do
      local b = shown[j]
      if not inChain(b.chain, a.inst) and not inChain(a.chain, b.inst) then
        -- only the parts you can see (scrolled-away rows don't overlap anything)
        local ax0, ay0 = math.max(a.x, a.clip[1]), math.max(a.y, a.clip[2])
        local ax1, ay1 = math.min(a.x + a.w, a.clip[3]), math.min(a.y + a.h, a.clip[4])
        local bx0, by0 = math.max(b.x, b.clip[1]), math.max(b.y, b.clip[2])
        local bx1, by1 = math.min(b.x + b.w, b.clip[3]), math.min(b.y + b.h, b.clip[4])
        local ox = math.min(ax1, bx1) - math.max(ax0, bx0)
        local oy = math.min(ay1, by1) - math.max(ay0, by0)
        -- branches under the lowest common ancestor
        local k = 1
        while a.chain[k] and a.chain[k] == b.chain[k] do k = k + 1 end
        local ba, bb = a.chain[k] or a.inst, b.chain[k] or b.inst
        local layered = (P(ba).ZIndex or 1) ~= (P(bb).ZIndex or 1) or covers(ba, b) or covers(bb, a)
        if not layered then
          if ox > 2 and oy > 2 then
            local small = math.min(a.w * a.h, b.w * b.h)
            if ox * oy > 0.12 * small then
              report(screen, "OVERLAP", name(a) .. "  x  " .. name(b), string.format("%dx%d px overlap", ox, oy))
            end
          elseif a.cls ~= "TextLabel" and b.cls ~= "TextLabel" and ((ox > 4 and oy > -3 and oy <= 2) or (oy > 4 and ox > -3 and ox <= 2)) then
            report(screen, "TIGHT", name(a) .. "  |  " .. name(b), string.format("gap %d px", math.max(-ox, -oy)))
          end
        end
      end
    end
  end
  return #shown
end
"""

NAV_LUA = r"""
local M = ...
local gui = M.PlayerGui.BattleCats
local env = { M = M, gui = gui }
-- remember the running battle (to end it on demand)
local BattleMod = require(M.service("ReplicatedStorage").BattleCats.Battle)
local origNew = BattleMod.new
BattleMod.new = function(...) local bt = origNew(...); M.lastBattle = bt; return bt end
function env.frames(n, dt) for _ = 1, n or 1 do M.RunService.RenderStepped:Fire(dt or 1/30); M.runTasks(dt or 1/30) end end
function env.one(text)
  local b = M.buttons(gui, text)
  assert(#b > 0, "no button with text: " .. text)
  M.click(b[1]); M.runTasks(0); env.frames(2)
  local yes = M.findAll(gui, function(c) return c.Name == "ConfirmYes" end)
  if #yes > 0 then M.click(yes[1]); M.runTasks(0); env.frames(2) end
end
function env.named(n)
  local b = M.findAll(gui, function(c) return c.Name == n and (c.ClassName == "TextButton" or c.ClassName == "ImageButton") end)
  assert(#b > 0, "no button named: " .. n)
  M.click(b[1]); M.runTasks(0); env.frames(2)
  local yes = M.findAll(gui, function(c) return c.Name == "ConfirmYes" end)
  if #yes > 0 then M.click(yes[1]); M.runTasks(0); env.frames(2) end
end
-- a button whose own text is empty but holds a label with this text (stage rows, cat cards)
function env.row(text, n)
  local hits = M.findAll(gui, function(c) return c.ClassName == "TextLabel" and c.Text:find(text, 1, true) ~= nil
    and c.Parent and c.Parent.ClassName == "TextButton" end)
  assert(#hits > 0, "no row with text: " .. text)
  M.click(hits[n or 1].Parent); M.runTasks(0); env.frames(2)
end
-- click without saying yes to a question it opens
function env.press(text)
  local b = M.buttons(gui, text)
  assert(#b > 0, "no button with text: " .. text)
  M.click(b[1]); M.runTasks(0); env.frames(2)
end
function env.try(text) local b = M.buttons(gui, text); if #b > 0 then M.click(b[1]); M.runTasks(0); env.frames(2); return true end end
function env.finish(r)
  local bt = M.lastBattle
  if bt and not bt.result then bt.result = r; bt:emit("result", r) end
  env.frames(40)
end
function env.key(k) M.UIS.InputBegan:Fire({ KeyCode = Enum.KeyCode[k] }, false); env.frames(1) end
function env.typeIn(t) local box = M.findAll(gui, function(c) return c.ClassName == "TextBox" end)[1]; box.Text = t; env.frames(1) end
return function(code)
  local fn = assert(loadstring(code))
  setfenv(fn, setmetatable(env, { __index = _G }))
  fn()
end
"""

# screen name -> Lua steps from the title screen (each runs in a fresh client)
SCREENS = [
    ("Title", ""),
    ("Stage select", 'one("PLAY")'),
    ("Stage select: Legends", 'one("PLAY"); one("Stories of Legend")'),
    ("Lineup", 'one("LINEUP")'),
    ("Lineup: search", 'one("LINEUP"); typeIn("cat")'),
    ("Upgrade", 'one("LINEUP"); one("Upgrade")'),
    ("Battle", 'one("PLAY"); one("PAC-MAN Collab"); row("1. Pac-Dots"); frames(200)'),
    ("Battle: paused", 'one("PLAY"); one("PAC-MAN Collab"); row("1. Pac-Dots"); frames(60); one("Pause")'),
    ("Battle: victory", 'one("PLAY"); one("PAC-MAN Collab"); row("1. Pac-Dots"); frames(60); finish("win")'),
    ("Battle: defeat", 'one("PLAY"); one("PAC-MAN Collab"); row("1. Pac-Dots"); frames(60); finish("lose")'),
    ("Roguelike", 'one("ROGUELIKE")'),
    ("Roguelike: run", 'one("ROGUELIKE"); one("Start Run")'),
    ("Roguelike: capsules", 'one("ROGUELIKE"); one("Start Run"); one("Gacha")'),
    ("Cat vs Cat", 'one("CAT VS CAT")'),
    ("Cat vs Cat: gacha reveal", 'one("CAT VS CAT"); one("Gacha Battle"); one("Lv 1"); frames(400)'),
    ("Cat vs Cat: battle", 'one("CAT VS CAT"); one("Lv 1"); frames(200)'),
    ("Cat vs Cat: result", 'one("CAT VS CAT"); one("Lv 1"); frames(60); finish("win")'),
    ("Sandbox", 'one("SANDBOX")'),
    ("Sandbox: battle", 'one("SANDBOX"); try("Start"); frames(60)'),
    ("Boss Rush", 'one("BOSS RUSH")'),
    ("Boss Rush: battle", 'one("BOSS RUSH"); one("Easy"); frames(200)'),
    ("Boss Rush: result", 'one("BOSS RUSH"); one("Easy"); frames(60); finish("lose")'),
    ("Endless", 'one("ENDLESS")'),
    ("Endless: battle", 'one("ENDLESS"); one("Start Endless"); frames(200)'),
    ("Endless: result", 'one("ENDLESS"); one("Start Endless"); frames(60); finish("lose")'),
    ("Daily", 'one("DAILY")'),
    ("Daily: result", 'one("DAILY"); one("Start Challenge"); frames(60); finish("win")'),
    ("Cat Guide", 'one("CAT GUIDE")'),
    ("Cat Guide: cat", 'one("CAT GUIDE"); typeIn("bahamut"); one("Bahamut")'),
    ("Gacha", 'one("GACHA")'),
    ("Gacha: results", 'one("GACHA"); one("Roll x11"); for i = 1, 900 do frames(1); if #M.buttons(gui, "OK") > 0 then break end end'),
    ("Teams", 'one("MY CATS")'),
    ("Teams: cat", 'one("MY CATS"); one("Tank Cat")'),
    ("Teams: edit", 'one("MY CATS"); one("Edit Team")'),
    ("Title: login bonus", 'press("Collect!"); frames(2)'),
    ("Settings", 'one("Settings")'),
    ("Profile", 'one("Profile")'),
    ("AI Arena", 'one("AI ARENA")'),
    ("AI Exhibition", 'one("AI ARENA"); one("Exhibition")'),
    ("AI League", 'one("AI ARENA"); one("AI League"); one("32 AIs")'),
    ("Stage Trials", 'one("AI ARENA"); one("Stage Trials")'),
    ("Stage Trials: list", 'one("AI ARENA"); one("Stage Trials"); one("16 AIs")'),
    ("Stage Maker", 'one("STAGE MAKER")'),
    ("Stage Maker: editor", 'one("STAGE MAKER"); one("New Stage"); frames(2)'),
    ("XP Stages", 'one("PLAY"); one("XP Stages")'),
    ("Teams: meta question", 'one("MY CATS"); press("Meta Team")'),
    ("Help", 'one("Help")'),
    ("Battle: quit question", 'one("PLAY"); one("PAC-MAN Collab"); row("1. Pac-Dots"); frames(30); one("Pause"); press("Quit")'),
    ("Sandbox: rules page", 'one("SANDBOX"); try("Start"); frames(30); one("Rules & Tools")'),
    ("Gacha: roll question", 'one("GACHA"); press("Roll x11")'),
    ("Raids", 'one("RAIDS")'),
    ("Raids: battle", 'one("RAIDS"); one("Normal"); frames(200)'),
    ("Raids: result", 'one("RAIDS"); one("Normal"); frames(60); finish("lose")'),
    ("Power Up", 'one("POWER UP")'),
    ("Team Tips", 'one("PLAY"); one("Tips")'),
    ("Team Tips: my cats", 'one("PLAY"); one("Tips"); one("Showing: all cats")'),
    ("Ranked", 'one("RANKED")'),
    ("Ranked: result", 'one("RANKED"); one("Ranked vs Computer"); frames(60); finish("win")'),
    ("Private Room", 'one("CAT VS CAT"); one("Private Room")'),
    ("Private Room: waiting", 'one("CAT VS CAT"); one("Private Room"); one("Create Room"); frames(2)'),
    ("Story: defeat tips", 'one("PLAY"); row("Stage 1"); frames(60); finish("lose")'),
    # v12
    ("Sandbox Story", 'one("SANDBOX STORY"); frames(2)'),
    ("Sandbox Story: victory", 'one("SANDBOX STORY"); frames(2); row("Stage 1"); frames(60); finish("win")'),
    ("CPU Farm: empty", 'one("CPU FARM")'),
    ("CPU Farm: new CPU", 'one("CPU FARM"); named("BotFirst")'),
    ("CPU Farm", 'one("CPU FARM"); named("BotFirst"); named("Preset_rusher")'),
    ("CPU Farm: brain", 'one("CPU FARM"); named("BotFirst"); named("Preset_rusher"); named("BotBrain")'),
    ("CPU Farm: train", 'one("CPU FARM"); named("BotFirst"); named("Preset_rusher"); named("BotTrain")'),
    ("CPU Farm: trained", 'one("CPU FARM"); named("BotFirst"); named("Preset_rusher"); named("BotTrain"); named("BotQuickTrain")'),
    ("CPU Farm: stages", 'one("CPU FARM"); named("BotFirst"); named("Preset_rusher"); named("BotStages"); frames(2)'),
    ("CPU Farm: customize", 'one("CPU FARM"); named("BotFirst"); named("Preset_rusher"); named("BotEdit")'),
    ("CPU Farm: spar", 'one("CPU FARM"); named("BotFirst"); named("Preset_rusher"); named("BotSpar"); frames(60)'),
    ("Bot Cups", 'one("CPU FARM"); named("BotFirst"); named("Preset_rusher"); named("FarmCups")'),
    ("Bot Cups: bracket", 'one("CPU FARM"); named("BotFirst"); named("Preset_rusher"); named("FarmCups"); named("CupEnter")'),
    ("Bot Cups: round played", 'one("CPU FARM"); named("BotFirst"); named("Preset_rusher"); named("FarmCups"); named("CupEnter"); named("CupPlay")'),
]


DUMP = False
SIZE = (1280, 720)


def run(only=None):
    from lupa import lua51
    found = []
    for name, steps in SCREENS:
        if only and not any(o.lower() in name.lower() for o in only):
            continue
        L = lua51.LuaRuntime(unpack_returned_tuples=True)
        M = L.execute((HERE / "mock_roblox.lua").read_text("utf-8"))
        L.execute("math.randomseed(7)")
        test_client.setup(L, M, True, check=False)   # placeholder art: layout only, much faster
        L.eval("function(M) require(M.service('ServerScriptService').BattleCatsProfiles).MAX_CALLS_PER_SECOND = 1e9 end")(M)
        L.execute("_G.gui = ...", M.PlayerGui.BattleCats)
        L.execute(f"_G.AUDIT_W, _G.AUDIT_H = {SIZE[0]}, {SIZE[1]}")
        nav = L.execute(NAV_LUA, M)
        audit = L.execute(AUDIT_LUA, M)
        try:
            nav(steps)
        except Exception as e:  # noqa: BLE001
            found.append((name, "NAV", "could not open the screen", str(e).splitlines()[0][:200]))
            print(f"{name}: could not open ({str(e).splitlines()[0][:160]})")
            continue
        if DUMP:
            texts = L.eval("""function(gui, M) local out = {}
              for _, c in ipairs(M.findAll(gui, function(c) return (c.ClassName == "TextButton" or c.ClassName == "TextLabel") and c.Text ~= "" end)) do
                out[#out + 1] = c.ClassName:sub(5, 5) .. ":" .. c.Text:sub(1, 40) end
              return table.concat(out, " | ") end""")(L.globals().gui, M)
            print(f"[{name}] {texts[:3000]}")
        issues = []
        n = audit(name, lambda s, kind, what, detail: issues.append((s, kind, what, detail)))
        seen = set()
        uniq = []
        for it in issues:
            if it not in seen:
                seen.add(it)
                uniq.append(it)
        print(f"{name}: {n} items, {len(uniq)} issues")
        for _, kind, what, detail in uniq:
            print(f"   {kind:8} {what}   ({detail})")
        found.extend(uniq)
    return found


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="")
    ap.add_argument("--strict", action="store_true")
    ap.add_argument("--size", default="1280x720", help="screen size to lay out at, e.g. 854x480 (phone)")
    ap.add_argument("--dump", action="store_true", help="print every text on each screen")
    a = ap.parse_args()
    global DUMP, SIZE
    DUMP = a.dump
    SIZE = tuple(int(v) for v in a.size.lower().split("x"))
    only = [s.strip() for s in a.only.split(",") if s.strip()] or None
    found = run(only)
    kinds = {}
    for f in found:
        kinds[f[1]] = kinds.get(f[1], 0) + 1
    print("\nlayout audit:", len(found), "issues", dict(sorted(kinds.items())))
    return 1 if (a.strict and found) else 0


if __name__ == "__main__":
    sys.exit(main())
