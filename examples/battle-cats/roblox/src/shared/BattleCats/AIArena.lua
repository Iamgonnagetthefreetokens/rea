--[[
AI Arena (v11): computer players battling each other, with the same brain as the Cat vs Cat
opponents and Cat CPU (CatAI.lua).

  Exhibition - you pick both decks (or let each AI build one) and the AIs' levels / styles, then watch.
  AI League  - 32 to 256 generated AIs (every level and playing style, each with its own random deck)
               play a knockout tournament. Matches are simulated in the background; any match can
               be watched live instead, and because every match is seeded, watching it shows exactly
               the match the simulation would have played.

  local lg = AIArena.newLeague(64, seed, Data, Gacha)
  local m = AIArena.nextMatch(lg)                 -- { a = player, b = player, round, slot } or nil (finished)
  local sim = AIArena.start(lg, m, deps)          -- deps = { Battle, Config, Data, Versus }; sim.battle, sim.ais
  AIArena.run(sim, frames)                        -- steps; returns "a" / "b" when the match is over
  AIArena.finish(lg, m, winner)                   -- records it, moves the bracket on
  AIArena.styleTable(lg)                          -- win rates by style and by level

  Stage Trials - 16 to 200 generated AIs each try the same story stage with their own deck; see which
               levels and styles clear it, the fastest clear, and watch any attempt.
  local tr = AIArena.newTrials(50, seed, stage, Data, Gacha)
  local sim = AIArena.startTrial(tr, i, deps)  ->  AIArena.run(sim, frames)  ->  AIArena.finishTrial(tr, i, sim)
  AIArena.trialStats(tr)
]]
local function sibling(name)
	local ok, m = pcall(function() return require(script.Parent[name]) end)
	if ok and m then return m end
	return rawget(_G, name)
end
local Rng = sibling("Rng")
local CatAI = sibling("CatAI")

local AIArena = {}
AIArena.SIZES = { 32, 64, 128, 256 }
-- league matches: 3 minutes, then the tie-break (base health, then enemies defeated, then a seeded coin)
AIArena.TIME_LIMIT = 3 * 60 * 30
AIArena.BASE_HP = 60000

