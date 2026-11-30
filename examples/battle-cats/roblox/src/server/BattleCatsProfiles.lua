--[[
Account profiles (v8): every player's real cats, teams, Cat Food and so on (Progression.lua).

The server owns the profiles: players ask for things over the RemoteFunction
ReplicatedStorage.BattleCatsProfile and the server checks and applies them with the same
Progression rules the client shows. Profiles are saved with DataStoreService (key "p_<UserId>")
when a player leaves, every few minutes, and when the server shuts down.

In Studio, turn on Game Settings > Security > "Enable Studio Access to API Services" to save
there too; without it (or if the DataStore is down) progress lasts for the session only and an
existing save is never overwritten.

  client -> server   InvokeServer(action, a, b, c, d)  ->  { ok, result, profile, community }
    "get"                                    the profile
    "pull", bannerIndex, 1|11, "food"|"ticket"
    "levelUp" | "evolve" | "starUp" | "ascend", catId
    "setTeam", index, slots, name  |  "useTeam", index
    "claim", kind, ...                       rewards (Progression.rewardFor)
    "community"                              claim the shared raid reward once the pool is beaten
    "powerUp", id                            (v10) Power Ups: base health, Cat Cannon, Worker Cat... (XP)
    "leaderboard"                            (v10) ranked ratings: { server = {...}, global = {...} }

Other server scripts: require(this).teamLineup(player), .award(player, reward)
]]
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BC = ReplicatedStorage:WaitForChild("BattleCats")
local Config = require(BC:WaitForChild("Config"))
local Battle = require(BC:WaitForChild("Battle"))
local UpgradeRules = require(BC:WaitForChild("UpgradeRules"))
local Progression = require(BC:WaitForChild("Progression"))
local DataFolder = BC:WaitForChild("Data")
local Data = { Cats = require(DataFolder:WaitForChild("Cats")), Enemies = require(DataFolder:WaitForChild("Enemies")),
	Chapters = require(DataFolder:WaitForChild("Chapters")) }   -- story rewards follow each stage's XP
local Gacha = DataFolder:FindFirstChild("Gacha") and require(DataFolder.Gacha) or { rates = { normal = { r = 7000, s = 2500, u = 500, l = 0 } }, banners = {} }
Progression.setup({ Data = Data, Config = Config, Gacha = Gacha, Battle = Battle, Rules = UpgradeRules })
local Rng = require(BC:WaitForChild("Rng"))
-- v11: Cat Combos in every battle (both server scripts share these modules)
local Combos = require(BC:WaitForChild("Combos"))
Battle.Combos = Combos.setup({ Data = Data, List = require(DataFolder:WaitForChild("Combos")) })
-- v12: CPU Farm / Bot Cups simulate whole battles on the server; let other players run in between
if Progression.Bots then Progression.Bots.setYield(function() task.wait() end) end

local Profiles = {}
Profiles.Progression = Progression

local AUTOSAVE = 180
local MAX_CALLS_PER_SECOND = 12

