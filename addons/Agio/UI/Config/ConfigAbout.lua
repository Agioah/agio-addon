-- Configuration window: About page ("about", pinned at the foot of the sidebar): the addon version (read only), the welcome
-- again, the Help section (the error report and the website, #262) and the reset of every preference (behind a confirmation). The page has no preference row, so its page reset is off.
-- Built by ConfigWindow through ConfigPages.About.Create(ctx): `ctx` carries the window helpers (theme, texts, the page
-- builder and ConfirmResetAll, the confirmed reset of every preference); `Create` returns the page builders by page key.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
Agio.UI.ConfigPages = Agio.UI.ConfigPages or {}

local Page = {}
Agio.UI.ConfigPages.About = Page

-- The report and the website of the Help section (#262). The dialogs are the shared Dialog component; the text is selected on
-- open and an edit puts it back, so the player copies it and cannot change it.
local function ReportLabels(CT)
	return {
		version = CT("cfg_rep_version"), client = CT("cfg_rep_client"), language = CT("cfg_rep_language"),
		skin = CT("cfg_rep_skin"), modules = CT("cfg_rep_modules"), others = CT("cfg_rep_others"), none = CT("cfg_rep_none"),
		errorsHeader = CT("cfg_rep_errors"), noErrors = CT("cfg_rep_no_errors"), errorLine = CT("cfg_rep_error_line"),
		hidden = CT("cfg_rep_hidden"), path = CT("cfg_rep_path"), imported = CT("cfg_rep_imported"), opening = CT("cfg_rep_opening"),
		selection = CT("cfg_rep_selection"),
		routes = { buy = CT("cfg_rep_route_buy"), browse = CT("cfg_rep_route_browse"), lists = CT("cfg_rep_route_lists") },
	}
end

-- Shows `value` in a read-only text area of the shared dialog, selected, with a Listo button.
---@param CT fun(key: string, ...): string
---@param title string
---@param body string|nil
---@param value string
---@param height number
---@param maxLetters number|nil
local function ShowText(CT, title, body, value, height, maxLetters)
	local dlg = Agio.Theme.Dialog.Show({
		title = title,
		body = body,
		text = { value = value, height = height, maxLetters = maxLetters, selectAll = true },
		ok = { text = CT("cfg_about_done") },
		cancel = false,
	})
	local area = dlg and dlg.text
	if area then
		-- Hooked, not replaced: the text area keeps its own script on OnTextChanged (its bar and placeholder).
		area:HookScript("OnTextChanged", function(self, userInput)
			if userInput and self:GetText() ~= value then
				self:SetText(value)
			end
		end)
	end
	return dlg
end

-- Opens the error report: built now from the client's facts (Agio.ErrorReport.Collect and Build). `facts` replaces the
-- client's facts (the QA catalog shows a sample report that way). A failure is logged by SafeCall and nothing opens.
---@return table|nil dialog the shown dialog, or nil
local function ShowReport(CT, facts)
	local ok, text = Agio.SafeCall("config", "about.report.build", function()
		local labels = ReportLabels(CT)
		return Agio.ErrorReport.Build(facts or Agio.ErrorReport.Collect(labels), labels)
	end)
	if not ok then
		return nil
	end
	return ShowText(CT, CT("cfg_about_report_title"), CT("cfg_about_report_body"), text, 380, Agio.ErrorReport.MAX_LETTERS)
end

-- Opens the website address, selected, so the player copies it with Ctrl+C.
---@return table dialog the shown dialog
local function ShowWebsite(CT)
	return ShowText(CT, CT("cfg_about_web_title"), nil, Agio.ErrorReport.WEBSITE, 34, nil)
end

-- The dialogs of the Help section, for the QA catalog (the same dialogs the rows open).
Page.ShowReport = ShowReport
Page.ShowWebsite = ShowWebsite

-- Opens the welcome window (Agio.Welcome). When it is not there the button does nothing, and that is logged at debug level.
local function OpenWelcome()
	local welcome = Agio.Welcome
	if not (welcome and type(welcome.Open) == "function") then
		Agio.Log("debug", "config", "about.welcome.missing", "Welcome window is not available: the button does nothing")
		return
	end
	Agio.SafeCall("config", "about.welcome.open", welcome.Open, "settings")
end

---@param ctx table the window helpers (see ConfigWindow)
---@return { pages: table<string, fun(b: table, page: Frame, tracked: table)> }
function Page.Create(ctx)
	local CT, Theme = ctx.CT, ctx.Theme
	local pages = {}

	pages["about"] = function(b)
		-- The version is the addon's own value (not a text): a read-only row, the value on the right. Its label is also its
		-- search text, so the row is shown in the search results.
		b.Section(CT("cfg_about_version_sec"), nil, "cfg_about_version_sec")
		local versionLabel = CT("cfg_about_version")
		b.Custom(function(api)
			api.ControlRow(versionLabel, function(row)
				local value = Theme.CreateText(row, "text", 11)
				value:SetText(tostring(Agio.VERSION or "?"))
				return { value }
			end, { hint = CT("cfg_about_version_help") })
		end, versionLabel)

		local function WelcomeStatusText()
			local st = Agio.Config and Agio.Config.Get and Agio.Config.Get("welcomeStatus")
			if type(st) ~= "table" or (st.state ~= "done" and st.state ~= "skipped") then
				return CT("cfg_about_welcome_pending")
			end
			local at = tonumber(st.at) or 0
			local day = type(_G.date) == "function" and _G.date("%d/%m", at) or tostring(at)
			return CT(st.state == "done" and "cfg_about_welcome_done" or "cfg_about_welcome_skipped", day)
		end
		-- The welcome status is the value of the row (done with its day, skipped with its day, or pending), left of the
		-- button that opens the welcome again.
		b.Section(CT("cfg_about_welcome_sec"), nil, "cfg_about_welcome_sec")
		local welcomeLabel = CT("cfg_about_welcome")
		b.Custom(function(api)
			api.ControlRow(welcomeLabel, function(row)
				local openBtn = ctx.SmallButton(row, CT("cfg_about_welcome_btn"), OpenWelcome)
				local status = Theme.CreateText(row, "dim", 11)
				status:SetText(WelcomeStatusText())
				return { status, openBtn }
			end, { hint = CT("cfg_about_welcome_help") })
		end, welcomeLabel)

		-- Help (#262): the error report (no request, no chat line, no pop-up by itself) and the website address.
		b.Section(CT("cfg_about_help_sec"), nil, "cfg_about_help_sec")
		b.Action(CT("cfg_about_report"), {
			{ label = CT("cfg_about_report_btn"), fn = function() ShowReport(CT) end },
		}, { hint = CT("cfg_about_report_help"), kw = "cfg_kw_report" })
		b.Action(CT("cfg_about_web"), {
			{ label = CT("cfg_about_web_btn"), fn = function() ShowWebsite(CT) end },
		}, { hint = CT("cfg_about_web_help"), kw = "cfg_kw_web" })

		b.Section(CT("cfg_about_start_sec"), nil, "cfg_about_start_sec")
		b.Action(CT("cfg_about_reset_all"), {
			{ label = CT("cfg_reset"), fn = function() ctx.ConfirmResetAll() end },
		}, { hint = CT("cfg_about_reset_help") })
	end

	return { pages = pages }
end

return Page
