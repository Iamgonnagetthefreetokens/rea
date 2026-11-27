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
Config.BASE_MARGIN = 400          -- distance of each base from the stage edge
Config.SPEED_SCALE = 0.5          -- world units per frame per point of "speed"
Config.STAGE_TIME_SCALE = 2       -- stage CSV spawn timings are stored in half-frames

-- Player side
Config.CAT_BASE_HP = 8000
Config.DEFAULT_CAT_LEVEL = 20
Config.MAX_CAT_LEVEL = 50
Config.MAX_CATS_ON_FIELD = 50
Config.SPAWN_OFFSET = 60          -- cats appear this far in front of the cat base

-- Recharge: original raw value * 2 frames, minus the max-research reduction, floor 2 s
Config.RECHARGE_REDUCTION = 264
Config.RECHARGE_MIN = 60

-- Wallet ("Worker Cat") levels 1..8
Config.WALLET = {
	maxMoney   = { 500, 1000, 1500, 2000, 2500, 3000, 3500, 4000 },
	perFrame   = { 0.9, 1.25, 1.6, 1.95, 2.3, 2.65, 3.0, 3.35 },
	upgradeCost= { 100, 200, 300, 400, 500, 600, 700 },
}
Config.KILL_MONEY_SCALE = 1.0     -- money gained = enemy money drop * this

-- Cat Cannon
Config.CANNON_CHARGE_FRAMES = 900
Config.CANNON_DAMAGE = 600
Config.CANNON_RANGE = 1600        -- reaches this far from the cat base

-- Knockback
Config.KB_DISTANCE = 165
Config.KB_FRAMES = 11
Config.BOSS_SHOCK_RANGE = 2400    -- cats within this distance of the enemy base get pushed back
Config.DEATH_FRAMES = 18

-- Enemy base hits make the stage's boss/max-enemy rules apply as in the original
Config.MAX_ENEMIES_FALLBACK = 20

-- Visuals
Config.UNIT_HEIGHT = 0.14         -- placeholder unit height as a fraction of the battlefield height
Config.SPRITE_PX = 0.0017         -- real sprites: battlefield-height fraction per original art pixel
Config.SPRITE_MAX_HEIGHT = 0.85   -- cap for giant bosses
Config.SHOW_ABILITY_TEXT = true   -- pop-up text for crits, freezes, waves, barriers, ...
Config.BOSS_SCALE = 1.45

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
