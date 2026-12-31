local Agio = _G.Agio or {}
_G.Agio = Agio

-- Full Scan status of the Auction House window: the texts of the bottom progress bar and of the Full Scan button, and the
-- notice of every finished scan (a toast). The scanner owns the state (FULL_SCAN_STATE) and announces the end once
-- (FULL_SCAN_FINISHED); the window shows them. Nothing here covers or locks the window.
-- The bar shows the same texts whoever asked for the list; only the button's tooltip says that another addon is scanning.
local FullScan = {}
Agio.UI = Agio.UI or {}
Agio.UI.FullScanStatus = FullScan

local TEXT_NS = "fullscan"
local FINISHED_EVENT = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.FULL_SCAN_FINISHED) or "FULL_SCAN_FINISHED"
local PHASE_KEYS = {
	waiting = "phase_waiting",
	processing = "phase_processing",
	writing = "phase_writing",
	paused = "phase_paused",
}
local FINISH_NOTICES = {
	done = { key = "notice_done", kind = "success" },
	empty = { key = "notice_empty", kind = "info" },
	timeout = { key = "notice_timeout", kind = "warn" },
	failed = { key = "notice_failed", kind = "error" },
	cancelled = { key = "notice_cancelled", kind = "warn" },
}

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register(TEXT_NS, {
		phase_waiting = { es = "Descargando subastas del servidor...", en = "Downloading auctions from the server..." },
		phase_processing = { es = "Procesando subastas", en = "Processing auctions" },
		phase_writing = { es = "Guardando precios", en = "Saving prices" },
		phase_paused = { es = "En pausa (combate u operación)", en = "Paused (combat or an operation)" },
		phase_no_answer = { es = "Sin respuesta del servidor, esperando", en = "No answer from the server, waiting" },
		phase_page_scan = { es = "Leyendo por páginas...", en = "Reading page by page..." },
		button_idle = { es = "Full Scan", en = "Full Scan" },
		button_page_scan = { es = "Continuar", en = "Continue" },
		button_page_stop = { es = "Detener", en = "Stop" },
		tip_continue_closed_pages = {
			es = "El escaneo se cortó al cerrar la subasta. Continuar leerá por páginas.",
			en = "The scan was cut off when the Auction House closed. Continue will read by pages.",
		},
		tip_continue_timeout_pages = {
			es = "El servidor no respondió en %d s. Continuar leerá por páginas.",
			en = "The server did not answer in %d s. Continue will read by pages.",
		},
		tip_continue_pages = {
			es = "La lectura por páginas no llegó al final. Continuar empezará desde la primera página.",
			en = "The page scan did not reach the end. Continue will start from the first page.",
		},
		tip_scan = {
			es = "Lee todas las subastas de la casa abierta. Se puede repetir cada %d minutos.",
			en = "Reads every auction of the open house. It can be repeated every %d minutes.",
		},
		tip_keep_open = {
			es = "Deja la subasta abierta hasta que termine.",
			en = "Keep the Auction House open until it ends.",
		},
		tip_other_addon = {
			es = "Otro addon está escaneando. Agio usará el resultado.",
			en = "Another addon is scanning. Agio will use the result.",
		},
		tip_cooldown = { es = "Solo se puede repetir un Full Scan cada %d minutos.", en = "A Full Scan can only be repeated every %d minutes." },
		tip_again_in = { es = "Podrás escanear de nuevo en %s.", en = "You can scan again in %s." },
		time_minutes = { es = "%d min", en = "%d min" },
		time_under_minute = { es = "menos de 1 min", en = "less than 1 min" },
		start_started = { es = "Full Scan iniciado: descargando subastas...", en = "Full Scan started: downloading auctions..." },
		start_no_scanner = { es = "Escáner no disponible.", en = "Scanner not available." },
		start_sniper = { es = "Detén el Sniper antes de iniciar un Full Scan.", en = "Stop the Sniper before starting a Full Scan." },
		start_ah_closed = { es = "Abre la Casa de Subastas para iniciar un Full Scan.", en = "Open the Auction House to start a Full Scan." },
		start_busy = {
			es = "Espera a que termine la compra o publicación.",
			en = "Wait for the purchase or posting to finish.",
		},
		start_throttled = {
			es = "La subasta está ocupada. Inténtalo en un momento.",
			en = "The Auction House is busy. Try again in a moment.",
		},
		start_running = { es = "Ya hay un Full Scan en curso.", en = "A Full Scan is already running." },
		start_limited_account = {
			es = "El Full Scan no funciona con una cuenta de prueba.",
			en = "Full Scan does not work on a trial account.",
		},
		start_unsupported = { es = "Full Scan no está disponible en este cliente.", en = "Full Scan is not available on this client." },
		start_cooldown = { es = "Full Scan en enfriamiento (%d min).", en = "Full Scan is cooling down (%d min)." },
		notice_done = {
			es = "Full Scan terminado: %d objetos actualizados en %ds",
			en = "Full Scan finished: %d items updated in %ds",
		},
		notice_empty = {
			es = "Full Scan terminado: el servidor no devolvió subastas",
			en = "Full Scan finished: the server returned no auctions",
		},
		notice_timeout = {
			es = "Full Scan sin respuesta en %d s. Inténtalo más tarde.",
			en = "Full Scan: no answer in %d s. Try again later.",
		},
		notice_timeout_offer = {
			es = "Full Scan sin respuesta en %d s. Pulsa Continuar para leer por páginas.",
			en = "Full Scan: no answer in %d s. Press Continue to read by pages.",
		},
		notice_page_stopped = {
			es = "Lectura por páginas detenida. Se guardaron %d objetos (incompleta).",
			en = "Page scan stopped. %d items saved (incomplete).",
		},
		notice_page_done = {
			es = "Lectura por páginas terminada: %d objetos actualizados en %ds",
			en = "Page scan finished: %d items updated in %ds",
		},
		notice_page_timeout = {
			es = "Lectura por páginas detenida: el servidor no respondió. Se guardaron %d objetos (incompleta).",
			en = "Page scan stopped: the server did not answer. %d items saved (incomplete).",
		},
		notice_failed = { es = "No se pudo iniciar el Full Scan", en = "The Full Scan could not be started" },
		notice_cancelled = {
			es = "Full Scan cancelado. Quizá debas esperar %d min para otro.",
			en = "Full Scan cancelled. You may have to wait %d min for another.",
		},
	})
