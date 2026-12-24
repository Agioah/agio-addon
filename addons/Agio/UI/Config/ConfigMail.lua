-- Configuration window: Mail page: the auto refresh preference and the saved data of the mailbox (recent recipients,
-- account characters, cached friends). Each saved entry has its own remove icon; the recent recipients and the friends
-- cache have their own clear button.
-- Built by ConfigWindow through ConfigPages.Mail.Create(ctx): `ctx` carries the window helpers (theme, texts, the page
-- builder, CountMap, RefreshPage); `Create` returns the page builders by page key. The saved-data rows come from saved
-- data, so the page is rebuilt (ctx.RefreshPage) after each change.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
Agio.UI.ConfigPages = Agio.UI.ConfigPages or {}

local Page = {}
Agio.UI.ConfigPages.Mail = Page

---@param ctx table the window helpers (see ConfigWindow)
---@return { pages: table<string, fun(b: table, page: Frame, tracked: table)> }
function Page.Create(ctx)
	local CT = ctx.CT
	local pages = {}

	-- One saved entry: its label and its own remove icon (Agio.Kit.CreateIgnoreButton, the icon alone).
	local function EntryRow(b, label, tip, onRemove)
		b.ControlRow(label, function(row)
			local del = Agio.Kit.CreateIgnoreButton(row, 18, tip, onRemove)
			return { del }
		end)
	end

	pages["mail"] = function(b, page, tracked)
		if not Agio.db then Agio.Config.Init() end

		b.Section(CT("cfg_sec_mail"))
		b.Toggle(CT("cfg_mail_auto_over50"), "mailAutoRefreshOver50",
			function() return Agio.Config.Get("mailAutoRefreshOver50") == true end,
			function(v) Agio.Config.Set("mailAutoRefreshOver50", v) end, { hint = CT("cfg_mail_auto_help"), kw = "cfg_kw_mail" })

		b.Section(CT("cfg_sec_mail_saved"))

		-- 1. Recent recipients: Clear all (the group's button) and one remove icon per entry.
		local recents = type(Agio.db.mailRecents) == "table" and Agio.db.mailRecents or {}
		b.Action(CT("cfg_mail_recents") .. " (" .. tostring(#recents) .. ")", {
			{ label = CT("cfg_clear_all"), fn = function()
				Agio.db.mailRecents = {}
				ctx.RefreshPage("mail")
			end },
		}, { hint = CT("cfg_mail_recents_help") })
		if #recents == 0 then b.Note(CT("cfg_empty_list")) end
		for i = 1, #recents do
			EntryRow(b, tostring(recents[i]), CT("cfg_mail_recent_remove_tip"), function()
				table.remove(Agio.db.mailRecents, i)
				ctx.RefreshPage("mail")
			end)
		end

		-- 2. Account characters (Agio.Characters): one remove icon per character.
		local chars = (Agio.Characters and Agio.Characters.GetAll) and Agio.Characters.GetAll() or {}
		b.Section(CT("cfg_mail_chars") .. " (" .. tostring(#chars) .. ")")
		if #chars == 0 then b.Note(CT("cfg_empty_list")) end
		for i = 1, #chars do
			local ch = chars[i]
			local metaParts = {}
			if ch.realm and ch.realm ~= "" then metaParts[#metaParts + 1] = ch.realm end
			if ch.level then metaParts[#metaParts + 1] = "Nv." .. tostring(ch.level) end
			if ch.faction then metaParts[#metaParts + 1] = ch.faction end
			local label = ch.name
			if #metaParts > 0 then label = label .. " - " .. table.concat(metaParts, " - ") end
			EntryRow(b, label, CT("cfg_mail_char_remove_tip"), function()
				if Agio.Characters and Agio.Characters.Remove then
					Agio.Characters.Remove(ch.key)
				end
				ctx.RefreshPage("mail")
			end)
		end

		-- 3. Friends cache: the count and Clear cache.
		local friendCount = ctx.CountMap(Agio.db.mailFriendChars)
		b.Section(CT("cfg_mail_friends"))
		b.Action(CT("cfg_friends_count", friendCount), {
			{ label = CT("cfg_clear_cache"), fn = function()
				Agio.db.mailFriendChars = {}
				ctx.RefreshPage("mail")
			end },
		}, { hint = CT("cfg_mail_friends_help") })
	end

	return { pages = pages }
end

return Page
