extends Control

# Pre-battle menu: import any external agent strategy JSON or pick a built-in preset
# for Agent A and Agent B, validate weights before launch, then start the duel.

var a_path_label: Label
var a_info_label: Label
var b_path_label: Label
var b_info_label: Label
var status_label: Label
var start_button: Button

var a_preset_opt: OptionButton
var b_preset_opt: OptionButton
var series_opt: OptionButton
var seeds_edit: LineEdit
var card_a_tag: Label
var card_b_tag: Label

var a_path: String = ""
var b_path: String = ""
var a_slug: String = "alpha"
var b_slug: String = "beta"
var _selection_a: Dictionary = {}
var _selection_b: Dictionary = {}
var _available_slugs: Array[String] = []

var _file_dialog: FileDialog
var _import_target: String = "left"


func _ready() -> void:
	# King-of-the-hill mode: skip the menu and jump straight into the auto-battling arena.
	if OS.get_environment("DUEL_KING") == "1":
		call_deferred("_start_battle")
		return

	_available_slugs = StrategyIO.list_available_slugs()
	a_slug = StrategyIO.left_slug if StrategyIO.left_slug != "" else _env_slug("DUEL_LEFT", "alpha")
	b_slug = StrategyIO.right_slug if StrategyIO.right_slug != "" else _env_slug("DUEL_RIGHT", "beta")
	a_path = StrategyIO.left_strategy_path if StrategyIO.left_strategy_path != "" else StrategyIO.resolve_default_path(a_slug)
	b_path = StrategyIO.right_strategy_path if StrategyIO.right_strategy_path != "" else StrategyIO.resolve_default_path(b_slug)

	_build_ui()
	_setup_file_dialog()
	_refresh()


func _env_slug(key: String, fallback: String) -> String:
	var v: String = OS.get_environment(key).strip_edges().to_lower()
	return v if v != "" else fallback


func _setup_file_dialog() -> void:
	_file_dialog = FileDialog.new()
	_file_dialog.name = "ImportStrategyDialog"
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.title = "Import Agent Strategy (.json) or Script (.py)"
	_file_dialog.filters = PackedStringArray([
		"*.json, *.py ; Agent Strategy / Python Script",
		"*.json ; Strategy JSON / Script Manifest",
		"*.py ; Python Programmable Agent",
	])
	_file_dialog.min_size = Vector2i(680, 440)
	_file_dialog.file_selected.connect(_on_strategy_file_selected)
	add_child(_file_dialog)


func _open_import_dialog(side: String) -> void:
	_import_target = side
	_file_dialog.title = "Import Strategy JSON for AGENT %s" % ("A" if side == "left" else "B")
	var current_path := a_path if side == "left" else b_path
	if current_path != "" and not current_path.begins_with("res://"):
		var dir := current_path.get_base_dir()
		if dir != "" and DirAccess.dir_exists_absolute(dir):
			_file_dialog.current_dir = dir
	else:
		var exe_strat := OS.get_executable_path().get_base_dir().path_join("strategies")
		if DirAccess.dir_exists_absolute(exe_strat):
			_file_dialog.current_dir = exe_strat
	_file_dialog.popup_centered()


func _on_strategy_file_selected(selected_path: String) -> void:
	var check := StrategyIO.load_strategy_file(selected_path)
	if not check["ok"]:
		_set_status("Import failed: " + str(check["error"]), Color(1.0, 0.45, 0.4))
		return

	var imported_name := str(check["data"].get("agent", selected_path.get_file().get_basename())).to_lower()
	if _import_target == "left":
		a_path = selected_path
		a_slug = imported_name
	else:
		b_path = selected_path
		b_slug = imported_name

	var warns: Array = check["warnings"]
	if warns.is_empty():
		_set_status("Imported %s -> AGENT %s" % [selected_path.get_file(), "A" if _import_target == "left" else "B"], Color(0.55, 0.95, 0.7))
	else:
		_set_status("Imported with %d warning(s): %s" % [warns.size(), str(warns[0])], Color(1.0, 0.85, 0.4))
	_refresh()


func _on_preset_selected(index: int, side: String) -> void:
	if index < 0 or index >= _available_slugs.size():
		return
	var slug := _available_slugs[index]
	var path := StrategyIO.resolve_default_path(slug)
	if side == "left":
		a_slug = slug
		a_path = path
	else:
		b_slug = slug
		b_path = path
	_set_status("Loaded preset '%s' for AGENT %s" % [slug.to_upper(), "A" if side == "left" else "B"], Color(0.68, 0.82, 0.98))
	_refresh()


