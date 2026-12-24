-- Runs the UI smoke (scripts/ui_smoke.lua) for the three review looks: the reference colour of each skin, each with its own
-- navigation (noche with the tabs, obsidiana with the side bar, jade with the icon rail). Each run is its own process and is
-- checked against its own snapshot (tests/theme_snapshots/<variation>-<navigation>.txt). The other fifteen colours are
-- reviewed by hand in the prototype, never looped here. Exits with 1 when any run fails.
-- Usage, from addons/: luajit ../scripts/ui_smoke_all.lua [--write-snapshot]
local data = assert(loadfile("Agio/UI/Theme/TokensData.lua"))
local env = { Agio = {} }
env._G = env
setfenv(data, env)
data()
local themeData = assert(env.Agio.ThemeData, "TokensData.lua has no theme data")
local NAVIGATIONS = { "tabs", "side", "rail" }

local extra = ""
for i = 1, #arg do
	if arg[i] == "--write-snapshot" then
		extra = " --write-snapshot"
	end
end

-- One look per skin: the reference colour of the skin, in the skin order, with the navigation of its position.
local looks = {}
for i, skin in ipairs(themeData.skinOrder) do
	looks[#looks + 1] = { variation = themeData.skins[skin].reference, navigation = NAVIGATIONS[i] }
end
assert(#looks == 3, "three review looks, one per skin")

local failed = {}
for _, look in ipairs(looks) do
	local label = look.variation .. " " .. look.navigation
	print("== smoke " .. label)
	local ok, how, code = os.execute("luajit ../scripts/ui_smoke.lua " .. look.variation .. " " .. look.navigation .. extra)
	-- LuaJIT returns the status code as the first value (5.1 style) unless built with 5.2 compat.
	local success = (ok == 0) or (ok == true and (how == "exit" and code == 0))
	if not success then
		failed[#failed + 1] = label
	end
end
if #failed > 0 then
	print("smoke failed for: " .. table.concat(failed, ", "))
	os.exit(1)
end
print("smoke: " .. #looks .. " looks passed")
