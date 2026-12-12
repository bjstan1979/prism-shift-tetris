class_name StrategyIO
extends RefCounted

# Cross-scene selected strategy & series state (populated by DuelMenu, consumed by Battle).
static var left_strategy_path: String = ""
static var right_strategy_path: String = ""
# Pin menu-validated JSON across scene changes and all games of a series.
static var left_selection: Dictionary = {}
static var right_selection: Dictionary = {}
static var left_slug: String = ""
static var right_slug: String = ""
static var series_best_of: int = 5
static var series_seeds: Array[int] = [12345, 23456, 34567, 45678, 56789]

const DEFAULT_SEEDS: Array[int] = [12345, 23456, 34567, 45678, 56789]
const MAX_STRATEGY_BYTES: int = 512 * 1024  # 512 KiB safety ceiling

const NUMERIC_WEIGHT_SPECS: Dictionary = {
	"w_clear": {"default": 28.0, "min": -1000.0, "max": 1000.0, "int": false},
	"w_chain": {"default": 80.0, "min": -1000.0, "max": 1000.0, "int": false},
	"w_line": {"default": 55.0, "min": -1000.0, "max": 1000.0, "int": false},
	"w_resonance": {"default": 60.0, "min": -1000.0, "max": 1000.0, "int": false},
	"w_adj": {"default": 4.5, "min": -500.0, "max": 500.0, "int": false},
	"w_height": {"default": -2.5, "min": -500.0, "max": 500.0, "int": false},
	"w_max_h": {"default": -6.0, "min": -500.0, "max": 500.0, "int": false},
	"w_holes": {"default": -18.0, "min": -500.0, "max": 500.0, "int": false},
	"w_bump": {"default": -2.0, "min": -500.0, "max": 500.0, "int": false},
	"w_purge": {"default": 85.0, "min": -1000.0, "max": 1000.0, "int": false},
	"hold_bonus_threshold": {"default": 8.0, "min": -1000.0, "max": 1000.0, "int": false},
	"nova_min_blocks": {"default": 10, "min": 1, "max": 200, "int": true},
	"lat_range": {"default": 5, "min": 1, "max": 9, "int": true},
}


static func clear_selection() -> void:
	left_selection = {}
	right_selection = {}
	left_strategy_path = ""
	right_strategy_path = ""
	left_slug = ""
	right_slug = ""


static func parse_seeds_csv(raw: String) -> Array[int]:
	var out: Array[int] = []
	for part in raw.split(",", false):
		var s := part.strip_edges()
		if s.is_valid_int():
			var v := int(s)
			if v != 0:
				out.append(v)
	return out


static func resolve_series_seeds(best_of: int, first_seed_override: int = 0) -> Array[int]:
	var count := clampi(best_of, 1, 9)
	if count % 2 == 0:
		count += 1
	var env_seeds := parse_seeds_csv(OS.get_environment("DUEL_SEEDS"))
	var base: Array[int] = env_seeds if not env_seeds.is_empty() else series_seeds.duplicate()
	if base.is_empty():
		base = DEFAULT_SEEDS.duplicate()
	if first_seed_override != 0:
		base[0] = first_seed_override
	var out: Array[int] = []
	for i in range(count):
		if i < base.size():
			out.append(base[i])
		else:
			out.append(base[0] + i * 11111)
	return out


static func resolve_default_path(slug: String) -> String:
	var clean_slug := slug.strip_edges().to_lower()
	if clean_slug == "":
		clean_slug = "alpha"
	var exe_dir := OS.get_executable_path().get_base_dir()
	var external := exe_dir.path_join("strategies").path_join(clean_slug + ".json")
	if exe_dir != "" and FileAccess.file_exists(external):
		return external
	var builtin := "res://strategies/%s.json" % clean_slug
	if FileAccess.file_exists(builtin):
		return builtin
	return external