end

local function T(key, ...)
	return Agio.Strings and Agio.Strings.T(TEXT_NS, key, ...) or tostring(key)
end

-- Minutes of the cooldown that follows a scan: the label shows them while a scan runs (the cooldown that will apply).
---@return number
local function CooldownMinutes()
	local sec = (Agio.AuctionScanner and Agio.AuctionScanner.COOLDOWN_SEC) or 900
	return math.ceil(sec / 60)
end

-- True while the status is a scan in one of its phases (waiting, processing, writing or paused).
---@param status table
---@return boolean
local function Running(status)
	return PHASE_KEYS[status.state] ~= nil
end

-- The phase key a status shows: the no-answer wording for a slow own wait, else the wording of its phase.
---@param status table
---@return string
local function PhaseKey(status)
	if status.slow == true and status.state == "waiting" then
		return "phase_no_answer"
	end
	return PHASE_KEYS[status.state]
end

-- What the window's bottom progress bar shows for a scan status, or nil while the scan is idle (the bar hides). The bar
-- names the phase only, never a number: waiting is indeterminate; processing and writing fill to progress / total; paused
-- keeps its fill and names the state.
---@param status table|nil {state, source, slow, progress, total} as Scanner.GetFullScanStatus returns it
---@return table|nil view {indeterminate, label, progress, total}
function FullScan.BarView(status)
	if type(status) ~= "table" then
		return nil
	end
	if status.pageScan == "running" or status.pageScan == "paused" then
		local phase = status.pageScan == "paused" and T("phase_paused") or T("phase_page_scan")
		local total = math.max(0, tonumber(status.pageTotal) or 0)
		local progress = math.min(total, math.max(0, tonumber(status.pageProgress) or 0))
		return { indeterminate = total == 0, label = phase, progress = progress, total = total }
	end
	if not PHASE_KEYS[status.state] then
		return nil
	end
	local phase = T(PhaseKey(status))
	if status.state == "waiting" then
		return { indeterminate = true, label = phase, progress = 0, total = 0 }
	end
	local total = math.max(0, tonumber(status.total) or 0)
	local progress = math.min(total, math.max(0, tonumber(status.progress) or 0))
	return { indeterminate = false, label = phase, progress = progress, total = total }
