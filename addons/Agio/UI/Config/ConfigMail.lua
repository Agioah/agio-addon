-- Configuration window: Mailbox page (docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md, "Mailbox page"): the auto refresh switch,
-- the market alt and what it receives, the ignored alt suggestions (each one restorable) and the saved data of the mailbox
-- (the 7-day history of every character, and the recent recipients), each with its own Clear behind a confirmation.
-- The account characters and the friends cache are not on this page; their saved data is left as it is.
-- Built by ConfigWindow through ConfigPages.Mail.Create(ctx): `ctx` carries the window helpers (theme, texts, the page
-- builder, RefreshPage, Confirm, FitButton); `Create` returns the page builders by page key. The rows come from saved data,
-- so the page is rebuilt (ctx.RefreshPage) after each change. The Agio_Mail rows exist only while that module is loaded.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
Agio.UI.ConfigPages = Agio.UI.ConfigPages or {}

local Page = {}
Agio.UI.ConfigPages.Mail = Page

-- An open Mailbox window follows a change made here at once (Agio_Mail/UI/MailPanel.lua listens to it).
local function NotifySettingsChanged()
	if not (Agio.Events and Agio.Events.Emit and Agio.Contracts and Agio.Contracts.EVENTS) then return end
	Agio.Events.Emit(Agio.Contracts.EVENTS.MAIL_SETTINGS_CHANGED)
end

