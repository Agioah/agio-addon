-- TopSellers: the rules of the Buy tab's "Más vendidos" list (docs/spec/03, "Buy tab: `Más vendidos` (top sellers)"). Pure:
-- no frame and no client API. The ranking comes from Agio.PriceEngine.GetTopSellers and the hidden test is passed in by
-- the view, so the list stays the same on every skin and in the offline tests.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local TopSellers = {}
Agio.MODULES.TopSellers = TopSellers

--- Rows the mode shows at once.
TopSellers.ROWS = 50

--- The first `count` entries of the ranking that `isHidden` does not hide, in ranking order. A hidden entry is skipped,
--- so the next one in the ranking takes its place. The ranking itself is never changed.
---@param ranking table[]
---@param isHidden fun(entry: table): boolean|nil
---@param count number|nil  defaults to ROWS
---@return table[]
function TopSellers.Visible(ranking, isHidden, count)
	local limit = math.max(0, math.floor(tonumber(count) or TopSellers.ROWS))
	local out = {}
	for i = 1, #ranking do
		if #out >= limit then
			break
		end
		local entry = ranking[i]
		if not (isHidden and isHidden(entry)) then
			out[#out + 1] = entry
		end
	end
	return out
end

return TopSellers
