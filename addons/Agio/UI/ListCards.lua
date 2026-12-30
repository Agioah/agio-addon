-- Cards of the ready-made shopping lists (Agio.PrebuiltLists): one card with a tick box per single list, and the card of the
-- dungeon lists with one chip per role. One component for the two windows that offer the lists: the lists step of the Welcome
-- (UI/Welcome.lua) and the Ready-made lists section of the settings (UI/Config/ConfigAH.lua).
-- The owner keeps which lists are picked (`isPicked`, `onPick`) and sets the cards in its page; this file draws them, lays out
-- their inside and shows their state. Texts: UI/WelcomeStrings.lua (namespace `welcome`).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
local Theme = Agio.Theme
local Text, Cards = Theme.Text, Theme.Cards

local ListCards = {}
Agio.UI.ListCards = ListCards

local CHIP_H = 26               -- a role chip's height (the prototype's .chip)
local CHIP_GAP = 6              -- between two chips, across and down
local LIST_CARD_X = 13          -- the text x of a list card (1 px border + 12 px)
local LABEL_LINE_H = 15.4       -- the 11 px label line of the prototype's .wl (1.4)
local ROW_TOP = 9
-- Between two cards, one under the other.
ListCards.ROW_GAP = 6

local function T(key, ...)
	return Agio.Strings.T("welcome", key, ...)
end

---@class AgioListCards
---@field singles { preset: table, card: AgioThemeCard }[] the lists with a card of their own, in catalog order
---@field roles { preset: table, chip: table, pick: function }[] the dungeon lists, one chip each, in catalog order
---@field dungeon AgioThemeCard|nil the card of the dungeon lists
---@field count FontString|nil
---@field hint FontString|nil
---@field opts table
local Methods = {}
Methods.__index = Methods

--- Builds the cards as children of `parent`; the owner places them (PlaceSingle, PlaceDungeon) and then calls Refresh.
---@param parent Frame
---@param opts { isPicked: (fun(key: string): boolean), onPick: fun(preset: table), counter: boolean|nil } `counter`: the dungeon
--- card also says how many lists are picked, with a hint
---@return AgioListCards
function ListCards.Create(parent, opts)
	local self = setmetatable({ singles = {}, roles = {}, opts = opts }, Methods)
	for _, preset in ipairs(Agio.PrebuiltLists and Agio.PrebuiltLists.Catalog() or {}) do
		local function Pick()
			opts.onPick(preset)
		end
		if preset.card == "dungeon" then
			self.roles[#self.roles + 1] = { preset = preset, pick = Pick }
		else
			local card = Cards.Create(parent, Pick)
			Text.SetComposed(card.title, function()
				return string.format("%s (%d)", T(preset.nameKey), #preset.items)
			end)
			card.body:SetText(T(preset.descKey))
			Cards.AddCheck(card)
			self.singles[#self.singles + 1] = { preset = preset, card = card }
		end
	end
	if #self.roles > 0 then
		local card = Cards.Create(parent, nil)
		card.title:SetText(T("s_lists_dungeon_title"))
		card.body:SetText(T("s_lists_dungeon_desc"))
		if opts.counter then
			self.count = Cards.Label(card, "dim", 11)
			self.hint = Cards.Label(card, "dim", 11, T("s_lists_roles_hint"))
		end
		for _, role in ipairs(self.roles) do
			role.chip = Theme.Button.Create(card, {
				text = T(role.preset.roleKey),
				role = "chip",
				height = CHIP_H,
				minWidth = 0,
				onClick = role.pick,
			})
		end
		self.dungeon = card
	end
	return self
end

--- How many dungeon lists are picked.
---@return number
function Methods:DungeonPicked()
	local n = 0
	for _, role in ipairs(self.roles) do
		if self.opts.isPicked(role.preset.key) then
			n = n + 1
		end
	end
	return n
end

function Methods:WriteCount()
	if self.count then
		Text.SetComposed(self.count, function()
			return string.format(T("s_lists_dungeon_picked"), self:DungeonPicked())
		end)
	end
end

--- Lays out the card of a single list at width `w`. Returns its height.
---@return number
function Methods:PlaceSingle(item, w)
	local h = Cards.Place(item.card, w, { x = LIST_CARD_X, top = ROW_TOP, gap = 2, bottom = ROW_TOP })
	Cards.SetHeight(item.card, h)
	return h
end

--- Lays out the dungeon card at width `w`: the description, the count and the hint when it has them, then the chips in rows
--- that wrap when they do not fit the card at the largest text size. Returns its height.
---@return number
function Methods:PlaceDungeon(w)
	local card = self.dungeon
	self:WriteCount()
	local cy = Cards.Place(card, w, { x = LIST_CARD_X, top = ROW_TOP, gap = 2, bottom = 0 }) + 8
	local innerW = w - 2 * LIST_CARD_X
	if self.count then
		Cards.At(self.count, card, LIST_CARD_X, cy, innerW)
		cy = cy + Cards.Lines(self.count) * LABEL_LINE_H + 2
		Cards.At(self.hint, card, LIST_CARD_X, cy, innerW)
		cy = cy + Cards.Lines(self.hint) * LABEL_LINE_H + 8
	end
	local x, rowY = LIST_CARD_X, cy
	for _, role in ipairs(self.roles) do
		local chipW = role.chip:GetWidth()
		if x > LIST_CARD_X and x + chipW > LIST_CARD_X + innerW then
			x = LIST_CARD_X
			rowY = rowY + CHIP_H + CHIP_GAP
		end
		role.chip:ClearAllPoints()
		role.chip:SetPoint("TOPLEFT", card, "TOPLEFT", x, -rowY)
		x = x + chipW + CHIP_GAP
	end
	local total = rowY + CHIP_H + ROW_TOP
	Cards.SetHeight(card, total)
	return total
end

--- Shows which lists are picked: the edge and the tick of the cards, the chips and the count.
function Methods:Refresh()
	for _, item in ipairs(self.singles) do
		local on = self.opts.isPicked(item.preset.key)
		Cards.SetSelected(item.card, on)
		Cards.SetCheck(item.card, on)
	end
	if self.dungeon then
		Cards.SetSelected(self.dungeon, self:DungeonPicked() > 0)
		self:WriteCount()
		for _, role in ipairs(self.roles) do
			role.chip._active = self.opts.isPicked(role.preset.key)
			role.chip:Restyle()
		end
	end
end