static func list_available_slugs() -> Array[String]:
	var found: Dictionary = {}
	for base_slug in ["alpha", "beta", "gamma"]:
		if FileAccess.file_exists("res://strategies/%s.json" % base_slug):
			found[base_slug] = true
	var exe_dir := OS.get_executable_path().get_base_dir()
	var dirs: Array[String] = ["res://strategies"]
	if exe_dir != "":
		dirs.append(exe_dir.path_join("strategies"))
	for dpath in dirs:
		var d := DirAccess.open(dpath)
		if d == null:
			continue
		d.list_dir_begin()
		var fname := d.get_next()
		while fname != "":
			if not d.current_is_dir() and fname.to_lower().ends_with(".json"):
				var slug := fname.substr(0, fname.length() - 5).to_lower()
				if slug != "":
					found[slug] = true
			fname = d.get_next()
		d.list_dir_end()
	var slugs: Array[String] = []
	for k in found.keys():
		slugs.append(str(k))
	slugs.sort()
	return slugs


static func _default_python_exe() -> String:
	return "python" if OS.get_name() == "Windows" else "python3"


static func _resolve_script_arg(arg: String, base_dir: String) -> String:
	if arg == "" or arg.begins_with("-") or arg.is_absolute_path():
		return arg
	var candidate := base_dir.path_join(arg)
	if FileAccess.file_exists(candidate):
		return ProjectSettings.globalize_path(candidate) if candidate.begins_with("res://") else candidate
	return arg


static func load_strategy_file(path: String) -> Dictionary:
	var res := {
		"ok": false,
		"kind": "weights",
		"path": path,
		"data": {},
		"warnings": [] as Array[String],
		"error": "",
	}
	var trimmed := path.strip_edges()
	if trimmed == "":
		res["error"] = "Strategy path is empty."
		return res
	if not FileAccess.file_exists(trimmed):
		res["error"] = "File not found: " + trimmed
		return res

	# Direct Python programmable agent (.py)
	if trimmed.to_lower().ends_with(".py"):
		var abs_py := ProjectSettings.globalize_path(trimmed) if trimmed.begins_with("res://") else trimmed
		var fpy := FileAccess.open(trimmed, FileAccess.READ)
		if fpy == null:
			res["error"] = "Cannot open script file: " + trimmed
			return res
		var py_len := fpy.get_length()
		fpy.close()
		if py_len <= 0:
			res["error"] = "Python agent script is empty: " + trimmed
			return res
		var base_name := trimmed.get_file().get_basename().to_upper()
		res["ok"] = true
		res["kind"] = "script"
		res["data"] = {
			"type": "script",
			"agent": base_name,
			"model": "python-script",
			"executable": _default_python_exe(),
			"args": ["-u", abs_py],
			"timeout_ms": ExternalAgentBridge.DEFAULT_TIMEOUT_MS,
			"notes": "Programmable Python agent: " + trimmed.get_file(),
		}
		return res

	var f := FileAccess.open(trimmed, FileAccess.READ)
	if f == null:
		res["error"] = "Cannot open file (error %d): %s" % [FileAccess.get_open_error(), trimmed]
		return res
	var file_len := f.get_length()
	if file_len <= 0:
		f.close()
		res["error"] = "Strategy file is empty: " + trimmed
		return res
	if file_len > MAX_STRATEGY_BYTES:
		f.close()
		res["error"] = "Strategy file exceeds 512 KiB limit: " + trimmed
		return res
	var raw := f.get_as_text()
	f.close()

	var json := JSON.new()
	var parse_err := json.parse(raw)
	if parse_err != OK:
		res["error"] = "Invalid JSON at line %d: %s" % [json.get_error_line(), json.get_error_message()]
		return res
	var parsed = json.data
	if not (parsed is Dictionary):
		res["error"] = "Strategy JSON root must be an object ({...})."
		return res

	# Script manifest JSON: {"type": "script", "command": ["python3", "-u", "bot.py"], "timeout_ms": 250}
	if str(parsed.get("type", "")).strip_edges().to_lower() == "script":
		var sv := _validate_script_manifest(parsed, trimmed)
		if not sv["ok"]:
			res["error"] = sv["error"]
			return res
		res["ok"] = true
		res["kind"] = "script"
		res["data"] = sv["data"]
		res["warnings"] = sv["warnings"]
		return res

	var validated := validate_strategy_dict(parsed, trimmed.get_file().get_basename())
	if not validated["ok"]:
		res["error"] = validated["error"]
		return res

	res["ok"] = true
	res["kind"] = "weights"
	res["data"] = validated["data"]
	res["warnings"] = validated["warnings"]
	return res


