-- Localized strings (es, en) for Agio_LiveTests (development only).
-- Neutral Spanish (no voseo) and English. Does not register into Agio.Strings so release texts stay untouched.

local _, LT = ...
LT = LT or {}

local Strings = {}
LT.Strings = Strings

local TABLE = {
	help_line = {
		es = " | /ag qa (pruebas en vivo)",
		en = " | /ag qa (live checks)",
	},
	list_header = {
		es = "Agio Live Tests (/ag qa):",
		en = "Agio Live Tests (/ag qa):",
	},
	list_groups = {
		es = "Grupos:",
		en = "Groups:",
	},
	list_usage = {
		es = "Uso: /ag qa | all | <codigo|nombre|nombre:codigo> [...] | stop | report",
		en = "Usage: /ag qa | all | <code|name|name:code> [...] | stop | report",
	},
	cost_free = {
		es = "gratis",
		en = "free",
	},
	cost_scan = {
		es = "turno Full Scan (15 min)",
		en = "Full Scan turn (15 min)",
	},
	last_none = {
		es = "sin ejecutar",
		en = "not run yet",
	},
	unknown_target = {
		es = "No se encontro '%s'.",
		en = "Unknown check or group '%s'.",
	},
	old_code_hint = {
		es = "Esa prueba tiene un codigo nuevo: %s (%s).",
		en = "That check has a new code: %s (%s).",
	},
	mismatch_target = {
		es = "El nombre y el codigo no coinciden: '%s' (actual: %s:%s). No se ejecuto nada.",
		en = "Name and code do not match: '%s' (current: %s:%s). Nothing ran.",
	},
	combat_refused = {
		es = "No se ejecutan pruebas en combate.",
		en = "Checks cannot run in combat.",
	},
	combat_stopped = {
		es = "Combate detectado: la ejecucion se detuvo y los datos fueron restaurados.",
		en = "Combat started: run stopped and data restored.",
	},
	already_running = {
		es = "Ya hay una ejecucion en curso. Usa /ag qa stop para detenerla.",
		en = "A run is already active. Use /ag qa stop to stop it.",
	},
	nothing_running = {
		es = "No hay ninguna ejecucion activa.",
		en = "No active run to stop.",
	},
	stopped = {
		es = "Ejecucion detenida y datos restaurados.",
		en = "Run stopped and data restored.",
	},
	confirm_scan = {
		es = "Esta prueba usa el turno de 15 minutos del Full Scan. Repite /ag qa %s en los proximos 30 s para empezar.",
		en = "This check uses up the 15-minute Full Scan turn. Repeat /ag qa %s within 30 s to start.",
	},
	open_ah_wait = {
		es = "Abre la Casa de Subastas para continuar con %s.",
		en = "Open the Auction House to continue %s.",
	},
	open_ah_resume = {
		es = "Cuando termine el tiempo de espera, abre la Casa de Subastas para continuar con %s.",
		en = "When the cooldown ends, open the Auction House to continue %s.",
	},
	fingerprint_fail = {
		es = "SEGURIDAD: la huella de AgioDB cambio durante la ejecucion.",
		en = "SAFETY: AgioDB fingerprint changed during the run.",
	},
	total_line = {
		es = "Total: %d ok, %d fallo, %d n/d, %d omitido (huella: %s).",
		en = "Total: %d pass, %d fail, %d n/a, %d skipped (fingerprint: %s).",
	},
	na_version = {
		es = "no disponible en esta version",
		en = "not available in this version",
	},
	no_runs = {
		es = "No hay ejecuciones guardadas todavia.",
		en = "No saved runs yet.",
	},
	report_title = {
		es = "Agio Live Tests - Reporte",
		en = "Agio Live Tests - Report",
	},
	report_hint = {
		es = "Pulsa Ctrl+C para copiar el reporte.",
		en = "Press Ctrl+C to copy the report.",
	},
	report_close = {
		es = "Cerrar",
		en = "Close",
	},
	status_pass = { es = "OK", en = "PASS" },
	status_fail = { es = "FALLO", en = "FAIL" },
	status_na = { es = "N/D", en = "N/A" },
	status_skipped = { es = "OMITIDO", en = "SKIPPED" },
	status_stopped = { es = "DETENIDO", en = "STOPPED" },
	desc_lists_untouched = {
		es = "Carga una lista predefinida sin cambios desde Configuracion; sin pregunta y sin cambios.",
		en = "Loads an untouched ready-made list via Configuration; no question and list stays equal.",
	},
	desc_lists_changed = {
		es = "Una lista con item agregado, una intacta y una faltante; solo nombra la cambiada y cancelar no cambia nada.",
		en = "One changed list, one untouched, one missing; question names only the changed one and cancel keeps all.",
	},
	desc_config_memory = {
		es = "Abre y cierra Configuracion (Subastas) 10 veces y mide memoria y cuadro mas largo.",
		en = "Opens and closes Configuration (Auction House) 10 times; measures memory growth and longest frame.",
	},
	desc_scan_waiting = {
		es = "Inicia Full Scan y cierra Subastas antes de recibir la lista; verifica espera de 15 min desde el inicio.",
		en = "Starts Full Scan and closes AH before the list arrives; verifies 15 min wait counts from start.",
	},
	desc_scan_arriving = {
		es = "Cierra Subastas al llegar las primeras filas; verifica que no se marque completo y conserve fecha previa.",
		en = "Closes AH when first rows arrive; verifies not marked complete and previous complete date kept.",
	},
	desc_browse_speed = {
		es = "Compara una busqueda general paginada frente a busquedas por categoria; gratis, sin Full Scan ni compras.",
		en = "Compares one empty paginated browse against top-level categories; free, no Full Scan or purchases.",
	},
	desc_group_lists = {
		es = "Todas las pruebas de listas predefinidas.",
		en = "All ready-made list checks.",
	},
	desc_group_memory = {
		es = "Pruebas de memoria de ventanas.",
		en = "Window memory checks.",
	},
	desc_group_scan = {
		es = "Pruebas guiadas de Full Scan (usan turno de 15 min).",
		en = "Guided Full Scan checks (use 15 min turn).",
	},
}

--- Returns the active language ("es" or "en") using Agio config when available.
---@return "es"|"en"
function Strings.Lang()
	local agio = _G.Agio
	local lang = nil
	if agio and agio.Config and type(agio.Config.Get) == "function" then
		local ok, val = pcall(agio.Config.Get, "uiLanguage")
		if ok and type(val) == "string" then
			lang = val
		end
	end
	if not lang and type(_G.GetLocale) == "function" then
		local ok, loc = pcall(_G.GetLocale)
		if ok and type(loc) == "string" then
			lang = loc
		end
	end
	if type(lang) == "string" and lang:sub(1, 2):lower() == "es" then
		return "es"
	end
	return "en"
end

---@param key string
---@param ... any
---@return string
function Strings.T(key, ...)
	local entry = TABLE[key]
	if not entry then
		return key
	end
	local text = entry[Strings.Lang()] or entry.en or key
	if select("#", ...) > 0 then
		return string.format(text, ...)
	end
	return text
end