-- the DataStore (nil when it isn't available, e.g. Studio without API access)
local store, globalStore, rankStore
do
	local ok, DSS = pcall(function() return game:GetService("DataStoreService") end)
	if ok and DSS then
		pcall(function()
			store = DSS:GetDataStore("BattleCatsProfiles_v1")
			globalStore = DSS:GetDataStore("BattleCatsRaids_v1")
		end)
		-- v10: every player's ranked rating, sorted (the global leaderboard)
		pcall(function() rankStore = DSS:GetOrderedDataStore("BattleCatsRanked_v1") end)
	end
end

local cache = {}       -- player -> { profile, canSave, dirty, loading }
local calls = {}       -- player -> { window, count }

local function load(player)
	local key = "p_" .. tostring(player.UserId)
	if not store then return nil, false end
	for _ = 1, 3 do
		local ok, data = pcall(function() return store:GetAsync(key) end)
		if ok then return data, true end
		task.wait(1)
	end
	-- the DataStore is failing: play on, but never overwrite the real save
	return nil, false
end

local function entryOf(player)
	local e = cache[player]
	if e then
		-- another request is loading this profile: wait for it (at most ~15 s)
		local waited = 0
		while e.loading and waited < 15 do waited = waited + (task.wait(0.1) or 0.1) end
		if e.profile then return e end
		if cache[player] == e then cache[player] = nil end  -- that load failed: try again below
	end
	e = { loading = true }
	cache[player] = e
	local ok, err = pcall(function()
		local data, canSave = load(player)
		local okMigrate, migrated = pcall(Progression.migrate, data)
		e.profile = (data and okMigrate and migrated) or Progression.new()
		-- a save we couldn't read is never overwritten
		e.canSave = canSave and (data == nil or okMigrate)
		e.dirty = (data == nil)
	end)
	if not ok then
		warn("[BattleCats] profile load failed: " .. tostring(err))
		e.profile = e.profile or Progression.new()
		e.canSave = false
	end
	e.loading = false
	return e
end

local function save(player, e)
	e = e or cache[player]
	if not e or not e.profile or not e.canSave or not store then return false end
	local ok = pcall(function() store:SetAsync("p_" .. tostring(player.UserId), e.profile) end)
	if ok then e.dirty = false end
	return ok
end

function Profiles.get(player)
	return entryOf(player).profile
end

-- the active team as a battle lineup (Cat vs Cat team modes / Boss Rush)
function Profiles.teamLineup(player)
	return Progression.teamLineup(Profiles.get(player))
end

function Profiles.award(player, reward)
	local e = entryOf(player)
	local given = Progression.grant(e.profile, reward)
	e.dirty = true
	return given
end

---------------------------------------------------------------- the shared raid pool
-- every raider's damage this week, on this server plus (when DataStores work) every server
local community = { week = -1, damage = 0 }

local function communityNow()
	local week = Progression.weekNumber(os.time())
	if community.week ~= week then
		community.week, community.damage = week, 0
		if globalStore then
			pcall(function() community.damage = tonumber(globalStore:GetAsync("raid_" .. week)) or 0 end)
		end
	end
	local raid = Progression.raidOf(week)
	return { week = week, damage = community.damage, hp = Progression.COMMUNITY_HP, raid = raid.key, name = raid.name }
end

local function addCommunity(damage)
	communityNow()
	community.damage = community.damage + damage
	if globalStore then
		local week = community.week
		task.spawn(function()
			pcall(function()
				globalStore:UpdateAsync("raid_" .. week, function(old)
					local total = (tonumber(old) or 0) + damage
					community.damage = math.max(community.damage, total)
					return total
				end)
			end)
		end)
	end
end

Profiles.community = communityNow

---------------------------------------------------------------- ranked (v10)
local function pushRank(player, p)
	if not rankStore or not p.rank then return end
	local elo = math.floor(p.rank.elo)
	task.spawn(function() pcall(function() rankStore:SetAsync("u" .. tostring(player.UserId), elo) end) end)
end

-- an online ranked result (VersusServer): returns rating change, new rating
function Profiles.rankedResult(player, oppElo, result)
	local e = entryOf(player)
	local d, elo = Progression.rankedApply(e.profile, oppElo, result, Progression.ELO_K)
	e.dirty = true
	pushRank(player, e.profile)
	return d, elo
end

function Profiles.elo(player)
	local p = Profiles.get(player)
	return (p.rank and p.rank.elo) or Progression.ELO_START
end

local names = {}       -- userId -> display name (global board)
local globalBoard = { at = -1e9, list = {} }
local function leaderboard()
	local server = {}
	for player, e in pairs(cache) do
		if e.profile and e.profile.rank and player.Parent then
			server[#server + 1] = { name = player.DisplayName or player.Name, elo = e.profile.rank.elo, id = player.UserId }
		end
	end
	table.sort(server, function(a, b) return a.elo > b.elo end)
	if rankStore and os.clock() - globalBoard.at > 60 then
		globalBoard.at = os.clock()
		pcall(function()
			local page = rankStore:GetSortedAsync(false, 20):GetCurrentPage()
			local list = {}
			for _, item in ipairs(page) do
				local id = tonumber(tostring(item.key):sub(2))
				if id and not names[id] then
					local ok, n = pcall(function() return Players:GetNameFromUserIdAsync(id) end)
					names[id] = ok and n or ("Player " .. id)
				end
				list[#list + 1] = { name = names[id] or "?", elo = item.value, id = id }
			end
			globalBoard.list = list
		end)
	end
	return { server = server, global = globalBoard.list }
end
Profiles.leaderboard = leaderboard

---------------------------------------------------------------- remote
local remote = ReplicatedStorage:FindFirstChild(Progression.REMOTE)
if not remote then
	remote = Instance.new("RemoteFunction")
	remote.Name = Progression.REMOTE
	remote.Parent = ReplicatedStorage
end

local function handle(player, action, a, b, c, d)
	local now = os.clock()
	local cl = calls[player]
	if not cl or now - cl.window > 1 then cl = { window = now, count = 0 }; calls[player] = cl end
	cl.count = cl.count + 1
	if cl.count > (Profiles.MAX_CALLS_PER_SECOND or MAX_CALLS_PER_SECOND) then return { ok = false, result = "slow down" } end

	local e = entryOf(player)
	local p = e.profile
	if action == "get" then
		return { ok = true, profile = p, community = communityNow() }
	elseif action == "community" then
		local info = communityNow()
		local k = "c" .. info.week
		local contributed = false
		for key in pairs(p.raid.best) do
			if key:sub(1, #info.raid + 1) == info.raid .. ":" then contributed = true end
		end
		if info.damage < info.hp or not contributed or p.raid.done[k] then
			return { ok = false, result = "not yet", profile = p, community = info }
		end
		p.raid.done[k] = true
		e.dirty = true
		return { ok = true, result = Progression.grant(p, Progression.COMMUNITY_REWARD), profile = p, community = info }
	end
	if action == "leaderboard" then
		return { ok = true, result = leaderboard(), profile = p }
	end
	if type(action) ~= "string" then return { ok = false, result = "action" } end
	local ok, result = Progression.act(p, action, os.time(), Rng.fresh(), a, b, c, d)
	if ok then
		e.dirty = true
		if action == "claim" and a == "ranked" then pushRank(player, p) end
		if action == "claim" and a == "raid" then
			local tier = Progression.RAID_TIERS[math.floor(tonumber(b) or 0)]
			if tier then addCommunity(math.max(0, math.min(tier.hp, math.floor(tonumber(c) or 0)))) end
		end
		-- big moments are saved straight away
		if action == "pull" or action == "ascend" or action == "botNew" or action == "cupPlay" then task.spawn(save, player, e) end
	end
	return { ok = ok, result = result, profile = p, community = (action == "claim") and communityNow() or nil }
end

remote.OnServerInvoke = function(player, ...)
	local ok, res = pcall(handle, player, ...)
	if ok then return res end
	warn("BattleCatsProfiles: " .. tostring(res))
	return { ok = false, result = "error" }
end

Players.PlayerRemoving:Connect(function(player)
	local e = cache[player]
	if e and not e.loading then save(player, e) end
	cache[player] = nil
	calls[player] = nil
end)

local function autosave()
	for player, e in pairs(cache) do
		if e.dirty and not e.loading then task.spawn(save, player, e) end
	end
	task.delay(AUTOSAVE, autosave)
end
task.delay(AUTOSAVE, autosave)

pcall(function()
	game:BindToClose(function()
		for player, e in pairs(cache) do
			if not e.loading then save(player, e) end
		end
	end)
end)

return Profiles