static func _validate_script_manifest(raw: Dictionary, manifest_path: String) -> Dictionary:
	var warnings: Array[String] = []
	var cmd = raw.get("command", [])
	if not (cmd is Array) or cmd.is_empty():
		return {"ok": false, "data": {}, "warnings": warnings, "error": "Script manifest requires non-empty 'command' array."}
	for arg in cmd:
		if not arg is String:
			return {"ok": false, "data": {}, "warnings": warnings, "error": "Every command argument must be a string."}
	var exe := str(cmd[0]).strip_edges()
	if exe == "":
		return {"ok": false, "data": {}, "warnings": warnings, "error": "Script manifest 'command[0]' executable cannot be empty."}
	var base_dir := manifest_path.get_base_dir()
	exe = _resolve_script_arg(exe, base_dir)
	var args_out: Array[String] = []
	for i in range(1, cmd.size()):
		args_out.append(_resolve_script_arg(str(cmd[i]), base_dir))

	var tms := ExternalAgentBridge.DEFAULT_TIMEOUT_MS
	if raw.has("timeout_ms"):
		var tv = raw["timeout_ms"]
		if not (tv is int or tv is float) or not is_finite(tv):
			return {"ok": false, "data": {}, "warnings": warnings, "error": "'timeout_ms' must be a number."}
		var clamped := int(clampf(roundf(tv), ExternalAgentBridge.MIN_TIMEOUT_MS, ExternalAgentBridge.MAX_TIMEOUT_MS))
		if clamped != roundf(tv):
			warnings.append("timeout_ms (%s) clamped to [%d, %d] -> %d." % [
				str(tv), ExternalAgentBridge.MIN_TIMEOUT_MS, ExternalAgentBridge.MAX_TIMEOUT_MS, clamped
			])
		tms = clamped

	var fallback_name := manifest_path.get_file().get_basename().to_upper()
	var agent_name := str(raw.get("agent", fallback_name)).strip_edges()
	if agent_name == "":
		agent_name = fallback_name
	var model_name := str(raw.get("model", "external-script")).strip_edges()
	if model_name == "":
		model_name = "external-script"

	return {
		"ok": true,
		"data": {
			"type": "script",
			"agent": agent_name,
			"model": model_name,
			"executable": exe,
			"args": args_out,
			"timeout_ms": tms,
			"notes": str(raw.get("notes", "")),
		},
		"warnings": warnings,
		"error": "",
	}


static func validate_strategy_dict(raw: Dictionary, fallback_name: String = "CUSTOM") -> Dictionary:
	var warnings: Array[String] = []
	var sanitized: Dictionary = {}

	var agent_val = raw.get("agent", fallback_name.to_upper())
	var agent_str := str(agent_val).strip_edges() if (agent_val is String) else ""
	if agent_str == "":
		agent_str = fallback_name.to_upper() if fallback_name != "" else "CUSTOM"
		warnings.append("Missing or invalid 'agent' name; defaulted to '%s'." % agent_str)
	sanitized["agent"] = agent_str

	var model_val = raw.get("model", "custom")
	var model_str := str(model_val).strip_edges() if (model_val is String) else "custom"
	if model_str == "":
		model_str = "custom"
	sanitized["model"] = model_str

	var notes_val = raw.get("notes", "")
	sanitized["notes"] = str(notes_val) if (notes_val is String) else ""

	var recognized_weight_count := 0
	for key in NUMERIC_WEIGHT_SPECS.keys():
		var spec: Dictionary = NUMERIC_WEIGHT_SPECS[key]
		if not raw.has(key):
			sanitized[key] = spec["default"]
			warnings.append("Missing '%s'; defaulted to %s." % [key, str(spec["default"])])
			continue
		var v = raw[key]
		if not (v is int or v is float):
			return {
				"ok": false,
				"data": {},
				"warnings": warnings,
				"error": "Weight '%s' must be a number (got %s)." % [key, typeof(v)],
			}
		var fv := float(v)
		if is_nan(fv) or is_inf(fv):
			return {
				"ok": false,
				"data": {},
				"warnings": warnings,
				"error": "Weight '%s' must be a finite number." % key,
			}
		recognized_weight_count += 1
		var min_v := float(spec["min"])
		var max_v := float(spec["max"])
		var clamped := clampf(fv, min_v, max_v)
		if clamped != fv:
			warnings.append("Weight '%s' (%s) clamped to [%s, %s] -> %s." % [
				key, str(fv), str(min_v), str(max_v), str(clamped)
			])
		if bool(spec["int"]):
			sanitized[key] = int(round(clamped))
		else:
			sanitized[key] = clamped

	if recognized_weight_count == 0:
		return {
			"ok": false,
			"data": {},
			"warnings": warnings,
			"error": "Strategy JSON contains none of the recognized weight keys (e.g. w_clear, w_holes).",
		}

	return {
		"ok": true,
		"data": sanitized,
		"warnings": warnings,
		"error": "",
	}