func _refresh() -> void:
	_selection_a = StrategyIO.load_strategy_file(a_path)
	_selection_b = StrategyIO.load_strategy_file(b_path)
	_update_card("A", a_path, _selection_a, card_a_tag, a_path_label, a_info_label, Color(0.55, 0.95, 0.7))
	_update_card("B", b_path, _selection_b, card_b_tag, b_path_label, b_info_label, Color(0.95, 0.75, 0.45))

	if start_button != null:
		start_button.disabled = not (_selection_a.ok and _selection_b.ok)


func _update_card(slot: String, path: String, res: Dictionary, tag_lbl: Label, path_lbl: Label, info_lbl: Label, accent: Color) -> void:
	var ok := bool(res["ok"])
	if ok:
		var data: Dictionary = res["data"]
		var agent_label := str(data.get("agent", slot)).to_upper()
		tag_lbl.text = "AGENT %s  (%s)" % [slot, agent_label]
		path_lbl.text = path.get_file() + "  [" + path + "]"
		path_lbl.modulate = accent
		var summary := StrategyIO.format_summary(data)
		var warns: Array = res["warnings"]
		if not warns.is_empty():
			summary += "\n! " + str(warns[0])
		info_lbl.text = summary
		info_lbl.modulate = Color(0.76, 0.82, 0.94)
	else:
		tag_lbl.text = "AGENT %s  (INVALID)" % slot
		path_lbl.text = "LOAD ERROR: " + path.get_file()
		path_lbl.modulate = Color(1.0, 0.45, 0.4)
		info_lbl.text = str(res["error"]) + "\nClick 'Import JSON...' to select a valid strategy file."
		info_lbl.modulate = Color(1.0, 0.65, 0.6)


func _set_status(msg: String, color: Color) -> void:
	if status_label != null:
		status_label.text = msg
		status_label.modulate = color


func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.055, 0.065, 0.105, 1.0)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var root_vbox := VBoxContainer.new()
	root_vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	root_vbox.add_theme_constant_override("separation", 14)
	add_child(root_vbox)

	var center := VBoxContainer.new()
	center.custom_minimum_size = Vector2(720, 0)
	center.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	center.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	center.add_theme_constant_override("separation", 14)
	root_vbox.add_child(center)

	var title := Label.new()
	title.text = "PRISM SHIFT  //  AGENT DUEL"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 30)
	title.modulate = Color(0.55, 0.88, 1.0)
	center.add_child(title)

	var sub := Label.new()
	sub.text = "10x20 Zero-Luck Lockstep Arena  •  Protocol v2 Perfect Info  •  Balanced 9-Bag  •  BO5 Multi-Seed Series"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.add_theme_font_size_override("font_size", 13)
	sub.modulate = Color(0.68, 0.74, 0.88)
	center.add_child(sub)

	var card_a := _bot_card("AGENT A", "left", a_slug, Color(0.55, 0.95, 0.7))
	card_a_tag = card_a[3]
	a_path_label = card_a[1]
	a_info_label = card_a[2]
	a_preset_opt = card_a[4]
	center.add_child(card_a[0])

	var card_b := _bot_card("AGENT B", "right", b_slug, Color(0.95, 0.75, 0.45))
	card_b_tag = card_b[3]
	b_path_label = card_b[1]
	b_info_label = card_b[2]
	b_preset_opt = card_b[4]
	center.add_child(card_b[0])

	var series_row := HBoxContainer.new()
	series_row.alignment = BoxContainer.ALIGNMENT_CENTER
	series_row.add_theme_constant_override("separation", 12)
	center.add_child(series_row)

	var series_lbl := Label.new()
	series_lbl.text = "Format:"
	series_lbl.add_theme_font_size_override("font_size", 13)
	series_lbl.modulate = Color(0.76, 0.82, 0.94)
	series_row.add_child(series_lbl)

	series_opt = OptionButton.new()
	series_opt.add_item("BO5 (First to 3)", 5)
	series_opt.add_item("BO3 (First to 2)", 3)
	series_opt.add_item("BO1 (Single Game)", 1)
	if StrategyIO.series_best_of == 3:
		series_opt.select(1)
	elif StrategyIO.series_best_of == 1:
		series_opt.select(2)
	else:
		series_opt.select(0)
	series_row.add_child(series_opt)

	var seeds_lbl := Label.new()
	seeds_lbl.text = "Seeds:"
	seeds_lbl.add_theme_font_size_override("font_size", 13)
	seeds_lbl.modulate = Color(0.76, 0.82, 0.94)
	series_row.add_child(seeds_lbl)

	seeds_edit = LineEdit.new()
	seeds_edit.custom_minimum_size = Vector2(310, 0)
	var seed_strs: PackedStringArray = PackedStringArray()
	for s in StrategyIO.series_seeds:
		seed_strs.append(str(s))
	seeds_edit.text = ", ".join(seed_strs)
	seeds_edit.placeholder_text = "12345, 23456, 34567, 45678, 56789"
	series_row.add_child(seeds_edit)

	status_label = Label.new()
	status_label.text = "Tip: Click 'Import Agent...' to load a .json strategy or .py programmable bot, or pick a preset."
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.add_theme_font_size_override("font_size", 12)
	status_label.modulate = Color(0.62, 0.70, 0.84)
	center.add_child(status_label)

	var start_row := HBoxContainer.new()
	start_row.alignment = BoxContainer.ALIGNMENT_CENTER
	start_row.add_theme_constant_override("separation", 16)
	center.add_child(start_row)

	start_button = _button("▶  START BATTLE", Callable(self, "_start_battle"))
	start_button.custom_minimum_size = Vector2(260, 50)
	start_button.add_theme_font_size_override("font_size", 20)
	start_row.add_child(start_button)

	var keys := Label.new()
	keys.text = "In battle: [1/2/3] speed  [Space] pause  [E] export review  [R] rematch  [M] mute"
	keys.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	keys.add_theme_font_size_override("font_size", 12)
	keys.modulate = Color(0.55, 0.6, 0.72)
	center.add_child(keys)


