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
		es = "Uso: /ag qa | all (pruebas cortas) | <codigo|nombre|nombre:codigo> [...] | stop | report | record [stop|report]",
		en = "Usage: /ag qa | all (short checks) | <code|name|name:code> [...] | stop | report | record [stop|report]",
	},
	rec_line = {
		es = "record [stop|report] - Graba el trafico de la Casa de Subastas (max 3000 lineas, 30 min).",
		en = "record [stop|report] - Records Auction House traffic (max 3000 lines, 30 min).",
	},
	rec_started = {
		es = "Grabacion iniciada. Usa /ag qa record stop para terminar.",
		en = "Recording started. Use /ag qa record stop to finish.",
	},
	rec_already_running = {
		es = "Ya hay una grabacion en curso. Usa /ag qa record stop para terminarla.",
		en = "A recording is already running. Use /ag qa record stop to stop it.",
	},
	rec_not_running = {
		es = "No hay ninguna grabacion activa.",
		en = "No active recording to stop.",
	},
	rec_stopped = {
		es = "Grabacion detenida y guardada (%d lineas).",
		en = "Recording stopped and saved (%d lines).",
	},
	rec_stopped_max_lines = {
		es = "Grabacion detenida al llegar al maximo (%d lineas).",
		en = "Recording stopped at maximum length (%d lines).",
	},
	rec_stopped_timeout = {
		es = "Grabacion detenida tras 30 minutos (%d lineas).",
		en = "Recording stopped after 30 minutes (%d lines).",
	},
	rec_none = {
		es = "No hay grabaciones guardadas todavia.",
		en = "No saved recordings yet.",
	},
	rec_usage = {
		es = "Uso: /ag qa record | stop | report",
		en = "Usage: /ag qa record | stop | report",
	},
	rec_report_opened = {
		es = "Grabacion abierta en la ventana (%d lineas).",
		en = "Recording opened in the report window (%d lines).",
	},
	report_opened = {
		es = "Reporte abierto en la ventana.",
		en = "Report opened in the report window.",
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
	open_ah_again = {
		es = "Abre la Casa de Subastas y escribe otra vez /ag qa %s.",
		en = "Open the Auction House and type /ag qa %s again.",
	},
	r_cooldown = {
		es = "El Full Scan sigue en espera (%d s). Luego abre la Casa de Subastas y escribe otra vez /ag qa %s.",
		en = "The Full Scan is still cooling down (%d s). Then open the Auction House and type /ag qa %s again.",
	},
	question_left = {
		es = "Quedó una pregunta abierta en Configuración; se canceló.",
		en = "A question was left open in the settings; it was cancelled.",
	},
	question_stuck = {
		es = "Hay una pregunta que no se pudo cerrar: no pulses su botón y escribe /reload.",
		en = "A question could not be closed: do not press its button, and type /reload.",
	},
	r_not_ticked = {
		es = "La lista no quedó marcada.",
		en = "The list did not get ticked.",
	},
	r_load_disabled = {
		es = "El botón para cargar está desactivado.",
		en = "The load button is disabled.",
	},
	r_nothing_loaded = {
		es = "No se cargó nada al pulsar el botón.",
		en = "Pressing the button loaded nothing.",
	},
	r_unexpected_question = {
		es = "Apareció una pregunta para una lista sin cambios.",
		en = "A question appeared for an untouched list.",
	},
	r_untouched_changed = {
		es = "La lista sin cambios cambió al cargarla.",
		en = "The untouched list changed when loaded.",
	},
	r_untouched_ok = {
		es = "Se cargó sin pregunta y la lista quedó igual.",
		en = "Loaded with no question and the list stayed equal.",
	},
	r_prepare = {
		es = "No se pudo preparar la copia de las listas.",
		en = "The copy of the lists could not be prepared.",
	},
	r_no_question = {
		es = "No apareció la pregunta para una lista cambiada.",
		en = "No question appeared for a changed list.",
	},
	r_cancel_open = {
		es = "Cancelar no cerró la pregunta.",
		en = "Cancel did not close the question.",
	},
	r_not_named = {
		es = "La pregunta no nombra la lista cambiada.",
		en = "The question does not name the changed list.",
	},
	r_named_others = {
		es = "La pregunta nombra una lista intacta o faltante.",
		en = "The question names an untouched or missing list.",
	},
	r_cancel_changed = {
		es = "Cancelar modificó las listas.",
		en = "Cancel changed the lists.",
	},
	r_changed_ok = {
		es = "La pregunta nombró solo la lista cambiada y cancelar dejó todo igual.",
		en = "The question named only the changed list and cancel kept all.",
	},
	wait_memory = {
		es = "Midiendo la memoria de Configuración; no toques la ventana.",
		en = "Measuring the memory of the settings; leave the window alone.",
	},
	r_page_closed = {
		es = "La página de Casa de Subastas no se abrió.",
		en = "The Auction House page did not open.",
	},
	r_no_memory = {
		es = "No se pudo leer la memoria.",
		en = "The memory could not be read.",
	},
	r_timeout = {
		es = "No terminó en %d s.",
		en = "It did not finish within %d s.",
	},
	close_now = {
		es = "Cierra ya la Casa de Subastas (antes de que llegue la lista).",
		en = "Close the Auction House now (before the list arrives).",
	},
	close_on_rows = {
		es = "Cierra la Casa de Subastas cuando lleguen las primeras filas.",
		en = "Close the Auction House when the first rows arrive.",
	},
	wait_browse = {
		es = "Comparando búsquedas; deja abierta la Casa de Subastas.",
		en = "Comparing searches; keep the Auction House open.",
	},
	r_no_start = {
		es = "El Full Scan no pudo empezar: %s.",
		en = "The Full Scan could not start: %s.",
	},
	r_scan_went_on = {
		es = "La Casa de Subastas se cerró y el escaneo siguió.",
		en = "The Auction House closed and the scan went on.",
	},
	r_list_first = {
		es = "La lista llegó antes de cerrar: no hay nada que comprobar.",
		en = "The list arrived before the close: nothing to check.",
	},
	r_closed_too_fast = {
		es = "Cerraste demasiado rápido para distinguir desde cuándo cuenta la espera.",
		en = "Closed too soon to tell when the wait started counting.",
	},
	r_cooldown_wrong = {
		es = "La espera no cuenta desde el inicio: quedan %d s, se esperaban %d s.",
		en = "The wait does not count from the start: %d s left, %d s expected.",
	},
	r_cooldown_ok = {
		es = "La espera cuenta desde el inicio (quedan %d s).",
		en = "The wait counts from the start (%d s left).",
	},
	r_no_end = {
		es = "La Casa de Subastas se cerró y el escaneo no terminó en %d s.",
		en = "The Auction House closed and the scan did not end within %d s.",
	},
	r_not_closed = {
		es = "No se cerró la Casa de Subastas en %d s.",
		en = "The Auction House was not closed within %d s.",
	},
	r_not_closed_in_time = {
		es = "El escaneo terminó antes de que cerraras la Casa de Subastas.",
		en = "The scan ended before the Auction House was closed.",
	},
	r_no_rows = {
		es = "Cerraste antes de que llegara ninguna fila.",
		en = "Closed before any row had arrived.",
	},
	r_scan_ended = {
		es = "El escaneo terminó sin lista (%s).",
		en = "The scan ended without a list (%s).",
	},
	r_list_complete = {
		es = "La lista ya había llegado entera al cerrar.",
		en = "The whole list had arrived at the close.",
	},
	r_marked_complete = {
		es = "Un escaneo parcial quedó marcado como completo.",
		en = "A partial scan was marked as complete.",
	},
	r_date_changed = {
		es = "Cambió la fecha del escaneo completo anterior.",
		en = "The date of the previous complete scan changed.",
	},
	r_partial_ok = {
		es = "El escaneo parcial no se marcó como completo y se conservó la fecha.",
		en = "The partial scan was not marked complete and the date was kept.",
	},
	r_browse_empty = {
		es = "Una de las dos formas de buscar no devolvió ningún objeto.",
		en = "One of the two ways of searching returned no item.",
	},
	r_browse_lost = {
		es = "Se perdieron %d respuestas: la comparación quedó incompleta.",
		en = "%d answers were lost: the comparison is incomplete.",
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
		es = "Compara una busqueda general paginada frente a busquedas por categoria; gratis, sin Full Scan ni compras. Dura hasta 10 min y solo corre con su nombre o código.",
		en = "Compares one empty paginated browse against top-level categories; free, no Full Scan or purchases. Takes up to 10 min and runs only by its own name or code.",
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