static func format_summary(data: Dictionary) -> String:
	if str(data.get("type", "")) == "script":
		var exe := str(data.get("executable", "?"))
		var args_arr: Array = data.get("args", [])
		return "LOCAL PROGRAM  |  Only run trusted code  |  %dms\n%s" % [
			int(data.get("timeout_ms", ExternalAgentBridge.DEFAULT_TIMEOUT_MS)),
			JSON.stringify([exe] + args_arr),
		]
	return "%s  |  %s\nchain=%s  clear=%s  res=%s  holes=%s  max_h=%s  nova=%s" % [
		str(data.get("agent", "?")),
		str(data.get("model", "?")),
		str(data.get("w_chain", "?")),
		str(data.get("w_clear", "?")),
		str(data.get("w_resonance", "?")),
		str(data.get("w_holes", "?")),
		str(data.get("w_max_h", "?")),
		str(data.get("nova_min_blocks", "?")),
	]


static func sanitize_filename_part(text: String) -> String:
	var out := ""
	for i in range(text.length()):
		var ch := text.substr(i, 1)
		var code := ch.unicode_at(0)
		var is_alnum := (
			(code >= 48 and code <= 57) or
			(code >= 65 and code <= 90) or
			(code >= 97 and code <= 122) or
			ch == "_" or ch == "-"
		)
		out += ch if is_alnum else "_"
	out = out.strip_edges()
	return out if out != "" else "AGENT"


static func suggest_review_filename(left_name: String, right_name: String, seed_val: int, best_of: int = 1) -> String:
	var ts := Time.get_datetime_string_from_system().replace(":", "").replace("-", "").replace("T", "_")
	var l := sanitize_filename_part(left_name)
	var r := sanitize_filename_part(right_name)
	var prefix := "prism_bo%d" % best_of if best_of > 1 else "prism_review"
	return "%s_%s_vs_%s_seed%d_%s.json" % [prefix, l, r, seed_val, ts]


static func export_report_file(report: Dictionary, target_path: String) -> Dictionary:
	var trimmed := target_path.strip_edges()
	if trimmed == "":
		return {"ok": false, "path": "", "error": "Export path is empty.", "bytes": 0}
	if not trimmed.to_lower().ends_with(".json"):
		trimmed += ".json"
	var parent_dir := trimmed.get_base_dir()
	if parent_dir != "" and not parent_dir.begins_with("res://"):
		var mk_err := DirAccess.make_dir_recursive_absolute(parent_dir)
		if mk_err != OK and mk_err != ERR_ALREADY_EXISTS:
			return {
				"ok": false,
				"path": trimmed,
				"error": "Cannot create directory '%s' (error %d)." % [parent_dir, mk_err],
				"bytes": 0,
			}
	var payload := JSON.stringify(report, "  ")
	var f := FileAccess.open(trimmed, FileAccess.WRITE)
	if f == null:
		return {
			"ok": false,
			"path": trimmed,
			"error": "Cannot write file '%s' (error %d)." % [trimmed, FileAccess.get_open_error()],
			"bytes": 0,
		}
	var wrote := f.store_string(payload)
	f.flush()
	var write_error := f.get_error()
	f.close()
	if not wrote or write_error != OK:
		return {"ok": false, "path": trimmed, "error": "Report write failed.", "bytes": 0}
	return {
		"ok": true,
		"path": trimmed,
		"error": "",
		"bytes": payload.to_utf8_buffer().size(),
	}