end

-- True while the status is a scan in one of its live phases (waiting, processing, writing or paused). A nil/idle status
-- is false, and the cooldown after a finished scan is not a running scan.
---@param status table|nil
---@return boolean
function FullScan.IsRunning(status)
	if type(status) ~= "table" then
		return false
	end
	return Running(status) or status.pageScan == "running" or status.pageScan == "paused"
end

-- True while the bottom Full Scan button is disabled: a scan runs in any phase, another addon's list is on
-- its way, or the cooldown has not ended yet. A nil status (no scanner) leaves it enabled.
-- When offerPageScan or an active page scan is set, the button stays enabled so the player can start or stop it.
---@param status table|nil
---@return boolean
function FullScan.ButtonLocked(status)
	if type(status) ~= "table" then
		return false
	end
	if status.offerPageScan == true or status.pageScan == "running" or status.pageScan == "paused" then
		return false
	end
	return Running(status) or status.otherAddon == true or (status.remainingCooldown or 0) > 0
end

-- Label of the bottom Full Scan button: "Full Scan", "Continue" while the last scan of the open house is unfinished, or "Stop" while reading pages.
---@param status table|nil
---@return string
function FullScan.ButtonLabel(status)
	if type(status) == "table" then
		if status.pageScan == "running" or status.pageScan == "paused" then
			return T("button_page_stop")
		end
		if status.offerPageScan == true then
			return T("button_page_scan")
		end
	end
	return T("button_idle")
end

-- The minutes left of a wait as the tooltip words them: "12 min", or "less than 1 min" below one minute.
---@param sec number
---@return string
local function LeftText(sec)
	if sec < 60 then
		return T("time_under_minute")
	end
	return T("time_minutes", math.ceil(sec / 60))
end

-- The text of a refusal (a Scanner.CanFullScan reason) in the tooltip, or nil for a reason with no text.
---@param block string|number|nil
---@return string|nil
local function RefusalText(block)
	local refusal = Agio.Enums and Agio.Enums.PurchaseRefusal
	if block == "running" then
		return T("start_running")
	elseif block == "limited_account" then
		return T("start_limited_account")
	elseif block == "sniper" then
		return T("start_sniper")
	elseif block == "unsupported" then
		return T("start_unsupported")
	elseif refusal and block == refusal.AH_CLOSED then
		return T("start_ah_closed")
	elseif refusal and block == refusal.BUSY then
		return T("start_busy")
	elseif refusal and block == refusal.THROTTLED then
		return T("start_throttled")
	end
	return nil
end

