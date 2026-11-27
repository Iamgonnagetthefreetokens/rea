-- Image asset map. Empty by default: the game then draws its own placeholder
-- cats and enemies. Run `bc_roblox_assets.py` to render sprites from the game
-- files, upload them to Roblox and regenerate this file with real asset ids.
--
-- Entry format: { image = "rbxassetid://123" or "rbxthumb://...", w = px, h = px }
--   Cats["<catId>_<form>"]   battle sprite (form is 1-based)
--   CatIcons["<catId>_<form>"] deploy-button icon
--   Enemies[<enemyId>]       battle sprite
--   Backgrounds[<bgId>]      stage background
--   Atlases["<sprite key>"]  an uploaded copy of a sprite atlas PNG from assets/atlases
--                            (e.g. Atlases["c0_1"] = "rbxassetid://123"); used instead of the
--                            embedded pixels, so sprites work even without EditableImage
return {
	Atlases = {},
	Cats = {},
	CatIcons = {},
	Enemies = {},
	Backgrounds = {},
}
