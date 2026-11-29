-- Battle Cats (fan remake) tuning. All timings are in game frames (30 per second),
-- matching the original engine's logic rate.
local Config = {}

-- "Screen": the game fills the player's screen (2D ScreenGui).
-- "Arcade": the same 2D game is shown on an in-world arcade screen (SurfaceGui),
--           with the camera locked onto it. Gameplay is identical.
Config.DISPLAY_MODE = "Screen"

Config.FPS = 30
Config.MAX_STEPS_PER_RENDER = 8

-- World layout (game units, same scale as the original "range" values)
Config.BASE_MARGIN = 800          -- distance of each base from the stage edge (original: 800)
Config.SPAWN_BEHIND_BASE = 100    -- units appear this far behind their own base (original: 100)
Config.SPEED_SCALE = 0.5          -- world units per frame per point of "speed"
Config.STAGE_TIME_SCALE = 2       -- stage CSV spawn timings are stored in half-frames

-- Player side
Config.CAT_BASE_HP = 8000
Config.DEFAULT_CAT_LEVEL = 20
Config.MAX_CAT_LEVEL = 50
Config.MAX_CATS_ON_FIELD = 50

-- Recharge: original raw value * 2 frames, minus the max-research reduction, floor 2 s
Config.RECHARGE_REDUCTION = 264
Config.RECHARGE_MIN = 60

-- Upgrade screen / Catfruit Evolution (progress lasts for the play session)
Config.START_XP = 3000000         -- XP you start with (spent on Upgrade!! and evolving)
Config.START_CATFRUIT = 5         -- how many of every Catfruit you start with
Config.XP_REWARD_SCALE = 10       -- XP for winning a stage = the stage's XP value * this
Config.CATFRUIT_DROPS = 2         -- Catfruit found after each win (biased to what your lineup needs)

-- Wallet ("Worker Cat") levels 1..12
-- Levels 1-8 are the original's. Levels 9-12 are extra: the wallet keeps growing to 6000 (enough for
-- every Uber and Legend Rare), but the money speeds up by less each time.
Config.WALLET = {
	maxMoney   = { 500, 1000, 1500, 2000, 2500, 3000, 3500, 4000, 4500, 5000, 5500, 6000 },
	perFrame   = { 0.9, 1.25, 1.6, 1.95, 2.3, 2.65, 3.0, 3.35, 3.55, 3.72, 3.86, 3.97 },
	upgradeCost= { 100, 200, 300, 400, 500, 600, 700, 900, 1100, 1300, 1500 },
}
-- no cat costs more than a fully upgraded wallet holds, so every Uber (and the few pricier
-- Legend / Killer cats) can be deployed once the Worker Cat is maxed
Config.MAX_DEPLOY_COST = Config.WALLET.maxMoney[#Config.WALLET.maxMoney]
Config.KILL_MONEY_SCALE = 1.0     -- money gained = enemy money drop * this

-- Cat Cannon
Config.CANNON_CHARGE_FRAMES = 900
Config.SNIPER_FRAMES = 120           -- Sniper the Cat (battle item) fires every 4 seconds
Config.CANNON_DAMAGE = 600
Config.CANNON_RANGE = 1600        -- reaches this far from the cat base

-- Knockback
Config.KB_DISTANCE = 165
Config.KB_FRAMES = 11
Config.BOSS_SHOCK_RANGE = 2400    -- cats within this distance of the enemy base get pushed back
Config.DEATH_FRAMES = 30           -- the soul animation after a unit dies

-- Cat vs Cat
Config.VERSUS_KILL_MONEY = 0.5     -- defeating an opposing cat pays this share of its cost
Config.VERSUS_BACKGROUND = 0       -- battlefield background (the first Empire of Cats one)
Config.VERSUS_TIME_LIMIT = 30 * 60 * 5   -- frames (5 minutes); then the healthier base wins

-- Enemy base hits make the stage's boss/max-enemy rules apply as in the original
Config.MAX_ENEMIES_FALLBACK = 20

-- Visuals
Config.UNIT_SCALE = 1             -- size of cats and enemies (1 = original size)
Config.CAMERA_START_ZOOM = 0.35   -- 0 = zoomed in all the way, 1 = zoomed out all the way
Config.SHOW_ABILITY_TEXT = false  -- extra pop-up words for crits, freezes, ... (the original shows only its effect animations)
Config.SHOW_BASE_HP = true        -- HP numbers above the two bases

Config.TRAIT_COLORS = {
	red       = Color3 and Color3.fromRGB(214, 59, 59) or nil,
	black     = Color3 and Color3.fromRGB(45, 45, 52) or nil,
	metal     = Color3 and Color3.fromRGB(160, 168, 178) or nil,
	angel     = Color3 and Color3.fromRGB(255, 226, 120) or nil,
	alien     = Color3 and Color3.fromRGB(90, 190, 220) or nil,
	zombie    = Color3 and Color3.fromRGB(130, 90, 160) or nil,
	floating  = Color3 and Color3.fromRGB(120, 200, 110) or nil,
	traitless = Color3 and Color3.fromRGB(236, 214, 170) or nil,
}

-- Default lineup: the nine basic cats + Actress Cat
Config.DEFAULT_LINEUP = {
	{ 0, 1 }, { 1, 1 }, { 2, 1 }, { 3, 1 }, { 4, 1 },
	{ 5, 1 }, { 6, 1 }, { 7, 1 }, { 8, 1 }, { 9, 1 },
}

return Config
