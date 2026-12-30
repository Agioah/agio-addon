-- The source of the Buy view as one text, for the tests that read it: the view and the files that hold its parts (#239). A test
-- that looks for a line finds it in whichever file holds it, and a test that forbids a line forbids it in every one of them.
--   local view = assert(loadfile("../tests/buy_view_source.lua"))()
local FILES = {
	"Agio_AH/UI/BuyView.lua",
	"Agio_AH/UI/BuyHeader.lua",
	"Agio_AH/UI/BuyFlipBar.lua",
	"Agio_AH/Modules/Buy/BuyQueries.lua",
}

local parts = {}
for i = 1, #FILES do
	local fh = assert(io.open(FILES[i], "rb"), "cannot open " .. FILES[i])
	parts[i] = fh:read("*a"):gsub("\r\n", "\n")
	fh:close()
end
return table.concat(parts, "\n")