function AIArena.newLeague(n, seed, Data, Gacha)
	n = math.max(2, math.floor(tonumber(n) or 32))
	seed = math.floor(tonumber(seed) or 1)
	local players = CatAI.players(n, seed, Data, Gacha)
	for _, p in ipairs(players) do p.wins, p.losses, p.out = 0, 0, false end
	local order = {}
	for i = 1, n do order[i] = players[i] end
	Rng.shuffle(order, Rng.new(Rng.derive(seed, 5)))
	local lg = { n = n, seed = seed, players = players, round = 1, rounds = {}, done = false, champion = nil, played = 0, total = n - 1 }
	-- round 1 pairs (a bye if odd)
	local r1 = {}
	for i = 1, n, 2 do r1[#r1 + 1] = { a = order[i], b = order[i + 1], round = 1, slot = #r1 + 1 } end
	lg.rounds[1] = r1
	lg.roundCount = math.ceil(math.log(n) / math.log(2))
	return lg
end

function AIArena.roundName(lg, r)
	local left = lg.roundCount - r
	if left == 0 then return "Final" elseif left == 1 then return "Semi-finals" elseif left == 2 then return "Quarter-finals" end
	return "Round " .. r
end

-- the next match without a winner (nil when the league is over)
function AIArena.nextMatch(lg)
	if lg.done then return nil end
	local list = lg.rounds[lg.round]
	for _, m in ipairs(list) do
		if not m.winner then
			if not m.b then m.winner = m.a; m.bye = true
			else return m end
		end
	end
	-- round over: pair the winners
	local winners = {}
	for _, m in ipairs(list) do winners[#winners + 1] = m.winner end
	if #winners <= 1 then
		lg.done = true
		lg.champion = winners[1]
		return nil
	end
	lg.round = lg.round + 1
	local nr = {}
	for i = 1, #winners, 2 do nr[#nr + 1] = { a = winners[i], b = winners[i + 1], round = lg.round, slot = #nr + 1 } end
	lg.rounds[lg.round] = nr
	return AIArena.nextMatch(lg)
end

function AIArena.matchSeed(lg, m)
	return Rng.derive(lg.seed, m.round * 1000 + m.slot)
end

-- a ready battle between two AI players (a = cat side / left, b = enemy side / right)
-- spec = { a = { lineup, level, style }, b = { ... }, seed, rules }
function AIArena.startDuel(spec, deps)
	local seed = spec.seed or Rng.seed()
	local rules = spec.rules or { timeLimit = AIArena.TIME_LIMIT }
	local battle = deps.Versus.newBattle(deps.Battle, deps.Config, deps.Data, seed, spec.a.lineup, spec.b.lineup, rules, spec.baseHp or AIArena.BASE_HP)
	local ais = {
		a = CatAI.new(battle, "cat", { level = spec.a.level, style = spec.a.style, tweak = spec.a.tweak, rng = Rng.new(Rng.derive(seed, 11)) }),
		b = CatAI.new(battle, "enemy", { level = spec.b.level, style = spec.b.style, tweak = spec.b.tweak, rng = Rng.new(Rng.derive(seed, 12)) }),
	}
	return { battle = battle, ais = ais, seed = seed, frames = 0 }
end

function AIArena.start(lg, m, deps)
	local sim = AIArena.startDuel({ seed = AIArena.matchSeed(lg, m),
		a = { lineup = m.a.lineup, level = m.a.level, style = m.a.style },
		b = { lineup = m.b.lineup, level = m.b.level, style = m.b.style } }, deps)
	sim.match = m
	return sim
end

-- who won a finished battle: "a" (cat side) / "b"; a draw goes to more enemies defeated, then a seeded coin
function AIArena.winnerOf(sim)
	local b = sim.battle
	if b.result == "win" then return "a" elseif b.result == "lose" then return "b" end
	local ka, kb = b.killValue and b.killValue.cat or 0, b.killValue and b.killValue.enemy or 0
	if ka ~= kb then return (ka > kb) and "a" or "b" end
	return (sim.seed % 2 == 0) and "a" or "b"
end

-- step a match by up to `frames`; returns "a" / "b" once it is over
-- (a trial has no AI on side b, and gives up after sim.maxFrames)
function AIArena.run(sim, frames)
	local b = sim.battle
	local A, B = sim.ais.a, sim.ais.b
	for _ = 1, frames do
		if b.result then break end
		if sim.maxFrames and sim.frames >= sim.maxFrames then sim.timedOut = true; return "b" end
		A:step()
		if B then B:step() end
		b:step()
		sim.frames = sim.frames + 1
	end
	if b.result then return AIArena.winnerOf(sim) end
	return nil
end

---------------------------------------------------------------- Stage Trials
AIArena.TRIAL_SIZES = { 16, 50, 100, 200 }
AIArena.TRIAL_FRAMES = 6 * 60 * 30      -- 6 minutes of battle, then the attempt counts as failed

function AIArena.newTrials(n, seed, stage, Data, Gacha, info)
	n = math.max(1, math.floor(tonumber(n) or 16))
	seed = math.floor(tonumber(seed) or 1)
	return { n = n, seed = seed, stage = stage, info = info, players = CatAI.players(n, seed, Data, Gacha), results = {}, done = 0 }
end

function AIArena.startTrial(tr, i, deps)
	local p = tr.players[i]
	local seed = Rng.derive(tr.seed, 500 + i)
	local battle = deps.Battle.new({ config = deps.Config, data = deps.Data, stage = tr.stage, lineup = p.lineup,
		random = Rng.new(seed) })
	local ai = CatAI.new(battle, "cat", { level = p.level, style = p.style, rng = Rng.new(Rng.derive(seed, 11)) })
	return { battle = battle, ais = { a = ai }, seed = seed, frames = 0, maxFrames = AIArena.TRIAL_FRAMES, trial = i }
end

function AIArena.finishTrial(tr, i, sim)
	if tr.results[i] then return tr.results[i] end
	local won = sim.battle.result == "win"
	tr.results[i] = { won = won, frames = sim.frames, timedOut = sim.timedOut or false }
	tr.done = tr.done + 1
	return tr.results[i]
end

-- { cleared, tried, fastest = player, fastestFrames, styles = {...}, levels = {...} } (rows best first)
function AIArena.trialStats(tr)
	local out = { cleared = 0, tried = 0 }
	local function tally(keyOf, nameOf)
		local t, order = {}, {}
		for i, p in ipairs(tr.players) do
			local r = tr.results[i]
			if r then
				local k = keyOf(p)
				if not t[k] then t[k] = { key = k, name = nameOf(p), wins = 0, games = 0 }; order[#order + 1] = t[k] end
				t[k].games = t[k].games + 1
				if r.won then t[k].wins = t[k].wins + 1 end
			end
		end
		for _, r in ipairs(order) do r.rate = r.wins / r.games end
		table.sort(order, function(x, y) if x.rate ~= y.rate then return x.rate > y.rate end return tostring(x.key) < tostring(y.key) end)
		return order
	end
	for i, p in ipairs(tr.players) do
		local r = tr.results[i]
		if r then
			out.tried = out.tried + 1
			if r.won then
				out.cleared = out.cleared + 1
				if not out.fastestFrames or r.frames < out.fastestFrames then out.fastest, out.fastestFrames = p, r.frames end
			end
		end
	end
	out.styles = tally(function(p) return p.style end, function(p) return (CatAI.STYLES[p.style] or {}).name or p.style end)
	out.levels = tally(function(p) return p.level end, function(p) return (CatAI.LEVELS[p.level] or {}).name or ("Lv " .. p.level) end)
	return out
end

function AIArena.finish(lg, m, side)
	if m.winner then return end
	local w = (side == "a") and m.a or m.b
	local l = (side == "a") and m.b or m.a
	m.winner, m.loser = w, l
	w.wins = w.wins + 1
	l.losses = l.losses + 1
	l.out = true
	l.outRound = m.round
	lg.played = lg.played + 1
end

-- how each style / level did: { { key, name, wins, games, rate }, ... } best first
function AIArena.styleTable(lg)
	local function tally(keyOf, nameOf)
		local t, order = {}, {}
		for _, p in ipairs(lg.players) do
			local k = keyOf(p)
			if not t[k] then t[k] = { key = k, name = nameOf(p), wins = 0, games = 0, players = 0 }; order[#order + 1] = t[k] end
			t[k].wins = t[k].wins + p.wins
			t[k].games = t[k].games + p.wins + p.losses
			t[k].players = t[k].players + 1
		end
		for _, r in ipairs(order) do r.rate = (r.games > 0) and r.wins / r.games or 0 end
		table.sort(order, function(x, y) if x.rate ~= y.rate then return x.rate > y.rate end return tostring(x.key) < tostring(y.key) end)
		return order
	end
	local styles = tally(function(p) return p.style end, function(p) return (CatAI.STYLES[p.style] or {}).name or p.style end)
	local levels = tally(function(p) return p.level end, function(p) return (CatAI.LEVELS[p.level] or {}).name or ("Lv " .. p.level) end)
	return styles, levels
end

-- players still in, best record first
function AIArena.alive(lg)
	local out = {}
	for _, p in ipairs(lg.players) do if not p.out then out[#out + 1] = p end end
	table.sort(out, function(x, y) if x.wins ~= y.wins then return x.wins > y.wins end return x.id < y.id end)
	return out
end

return AIArena