-- The account characters that can receive mail (Agio.Characters.GetAlts leaves the connected character out; the
-- Alts.AltReachable rule drops the other realms and factions). Returns the sorted names and a set of them.
local function ReachableAltNames(Alts)
	local names, set = {}, {}
	if not (Alts and Agio.Characters and Agio.Characters.GetAlts) then return names, set end
	local ok, list = Agio.SafeCall("config", "mail.alts", Agio.Characters.GetAlts)
	if not ok or type(list) ~= "table" then return names, set end
	for i = 1, #list do
		local rec = list[i]
		if type(rec) == "table" and type(rec.name) == "string" and rec.name ~= "" and not set[rec.name] then
			if Alts.AltReachable(rec) then
				set[rec.name] = true
				names[#names + 1] = rec.name
			end
		end
	end
	table.sort(names)
	return names, set
end

---@param ctx table the window helpers (see ConfigWindow)
---@return { pages: table<string, fun(b: table, page: Frame, tracked: table)> }
function Page.Create(ctx)
	local CT = ctx.CT
	local pages = {}

	-- The market alt and what it receives. The stored alt stays the current value even when it cannot receive mail now:
	-- it is shown, but it cannot be picked again.
	local function BuildAlts(b, Alts)
		b.Section(CT("cfg_sec_mail_alts"), nil, "cfg_sec_mail_alts")
		local names, reachable = ReachableAltNames(Alts)
		local market = Alts.GetMarketAlt() or ""
		local values = { "" }
		for i = 1, #names do values[#values + 1] = names[i] end
		if market ~= "" and not reachable[market] then values[#values + 1] = market end

		b.Select(CT("cfg_mail_market"), nil, values,
			function(v) if v == "" then return CT("cfg_mail_market_none") end return v end,
			function() return Alts.GetMarketAlt() or "" end,
			function(v)
				Alts.SetMarketAlt(v ~= "" and v or nil)
				NotifySettingsChanged()
				ctx.RefreshPage("mail")
			end,
			{ hint = CT("cfg_mail_market_help"), kw = "cfg_kw_mail_alts", width = 230,
				isEnabledFn = function(v) return v == "" or reachable[v] == true end })

		-- What it receives is only meaningful with a market alt: without one the row is dimmed and cannot be opened.
		local scopeRow, scopeSel = b.Select(CT("cfg_mail_scope"), nil, Alts.MARKET_SCOPES,
			function(v) return CT(v == "sell" and "cfg_mail_scope_sell" or "cfg_mail_scope_comp") end,
			function() return Alts.GetMarketScope() end,
			function(v)
				Alts.SetMarketScope(v)
				NotifySettingsChanged()
			end,
			{ hint = CT("cfg_mail_scope_help"), kw = "cfg_kw_mail_alts", width = 230 })
		if scopeRow and scopeSel and market == "" then
			scopeSel:SetEnabled(false)
			scopeRow:SetAlpha(0.45)
		end
	end

	-- One row per ignored suggestion, each with its own Restore. There is no restore-all, and a restore shows no toast.
	local function BuildIgnored(b, Alts)
		local list = Alts.IgnoredSuggestions()
		b.Section(CT("cfg_sec_mail_ignored") .. " (" .. tostring(#list) .. ")", nil, "cfg_sec_mail_ignored")
		if #list == 0 then b.Note(CT("cfg_mail_sugg_empty")) end
		for i = 1, #list do
			local s = list[i]
			local label = (s.kind == "item") and Alts.ItemName(s.v) or tostring(s.v)
			local hint = CT(s.kind == "item" and "cfg_mail_sugg_item_for" or "cfg_mail_sugg_cat_for", s.alt)
			b.Action(label, {
				{ label = CT("cfg_mail_sugg_restore"), fn = function()
					Alts.RestoreSuggestion(s.alt, s.kind, s.v)
					NotifySettingsChanged()
					ctx.RefreshPage("mail")
				end },
			}, { hint = hint, kw = "cfg_kw_mail_ignored" })
		end
	end

	-- A saved-data row: its count in the label and a danger Clear button, disabled at 0. The row is a Custom block, so the
	-- search finds it by its label (without the count).
	local function CountRow(b, label, count, rowOpts, onClear)
		b.Custom(function(api)
			api.ControlRow(label .. " (" .. tostring(count) .. ")", function(row)
				local btn = Agio.Theme.Button.Create(row, {
					text = CT("cfg_mail_clear"), variant = "danger", height = 24, minWidth = 0,
					disabled = count == 0, onClick = onClear,
				})
				ctx.FitButton(btn, 0)
				return { btn }
			end, rowOpts)
		end, label, nil, rowOpts)
	end

	local function BuildSaved(b, History)
		b.Section(CT("cfg_sec_mail_saved"), nil, "cfg_sec_mail_saved")
		if History then
			local hist = History.CountAll()
			CountRow(b, CT("cfg_mail_hist"), hist, { hint = CT("cfg_mail_hist_help"), kw = "cfg_kw_mail_saved" }, function()
				ctx.Confirm(CT("cfg_mail_hist_clear_title"), CT("cfg_mail_hist_clear_msg"), CT("cfg_mail_clear"), function()
					local removed = History.ClearAll()
					Agio.Log("info", "config", "mail.history.clear", "Mailbox history cleared", { count = removed })
					NotifySettingsChanged()
					ctx.RefreshPage("mail")
				end)
			end)
		end

		local recents = type(Agio.db.mailRecents) == "table" and Agio.db.mailRecents or {}
		CountRow(b, CT("cfg_mail_recents_label"), #recents, { hint = CT("cfg_mail_recents_help"), kw = "cfg_kw_mail_saved" }, function()
			ctx.Confirm(CT("cfg_mail_rec_clear_title"), CT("cfg_mail_rec_clear_msg"), CT("cfg_mail_clear"), function()
				local removed = #(Agio.db.mailRecents or {})
				Agio.db.mailRecents = {}
				Agio.Log("info", "config", "mail.recents.clear", "Recent mail recipients cleared", { count = removed })
				NotifySettingsChanged()
				ctx.RefreshPage("mail")
			end)
		end)
	end

	pages["mail"] = function(b, page, tracked)
		if not Agio.db then Agio.Config.Init() end
		local Alts = Agio.MODULES and Agio.MODULES.MailAlts
		local History = Agio.MODULES and Agio.MODULES.MailHistory

		b.Section(CT("cfg_sec_mail"), nil, "cfg_sec_mail")
		b.Toggle(CT("cfg_mail_auto_over50"), "mailAutoRefreshOver50",
			function() return Agio.Config.Get("mailAutoRefreshOver50") == true end,
			function(v) Agio.Config.Set("mailAutoRefreshOver50", v) end, { hint = CT("cfg_mail_auto_help"), kw = "cfg_kw_mail" })

		-- The alts and their ignored suggestions are Agio_Mail's: without that module they are not built.
		if Alts then
			BuildAlts(b, Alts)
			BuildIgnored(b, Alts)
		end
		BuildSaved(b, History)
	end

	return { pages = pages }
end

return Page