-- Tooltip of the bottom Full Scan button, which shows while it is disabled too. A scan running: the running notice. A wait:
-- the rule (one Full Scan every CooldownMinutes) and the minutes left. Another refusal (`block`, as Scanner.CanFullScan
-- gives it) has its own text. Otherwise what the scan does, with the last scan line (`lastScan`, the footer's text).
---@param status table|nil {state, remainingCooldown} as Scanner.GetFullScanStatus returns it
---@param block string|number|nil the refusal Scanner.CanFullScan gives when the status shows no wait or run
---@param lastScan string|nil
---@return string
function FullScan.TooltipText(status, block, lastScan)
	if FullScan.IsRunning(status) then
		return T("start_running")
	end
	if block == "limited_account" then
		return T("start_limited_account")
	end
	local left = type(status) == "table" and (status.remainingCooldown or 0) or 0
	if left <= 0 and type(block) == "number" then
		left = block
	end
	if type(status) == "table" and status.offerPageScan == true then
		local text
		if status.unfinished == "closed" then
			text = T("tip_continue_closed_pages")
		elseif status.unfinished == "pages" then
			text = T("tip_continue_pages")
		else
			local secs = (Agio.AuctionScanner and Agio.AuctionScanner.TIMEOUT_SEC) or 120
			text = T("tip_continue_timeout_pages", secs)
		end
		if left > 0 then
			text = text .. "\n" .. T("tip_again_in", LeftText(left))
		end
		return text
	end
	if type(status) == "table" and status.otherAddon == true then
		local text = T("tip_other_addon")
		if left > 0 then
			text = text .. "\n" .. T("tip_again_in", LeftText(left))
		end
		return text
	end
	if left > 0 then
		return T("tip_cooldown", CooldownMinutes()) .. "\n" .. T("tip_again_in", LeftText(left))
	end
	local refusal = RefusalText(block)
	if refusal then
		return refusal
	end
	local text = T("tip_scan", CooldownMinutes()) .. "\n" .. T("tip_keep_open")
	if type(lastScan) == "string" and lastScan ~= "" then
		text = text .. "\n" .. lastScan
	end
	return text
end

-- Text and toast kind of the notice that ends a scan; nil for an outcome this module does not know.
---@param payload table {outcome, items, durationSec, source} as FULL_SCAN_FINISHED carries it
---@return string|nil message, string|nil kind
function FullScan.FinishNotice(payload)
	if type(payload) ~= "table" then
		return nil, nil
	end
	local spec = FINISH_NOTICES[payload.outcome]
	if not spec then
		return nil, nil
	end
	local message
	if payload.pageScan == true and payload.outcome == "cancelled" then
		local items = math.floor(tonumber(payload.items) or 0)
		message = T("notice_page_stopped", items)
	elseif payload.pageScan == true and payload.outcome == "failed" then
		local items = math.floor(tonumber(payload.items) or 0)
		message = T("notice_page_timeout", items)
		return message, "warn"
	elseif payload.pageScan == true and (payload.outcome == "done" or payload.outcome == "empty") then
		local items = math.floor(tonumber(payload.items) or 0)
		local secs = math.floor((tonumber(payload.durationSec) or 0) + 0.5)
		message = T("notice_page_done", items, secs)
	elseif payload.outcome == "done" then
		local items = math.floor(tonumber(payload.items) or 0)
		local secs = math.floor((tonumber(payload.durationSec) or 0) + 0.5)
		message = T(spec.key, items, secs)
	elseif payload.outcome == "timeout" then
		local secs = (Agio.AuctionScanner and Agio.AuctionScanner.TIMEOUT_SEC) or 120
		message = T(payload.offerPageScan == true and "notice_timeout_offer" or "notice_timeout", secs)
	elseif payload.outcome == "cancelled" then
		local leftSec = tonumber(payload.remainingCooldown)
		local mins = (leftSec and leftSec > 0) and math.ceil(leftSec / 60) or CooldownMinutes()
		message = T("notice_cancelled", mins)
	else
		message = T(spec.key)
	end
	return message, spec.kind
end

local function OnFinished(payload)
	local message, kind = FullScan.FinishNotice(payload)
	if not message then
		Agio.Log("warn", "ah", "fullscan.notice.unknown", "Full Scan finished with an unknown outcome", {
			outcome = tostring(type(payload) == "table" and payload.outcome or nil),
		})
		return
	end
	if Agio.Kit and type(Agio.Kit.Notify) == "function" then
		Agio.Kit.Notify(message, kind)
	end
end

if Agio.Events and Agio.Events.On then
	Agio.Events.On(FINISHED_EVENT, OnFinished)
end