func _bot_card(tag: String, side: String, current_slug: String, accent: Color) -> Array:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.09, 0.11, 0.17, 1.0)
	sb.border_color = accent
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	panel.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	panel.add_child(vb)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	vb.add_child(header)

	var t := Label.new()
	t.text = tag
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.add_theme_font_size_override("font_size", 18)
	t.modulate = accent
	header.add_child(t)

	var opt := OptionButton.new()
	opt.custom_minimum_size = Vector2(120, 0)
	for i in range(_available_slugs.size()):
		var s := _available_slugs[i]
		opt.add_item("Preset: " + s.to_upper(), i)
		if s == current_slug:
			opt.select(i)
	opt.item_selected.connect(func(idx: int) -> void: _on_preset_selected(idx, side))
	header.add_child(opt)

	var import_btn := _button("Import Agent...", func() -> void: _open_import_dialog(side))
	header.add_child(import_btn)

	var reload_btn := _button("Reload", Callable(self, "_refresh"))
	header.add_child(reload_btn)

	var p := Label.new()
	p.name = "PathLabel"
	p.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	p.add_theme_font_size_override("font_size", 13)
	vb.add_child(p)

	var i_lbl := Label.new()
	i_lbl.name = "InfoLabel"
	i_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	i_lbl.add_theme_font_size_override("font_size", 12)
	i_lbl.modulate = Color(0.72, 0.78, 0.9)
	vb.add_child(i_lbl)
	return [panel, p, i_lbl, t, opt]


func _button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	return b


func _start_battle() -> void:
	if OS.get_environment("DUEL_KING") != "1" and not (_selection_a.ok and _selection_b.ok):
		_set_status("Both agents must have a valid strategy JSON before starting.", Color(1.0, 0.45, 0.4))
		return
	StrategyIO.left_selection = _selection_a
	StrategyIO.right_selection = _selection_b
	StrategyIO.left_strategy_path = a_path
	StrategyIO.right_strategy_path = b_path
	StrategyIO.left_slug = a_slug
	StrategyIO.right_slug = b_slug
	if series_opt != null:
		StrategyIO.series_best_of = series_opt.get_selected_id()
	if seeds_edit != null:
		var parsed_seeds := StrategyIO.parse_seeds_csv(seeds_edit.text)
		if not parsed_seeds.is_empty():
			StrategyIO.series_seeds = parsed_seeds
	get_tree().change_scene_to_file("res://scenes/Battle.tscn")
