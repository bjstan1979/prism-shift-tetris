extends Control

const BASE_FALL_INTERVAL: float = 0.72
const MIN_FALL_INTERVAL: float = 0.08
const BASE_AI_STEP_INTERVAL: float = 0.065

@onready var audio: AudioSynth = $AudioSynth

@onready var left_board_view: BoardView = %LeftBoardView
@onready var right_board_view: BoardView = %RightBoardView
@onready var left_next_preview: PiecePreview = %LeftNextPreview
@onready var right_next_preview: PiecePreview = %RightNextPreview
@onready var left_hold_preview: PiecePreview = %LeftHoldPreview
@onready var right_hold_preview: PiecePreview = %RightHoldPreview

@onready var left_name_label: Label = %LeftNameLabel
@onready var right_name_label: Label = %RightNameLabel
@onready var left_status_label: Label = %LeftStatusLabel
@onready var right_status_label: Label = %RightStatusLabel
@onready var left_score_label: Label = %LeftScoreLabel
@onready var right_score_label: Label = %RightScoreLabel
@onready var left_level_label: Label = %LeftLevelLabel
@onready var right_level_label: Label = %RightLevelLabel
@onready var left_chain_label: Label = %LeftChainLabel
@onready var right_chain_label: Label = %RightChainLabel
@onready var left_gravity_label: Label = %LeftGravityLabel
@onready var right_gravity_label: Label = %RightGravityLabel
@onready var left_nova_bar: ProgressBar = %LeftNovaBar
@onready var right_nova_bar: ProgressBar = %RightNovaBar

@onready var match_status_label: Label = %MatchStatusLabel
@onready var timer_label: Label = %TimerLabel
@onready var attack_feed_label: Label = %AttackFeedLabel
@onready var speed_button: Button = %SpeedButton
@onready var pause_button: Button = %PauseButton
@onready var restart_button: Button = %RestartButton
@onready var mute_button: Button = %MuteButton
@onready var export_review_button: Button = %ExportReviewButton
@onready var menu_button: Button = %MenuButton

@onready var overlay_panel: PanelContainer = %OverlayPanel
@onready var overlay_title: Label = %OverlayTitle
@onready var overlay_subtitle: Label = %OverlaySubtitle
@onready var overlay_export_button: Button = %OverlayExportButton
@onready var overlay_rematch_button: Button = %OverlayRematchButton
@onready var overlay_menu_button: Button = %OverlayMenuButton

var left_board: BattleBoard
var right_board: BattleBoard
var left_agent: BattleAgent
var right_agent: BattleAgent

var left_fall_timer: float = 0.0
var right_fall_timer: float = 0.0
var left_ai_timer: float = 0.0
var right_ai_timer: float = 0.0

var match_elapsed: float = 0.0
var sim_elapsed: float = 0.0
var speed_levels: Array[float] = [1.0, 2.0, 4.0]
var speed_idx: int = 1
var is_paused: bool = false
var is_match_over: bool = false
var is_series_over: bool = false

var left_slug: String = "alpha"
var right_slug: String = "beta"
var left_strategy_path: String = ""
var right_strategy_path: String = ""
var current_seed: int = 0
var last_report: Dictionary = {}
var _export_dialog: FileDialog = null
var _paused_by_export: bool = false

# --- Multi-seed Series (BO5 by default) ---
var series_best_of: int = 5
var series_target_wins: int = 3
var series_seeds: Array[int] = []
var series_game_idx: int = 0
var series_wins: Dictionary = {"left": 0, "right": 0, "draw": 0}
var series_games: Array = []
var series_winner_side: String = ""

# --- King of the Hill mode (DUEL_KING=1) ---
var king_mode: bool = false
var king_roster: Array[String] = ["alpha", "beta", "gamma"]
var king_wins: Dictionary = {"alpha": 0, "beta": 0, "gamma": 0}
var king_champion: String = "alpha"
var king_challenger: String = "beta"
var king_round: int = 1
var king_history: Array = []
var king_board_label: Label = null
var king_streak_holder: String = ""
var king_streak: int = 0
var king_crown_target: int = 5
var king_crowned: bool = false

var duel_round: int = 1
var duel_out_dir: String = ""
var _fixed_seed: int = 0


func _ready() -> void:
	randomize()
	left_board_view.configure_grid(GameData.GRID_WIDTH, GameData.GRID_HEIGHT, 24.0, 14.0, false)
	right_board_view.configure_grid(GameData.GRID_WIDTH, GameData.GRID_HEIGHT, 24.0, 14.0, false)

	left_slug = StrategyIO.left_slug if StrategyIO.left_slug != "" else _env_slug("DUEL_LEFT", "alpha")
	right_slug = StrategyIO.right_slug if StrategyIO.right_slug != "" else _env_slug("DUEL_RIGHT", "beta")
	king_mode = OS.get_environment("DUEL_KING") == "1"
	if king_mode:
		left_slug = king_champion
		right_slug = king_challenger
		left_strategy_path = _resolve_strategy_path(left_slug)
		right_strategy_path = _resolve_strategy_path(right_slug)
	else:
		left_strategy_path = StrategyIO.left_strategy_path if StrategyIO.left_strategy_path != "" else _resolve_strategy_path(left_slug)
		right_strategy_path = StrategyIO.right_strategy_path if StrategyIO.right_strategy_path != "" else _resolve_strategy_path(right_slug)

	left_board = BattleBoard.new()
	right_board = BattleBoard.new()
	left_agent = BattleAgent.new("AGENT " + left_slug.to_upper(), "combo")
	right_agent = BattleAgent.new("AGENT " + right_slug.to_upper(), "combo")
	left_agent.set_strategy_path(left_strategy_path)
	right_agent.set_strategy_path(right_strategy_path)

	_load_round_from_env()
	if king_mode:
		series_best_of = 1
		series_target_wins = 1
		speed_idx = 2
		_king_build_hud()
	else:
		var bo_env := OS.get_environment("DUEL_BEST_OF").strip_edges()
		if bo_env != "" and bo_env.is_valid_int():
			series_best_of = clampi(int(bo_env), 1, 9)
		else:
			series_best_of = clampi(StrategyIO.series_best_of, 1, 9)
		if series_best_of % 2 == 0:
			series_best_of += 1
		series_target_wins = int(series_best_of / 2) + 1

	speed_button.pressed.connect(_cycle_speed)
	_set_speed(speed_idx)
	pause_button.pressed.connect(_toggle_pause)
	restart_button.pressed.connect(_start_new_series)
	mute_button.pressed.connect(_toggle_mute)
	export_review_button.pressed.connect(_open_export_review_dialog)
	menu_button.pressed.connect(_back_to_menu)
	overlay_export_button.pressed.connect(_open_export_review_dialog)
	overlay_rematch_button.pressed.connect(_on_overlay_rematch_pressed)
	overlay_menu_button.pressed.connect(_back_to_menu)
	_setup_export_dialog()

	_start_new_series()


func _exit_tree() -> void:
	if left_agent != null:
		left_agent.shutdown()
	if right_agent != null:
		right_agent.shutdown()


func _env_slug(key: String, fallback: String) -> String:
	var v: String = OS.get_environment(key).strip_edges().to_lower()
	return v if v != "" else fallback


func _resolve_strategy_path(slug: String) -> String:
	return StrategyIO.resolve_default_path(slug)


func _set_fixed_seed(value: int) -> void:
	_fixed_seed = value
	if left_board == null or right_board == null or left_agent == null or right_agent == null:
		return
	if not king_mode:
		_start_new_series()


func _load_round_from_env() -> void:
	duel_round = 1
	duel_out_dir = "user://duel_reports"
	var round_env := OS.get_environment("DUEL_ROUND")
	if round_env != "":
		duel_round = maxi(1, int(round_env))
	var dir_env := OS.get_environment("DUEL_OUT_DIR")
	if dir_env != "":
		duel_out_dir = dir_env


func _process(delta: float) -> void:
	if is_paused or is_match_over:
		return

	# Phase 1: Fair symmetric async latency barrier.
	# Poll any in-flight external agent requests WITHOUT advancing timers or executing actions
	# until BOTH sides have finished thinking, eliminating left-vs-right frame-race drift.
	var left_pending := left_agent.has_pending_decision()
	var right_pending := right_agent.has_pending_decision()
	if left_pending or right_pending:
		var left_still := left_agent.poll_pending_decision(left_board) if left_pending else false
		var right_still := right_agent.poll_pending_decision(right_board) if right_pending else false
		if left_still or right_still:
			_sync_ui()
			return
		# Both sides finished thinking; execute their due steps symmetrically on this exact frame.
		_execute_ready_ai_steps()
		_drain_events(left_board, right_board, left_board_view, right_board_view, left_agent.get_display_name())
		_drain_events(right_board, left_board, right_board_view, left_board_view, right_agent.get_display_name())
		_check_match_end()
		_sync_ui()
		return

	var sim_delta := delta * speed_levels[speed_idx]
	match_elapsed += delta
	sim_elapsed += sim_delta

	left_board.update_difficulty(sim_elapsed)
	right_board.update_difficulty(sim_elapsed)

	# Phase 2: Symmetric gravity ticks for both boards.
	_step_gravity_side(left_board, true, sim_delta)
	_step_gravity_side(right_board, false, sim_delta)

	# Phase 3: Advance AI step timers symmetrically.
	var left_due := false
	if not left_board.is_game_over and not left_board.active_piece.is_empty():
		left_ai_timer += sim_delta
		if left_ai_timer >= BASE_AI_STEP_INTERVAL:
			left_due = true
	var right_due := false
	if not right_board.is_game_over and not right_board.active_piece.is_empty():
		right_ai_timer += sim_delta
		if right_ai_timer >= BASE_AI_STEP_INTERVAL:
			right_due = true

	# Phase 4: Prepare AI decisions from pre-step opponent snapshots (zero read-after-write bias).
	if left_due or right_due:
		var left_opp_snap := left_agent.build_opponent_snapshot(right_board)
		var right_opp_snap := right_agent.build_opponent_snapshot(left_board)
		var left_needs_wait := left_agent.prepare_step(left_board, left_opp_snap) if left_due else false
		var right_needs_wait := right_agent.prepare_step(right_board, right_opp_snap) if right_due else false
		if left_needs_wait or right_needs_wait:
			# Hold both sides until all in-flight requests resolve in Phase 1.
			_drain_events(left_board, right_board, left_board_view, right_board_view, left_agent.get_display_name())
			_drain_events(right_board, left_board, right_board_view, left_board_view, right_agent.get_display_name())
			_check_match_end()
			_sync_ui()
			return
		_execute_ready_ai_steps()

	# Phase 5: Simultaneous event drain & match end check.
	_drain_events(left_board, right_board, left_board_view, right_board_view, left_agent.get_display_name())
	_drain_events(right_board, left_board, right_board_view, left_board_view, right_agent.get_display_name())

	_check_match_end()
	_sync_ui()


func _step_gravity_side(board: BattleBoard, is_left: bool, sim_delta: float) -> void:
	if board.is_game_over or board.active_piece.is_empty():
		return
	var interval := maxf(
		MIN_FALL_INTERVAL,
		BASE_FALL_INTERVAL - float(board.level - 1) * 0.045 - float(board.difficulty_tier) * 0.06
	)
	if is_left:
		left_fall_timer += sim_delta
		if left_fall_timer >= interval:
			left_fall_timer = 0.0
			board.step_gravity(false)
	else:
		right_fall_timer += sim_delta
		if right_fall_timer >= interval:
			right_fall_timer = 0.0
			board.step_gravity(false)


func _execute_ready_ai_steps() -> void:
	var run_left := (not left_board.is_game_over and not left_board.active_piece.is_empty() and left_ai_timer >= BASE_AI_STEP_INTERVAL)
	var run_right := (not right_board.is_game_over and not right_board.active_piece.is_empty() and right_ai_timer >= BASE_AI_STEP_INTERVAL)
	if run_left:
		left_ai_timer = 0.0
		left_agent.execute_step(left_board)
	if run_right:
		right_ai_timer = 0.0
		right_agent.execute_step(right_board)


func _drain_events(src_board: BattleBoard, dst_board: BattleBoard, src_view: BoardView, dst_view: BoardView, tag: String) -> void:
	if src_board.events.is_empty():
		return
	for ev in src_board.events:
		var t: String = ev.get("type", "")
		match t:
			"sfx":
				audio.play_sfx(ev["key"])
			"combo":
				audio.play_combo(ev["depth"])
			"shake":
				src_view.trigger_shake(ev["strength"], ev["duration"])
			"burst":
				src_view.spawn_burst(ev["pos"], ev["element"], ev["count"])
			"popup":
				src_view.spawn_popup(ev["pos"], ev["text"], ev["color"])
			"attack":
				var amt: int = ev["amount"]
				dst_board.queue_garbage(amt)
				dst_view.trigger_shake(4.0, 0.12)
				attack_feed_label.text = "%s sent +%d garbage!" % [tag, amt]
	src_board.events.clear()


func _check_match_end() -> void:
	if is_match_over:
		return
	if left_board.is_game_over or right_board.is_game_over:
		is_match_over = true
		overlay_panel.visible = true
		var left_name: String = left_agent.get_display_name().to_upper()
		var right_name: String = right_agent.get_display_name().to_upper()
		var winner_slug: String = ""  # "left", "right", or "" for draw
		if left_board.is_game_over and right_board.is_game_over:
			if left_board.score > right_board.score:
				winner_slug = "left"
			elif right_board.score > left_board.score:
				winner_slug = "right"
		elif right_board.is_game_over:
			winner_slug = "left"
		else:
			winner_slug = "right"

		var game_winner_text := "DRAW"
		if winner_slug == "left":
			game_winner_text = left_name + " WINS"
		elif winner_slug == "right":
			game_winner_text = right_name + " WINS"

		var score_line: String = "%s: %d pts (x%d)  |  %s: %d pts (x%d)" % [
			left_name, left_board.score, left_board.best_chain,
			right_name, right_board.score, right_board.best_chain
		]

		if king_mode:
			match_status_label.text = game_winner_text
			overlay_title.text = game_winner_text + "!"
			_dump_duel_report(winner_slug)
			_king_advance(winner_slug)
			_king_refresh_hud()
			if king_crowned:
				overlay_title.text = "♛ " + king_streak_holder.to_upper() + " IS KING!"
				match_status_label.text = "CROWNED"
				overlay_subtitle.text = score_line + "\n" + king_streak_holder.to_upper() + " reached " + str(king_crown_target) + " points - CHAMPION!  [R] new tournament"
				_write_crown_file()
			else:
				overlay_subtitle.text = score_line + "\n" + king_streak_holder.to_upper() + " now " + str(int(king_wins.get(king_streak_holder, 0))) + "/" + str(king_crown_target) + " pts  •  Next: " + king_champion.to_upper() + " vs " + king_challenger.to_upper() + "  •  auto in 3s"
				var delay: float = 3.0
				var d := OS.get_environment("DUEL_KING_DELAY")
				if d != "":
					delay = maxf(0.0, float(d))
				await get_tree().create_timer(delay).timeout
				if is_match_over and not king_crowned:
					_start_single_game()
			return

		# Standard BO1 / BO3 / BO5 multi-seed series flow
		if winner_slug == "left":
			series_wins["left"] = int(series_wins["left"]) + 1
		elif winner_slug == "right":
			series_wins["right"] = int(series_wins["right"]) + 1
		else:
			series_wins["draw"] = int(series_wins["draw"]) + 1

		var game_report := _build_single_game_report(game_winner_text, series_game_idx + 1)
		series_games.append(game_report)

		var lw := int(series_wins["left"])
		var rw := int(series_wins["right"])
		var games_played := series_games.size()
		var reached_target := (lw >= series_target_wins) or (rw >= series_target_wins) or (games_played >= series_best_of)

		if reached_target:
			is_series_over = true
			if lw > rw:
				series_winner_side = "left"
				match_status_label.text = "%s WINS SERIES (%d-%d)" % [left_name, lw, rw]
				overlay_title.text = "%s WINS BO%d!" % [left_name, series_best_of] if series_best_of > 1 else left_name + " WINS!"
			elif rw > lw:
				series_winner_side = "right"
				match_status_label.text = "%s WINS SERIES (%d-%d)" % [right_name, rw, lw]
				overlay_title.text = "%s WINS BO%d!" % [right_name, series_best_of] if series_best_of > 1 else right_name + " WINS!"
			else:
				series_winner_side = "draw"
				match_status_label.text = "SERIES DRAW (%d-%d)" % [lw, rw]
				overlay_title.text = "SERIES DRAW!"
			overlay_rematch_button.text = "New Series [R]"
			overlay_subtitle.text = "%s\nSeries: %s %d - %d %s (%d/%d games)  •  [E] Export Review" % [
				score_line, left_name, lw, rw, right_name, games_played, series_best_of
			]
			_dump_duel_report(series_winner_side)
		else:
			var next_seed := series_seeds[series_game_idx + 1]
			match_status_label.text = "BO%d  %d - %d  (G%d/%d)" % [series_best_of, lw, rw, games_played, series_best_of]
			overlay_title.text = "GAME %d: %s!" % [games_played, game_winner_text]
			overlay_rematch_button.text = "Next Game [Enter]"
			overlay_subtitle.text = "%s\nSeries: %s %d - %d %s  •  Next Seed #%d" % [
				score_line, left_name, lw, rw, right_name, next_seed
			]
			var sdelay: float = 2.4
			var sd_env := OS.get_environment("DUEL_SERIES_DELAY")
			if sd_env != "":
				sdelay = maxf(0.0, float(sd_env))
			if sdelay <= 0.0:
				call_deferred("_advance_series_game")
			else:
				await get_tree().create_timer(sdelay).timeout
				if is_match_over and not is_series_over and not _paused_by_export:
					_advance_series_game()


func _advance_series_game() -> void:
	if is_series_over or not is_match_over:
		return
	series_game_idx += 1
	_start_single_game()


func _on_overlay_rematch_pressed() -> void:
	if not king_mode and is_match_over and not is_series_over:
		_advance_series_game()
	else:
		_start_new_series()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return

	var code := key_event.keycode
	if code == KEY_R:
		if king_mode and king_crowned:
			_king_reset_tournament()
		_start_new_series()
	elif code == KEY_P or code == KEY_ESCAPE or (code == KEY_SPACE and not is_match_over):
		_toggle_pause()
	elif is_match_over and (code == KEY_ENTER or code == KEY_SPACE):
		_on_overlay_rematch_pressed()
	elif code == KEY_E:
		_open_export_review_dialog()
	elif code == KEY_M:
		_toggle_mute()
	elif code == KEY_1:
		_set_speed(0)
	elif code == KEY_2:
		_set_speed(1)
	elif code == KEY_3:
		_set_speed(2)


func _start_new_series() -> void:
	series_game_idx = 0
	series_wins = {"left": 0, "right": 0, "draw": 0}
	series_games.clear()
	series_winner_side = ""
	is_series_over = false
	series_seeds = StrategyIO.resolve_series_seeds(series_best_of, _fixed_seed)
	_start_single_game()


func _start_single_game() -> void:
	if king_mode:
		left_slug = king_champion
		right_slug = king_challenger
		left_agent.agent_name = "AGENT " + left_slug.to_upper()
		right_agent.agent_name = "AGENT " + right_slug.to_upper()
		left_agent.set_strategy_path(_resolve_strategy_path(left_slug))
		right_agent.set_strategy_path(_resolve_strategy_path(right_slug))
		current_seed = _fixed_seed if _fixed_seed != 0 else randi()
	else:
		if series_game_idx < series_seeds.size():
			current_seed = series_seeds[series_game_idx]
		else:
			current_seed = _fixed_seed if _fixed_seed != 0 else randi()

	last_report = {}
	left_board.reset(current_seed)
	right_board.reset(current_seed)
	left_agent.reset()
	right_agent.reset()

	left_fall_timer = 0.0
	right_fall_timer = 0.0
	left_ai_timer = 0.0
	right_ai_timer = 0.0
	match_elapsed = 0.0
	sim_elapsed = 0.0
	is_paused = false
	is_match_over = false
	overlay_panel.visible = false
	pause_button.text = "Pause [Space]"
	_update_agent_names()
	if king_mode:
		match_status_label.text = "LIVE BATTLE"
		attack_feed_label.text = "%s(throne) vs %s" % [left_slug.to_upper(), right_slug.to_upper()]
		_king_refresh_hud()
	else:
		if series_best_of > 1:
			match_status_label.text = "BO%d  %d - %d  (G%d/%d)" % [
				series_best_of,
				int(series_wins["left"]),
				int(series_wins["right"]),
				series_game_idx + 1,
				series_best_of,
			]
		else:
			match_status_label.text = "LIVE BATTLE"
		attack_feed_label.text = "Game %d/%d  •  Seed #%d" % [series_game_idx + 1, series_best_of, current_seed]
	_sync_ui()


func _update_agent_names() -> void:
	if left_name_label != null:
		var ln := left_agent.get_display_name().to_upper()
		var lm := left_agent.get_model_name()
		left_name_label.text = "%s (%s)" % [ln, lm] if lm != "unknown" else "AGENT %s" % ln
	if right_name_label != null:
		var rn := right_agent.get_display_name().to_upper()
		var rm := right_agent.get_model_name()
		right_name_label.text = "%s (%s)" % [rn, rm] if rm != "unknown" else "AGENT %s" % rn


func _sync_ui() -> void:
	_sync_board_view(left_board, left_board_view, left_next_preview, left_hold_preview)
	_sync_board_view(right_board, right_board_view, right_next_preview, right_hold_preview)

	left_status_label.text = "THINKING..." if left_agent.is_waiting_for_decision() else left_board.status_text
	left_status_label.modulate = Color(0.95, 0.85, 0.4) if left_agent.is_waiting_for_decision() else left_board.status_color
	right_status_label.text = "THINKING..." if right_agent.is_waiting_for_decision() else right_board.status_text
	right_status_label.modulate = Color(0.95, 0.85, 0.4) if right_agent.is_waiting_for_decision() else right_board.status_color

	left_score_label.text = str(left_board.score)
	right_score_label.text = str(right_board.score)
	left_level_label.text = str(left_board.level)
	right_level_label.text = str(right_board.level)
	left_chain_label.text = "x%d" % left_board.best_chain
	right_chain_label.text = "x%d" % right_board.best_chain
	left_gravity_label.text = "+%d (cnt -%d)" % [left_board.pending_garbage, left_board.garbage_canceled_total]
	right_gravity_label.text = "+%d (cnt -%d)" % [right_board.pending_garbage, right_board.garbage_canceled_total]
	left_nova_bar.value = left_board.prism_charge
	right_nova_bar.value = right_board.prism_charge

	var mins := int(match_elapsed) / 60
	var secs := int(match_elapsed) % 60
	if left_board.bedrock_rows > 0:
		timer_label.text = "%02d:%02d  •  x%.1f  BEDROCK %d" % [mins, secs, left_board.attack_multiplier, left_board.bedrock_rows]
	elif left_board.difficulty_tier > 0:
		timer_label.text = "%02d:%02d  •  OVERDRIVE x%.1f" % [mins, secs, left_board.attack_multiplier]
	else:
		timer_label.text = "%02d:%02d" % [mins, secs]


func _sync_board_view(board: BattleBoard, view: BoardView, next_prev: PiecePreview, hold_prev: PiecePreview) -> void:
	view.grid = board.grid
	view.gravity_dir = GameData.GravityDir.DOWN
	view.active_cells = board.get_active_cells()
	view.ghost_cells = board.compute_ghost_cells()
	view.queue_redraw()
	next_prev.set_piece(board.next_piece)
	hold_prev.set_piece(board.hold_piece)


func _cycle_speed() -> void:
	_set_speed((speed_idx + 1) % speed_levels.size())


func _set_speed(idx: int) -> void:
	speed_idx = clampi(idx, 0, speed_levels.size() - 1)
	speed_button.text = "Speed: %dx [1-3]" % int(speed_levels[speed_idx])


func _toggle_pause() -> void:
	if is_match_over:
		return
	is_paused = not is_paused
	overlay_panel.visible = is_paused
	overlay_title.text = "PAUSED"
	overlay_subtitle.text = "Press [Space] or [P] to resume\nPress [E] to export review  •  [R] to restart series"
	pause_button.text = "Resume [Space]" if is_paused else "Pause [Space]"


func _numeric_stats(board: BattleBoard, agent: BattleAgent) -> Dictionary:
	var h := _height_metrics(board.grid)
	var holes := _hole_count(board.grid)
	var blocks := 0
	for y in range(GameData.GRID_HEIGHT):
		for x in range(GameData.GRID_WIDTH):
			if board.grid[y][x] != null:
				blocks += 1
	return {
		"agent": agent.get_display_name(),
		"model": agent.get_model_name(),
		"agent_kind": agent.agent_kind,
		"strategy_path": agent.strategy_path,
		"strategy_weights": agent.weights.duplicate(true),
		"latency": agent.get_telemetry(),
		"score": board.score,
		"level": board.level,
		"pieces_placed": board.pieces_spawned,
		"lines_cleared": board.total_clears,
		"best_chain": board.best_chain,
		"attacks_sent": board.attacks_sent,
		"garbage_received": board.garbage_received_total,
		"garbage_received_total": board.garbage_received_total,
		"garbage_canceled_total": board.garbage_canceled_total,
		"garbage_pending": board.pending_garbage,
		"nova_activations": board.nova_activations,
		"prism_nova_charge": board.prism_charge,
		"final_blocks": blocks,
		"max_height": h["max"],
		"sum_height": h["sum"],
		"holes": holes,
		"game_over": board.is_game_over,
		"decisions": agent.decisions.duplicate(true),
	}


func _height_metrics(g: Array) -> Dictionary:
	var sm := 0
	var mx := 0
	for x in range(GameData.GRID_WIDTH):
		var h := 0
		for y in range(GameData.GRID_HEIGHT):
			if g[y][x] != null:
				h = GameData.GRID_HEIGHT - y
				break
		sm += h
		mx = maxi(mx, h)
	return {"sum": sm, "max": mx}


func _hole_count(g: Array) -> int:
	var holes := 0
	for x in range(GameData.GRID_WIDTH):
		var seen := false
		for y in range(GameData.GRID_HEIGHT):
			if g[y][x] != null:
				seen = true
			elif seen:
				holes += 1
	return holes


func _build_single_game_report(winner_text: String, game_number: int) -> Dictionary:
	var a := _numeric_stats(left_board, left_agent)
	var b := _numeric_stats(right_board, right_agent)
	var ln: String = left_agent.get_display_name().to_upper()
	var rn: String = right_agent.get_display_name().to_upper()
	return {
		"game": game_number,
		"seed": current_seed,
		"winner": winner_text,
		"duration_seconds": snappedf(match_elapsed, 0.01),
		"sim_seconds": snappedf(sim_elapsed, 0.01),
		"difficulty_tier": left_board.difficulty_tier,
		"bedrock_rows": left_board.bedrock_rows,
		"summary": "Game %d (seed %d): %s. %s score=%d clears=%d chains=%d atk=%d recv=%d cnt=%d holes=%d max_h=%d | %s score=%d clears=%d chains=%d atk=%d recv=%d cnt=%d holes=%d max_h=%d" % [
			game_number, current_seed, winner_text, ln,
			a["score"], a["lines_cleared"], a["best_chain"], a["attacks_sent"], a["garbage_received_total"], a["garbage_canceled_total"], a["holes"], a["max_height"],
			rn,
			b["score"], b["lines_cleared"], b["best_chain"], b["attacks_sent"], b["garbage_received_total"], b["garbage_canceled_total"], b["holes"], b["max_height"],
		],
		"left": a,
		"right": b,
	}


func _build_duel_report(_winner_slug: String = "") -> Dictionary:
	var a := _numeric_stats(left_board, left_agent)
	var b := _numeric_stats(right_board, right_agent)
	var winner := match_status_label.text if is_match_over else "IN PROGRESS"
	var ln: String = left_agent.get_display_name().to_upper()
	var rn: String = right_agent.get_display_name().to_upper()
	var report := {
		"schema_version": 3,
		"board_size": "%dx%d" % [GameData.GRID_WIDTH, GameData.GRID_HEIGHT],
		"gravity_mode": "classic_down",
		"exported_at": Time.get_datetime_string_from_system(),
		"round": duel_round,
		"winner": winner,
		"in_progress": not is_series_over if not king_mode else not is_match_over,
		"duration_seconds": snappedf(match_elapsed, 0.01),
		"seed": current_seed,
		"match_seed": current_seed,
		"series": {
			"best_of": series_best_of,
			"target_wins": series_target_wins,
			"seeds": series_seeds.duplicate(),
			"games_played": series_games.size(),
			"wins": {
				"left": int(series_wins["left"]),
				"right": int(series_wins["right"]),
				"draw": int(series_wins["draw"]),
			},
			"winner_side": series_winner_side,
			"completed": is_series_over,
		},
		"series_games": series_games.duplicate(true),
		"summary": "BO%d (%d-%d) %s | Last seed=%d: %s score=%d atk=%d holes=%d max_h=%d vs %s score=%d atk=%d holes=%d max_h=%d" % [
			series_best_of, int(series_wins["left"]), int(series_wins["right"]), winner, current_seed,
			ln, a["score"], a["attacks_sent"], a["holes"], a["max_height"],
			rn, b["score"], b["attacks_sent"], b["holes"], b["max_height"],
		],
		"left_slug": left_slug,
		"right_slug": right_slug,
		"left": a,
		"right": b,
		"alpha": a,
		"beta": b,
	}
	if king_mode:
		report["king_hill"] = {
			"round": king_round,
			"throne": king_champion,
			"challenger": king_challenger,
			"wins": king_wins.duplicate(),
			"history": king_history.duplicate(true),
		}
	return report


func _dump_duel_report(winner_slug: String = "") -> void:
	var report := _build_duel_report(winner_slug)
	last_report = report
	var exe_dir := OS.get_executable_path().get_base_dir()
	var external_path := exe_dir.path_join("duel_report.json")
	var r1 := StrategyIO.export_report_file(report, external_path)
	if r1["ok"]:
		print("DUEL_REPORT_WRITTEN ", r1["path"])
	else:
		push_warning("Cannot write duel report next to exe: " + str(r1["error"]))

	var archive_path := duel_out_dir + "/duel_round_%d.json" % duel_round
	var r2 := StrategyIO.export_report_file(report, archive_path)
	if r2["ok"]:
		print("DUEL_REPORT_ARCHIVED ", r2["path"])
	else:
		push_warning("Cannot write archive report: " + str(r2["error"]))

	if king_mode:
		var king_path := exe_dir.path_join("king_hill.json")
		var kh := {
			"mode": "king_of_the_hill",
			"throne": king_champion,
			"challenger": king_challenger,
			"wins": king_wins.duplicate(),
			"total_fights": king_history.size(),
			"history": king_history.duplicate(true),
			"last_report": report,
		}
		var r3 := StrategyIO.export_report_file(kh, king_path)
		if r3["ok"]:
			print("KING_HILL_WRITTEN ", r3["path"])


func _setup_export_dialog() -> void:
	_export_dialog = FileDialog.new()
	_export_dialog.name = "ExportReviewDialog"
	_export_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_export_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_export_dialog.use_native_dialog = true
	_export_dialog.title = "Export Match Review JSON"
	_export_dialog.filters = PackedStringArray(["*.json ; Match Review JSON"])
	_export_dialog.min_size = Vector2i(680, 440)
	_export_dialog.file_selected.connect(_on_export_review_selected)
	_export_dialog.canceled.connect(_on_export_dialog_closed)
	add_child(_export_dialog)


func _open_export_review_dialog() -> void:
	if _export_dialog == null:
		return
	if not is_match_over and not is_paused:
		is_paused = true
		_paused_by_export = true
		pause_button.text = "Resume [Space]"
	var suggested := StrategyIO.suggest_review_filename(
		left_agent.get_display_name(),
		right_agent.get_display_name(),
		current_seed,
		series_best_of
	)
	var exe_dir := OS.get_executable_path().get_base_dir()
	if exe_dir != "" and DirAccess.dir_exists_absolute(exe_dir):
		_export_dialog.current_dir = exe_dir
	_export_dialog.current_file = suggested
	_export_dialog.popup_centered()


func _on_export_review_selected(target_path: String) -> void:
	var report := last_report if (is_series_over and not last_report.is_empty()) else _build_duel_report()
	var res := StrategyIO.export_report_file(report, target_path)
	if res["ok"]:
		var msg := "Exported review: %s (%d bytes)" % [str(res["path"]).get_file(), int(res["bytes"])]
		attack_feed_label.text = msg
		print("REVIEW_EXPORTED ", res["path"])
	else:
		attack_feed_label.text = "Export failed: " + str(res["error"])
		push_warning("Review export failed: " + str(res["error"]))
	_on_export_dialog_closed()


func _on_export_dialog_closed() -> void:
	if _paused_by_export and not is_match_over:
		is_paused = false
		_paused_by_export = false
		pause_button.text = "Pause [Space]"


func _back_to_menu() -> void:
	if left_agent != null:
		left_agent.shutdown()
	if right_agent != null:
		right_agent.shutdown()
	get_tree().change_scene_to_file("res://scenes/DuelMenu.tscn")


func _toggle_mute() -> void:
	audio.muted = not audio.muted
	audio.set_music_muted(audio.muted)
	mute_button.text = "SFX: OFF [M]" if audio.muted else "SFX: ON [M]"


# --- King of the Hill helpers (preserved for DUEL_KING=1) ---

func _king_advance(winner_slug: String) -> void:
	var winner: String
	var loser: String
	if winner_slug == "left":
		winner = left_slug
		loser = right_slug
	elif winner_slug == "right":
		winner = right_slug
		loser = left_slug
	else:
		king_history.append({
			"round": king_round, "left": left_slug, "right": right_slug,
			"winner": "DRAW", "champion": king_champion,
		})
		king_round += 1
		king_challenger = _king_idle(king_champion, king_challenger)
		return

	king_wins[winner] = int(king_wins.get(winner, 0)) + 1
	var idle: String = _king_idle(left_slug, right_slug)
	king_champion = winner
	king_challenger = idle
	if winner == king_streak_holder:
		king_streak += 1
	else:
		king_streak_holder = winner
		king_streak = 1
	var pts: int = int(king_wins.get(winner, 0))
	if pts >= king_crown_target:
		king_crowned = true
		king_streak_holder = winner
		king_streak = pts
	king_history.append({
		"round": king_round, "left": left_slug, "right": right_slug,
		"winner": winner, "loser": loser, "champion": king_champion,
		"streak": king_streak, "points": pts,
	})
	king_round += 1


func _king_idle(a: String, b: String) -> String:
	for s in king_roster:
		if s != a and s != b:
			return s
	return king_roster[0]


func _king_build_hud() -> void:
	var header := match_status_label.get_parent()
	king_board_label = Label.new()
	king_board_label.name = "KingBoardLabel"
	king_board_label.add_theme_font_size_override("font_size", 15)
	king_board_label.modulate = Color(1.0, 0.86, 0.4)
	king_board_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	king_board_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.add_child(king_board_label)
	_king_refresh_hud()


func _king_reset_tournament() -> void:
	king_wins = {"alpha": 0, "beta": 0, "gamma": 0}
	king_streak_holder = ""
	king_streak = 0
	king_crowned = false
	king_round = 1
	king_history = []
	king_champion = "alpha"
	king_challenger = "beta"


func _write_crown_file() -> void:
	var exe_dir := OS.get_executable_path().get_base_dir()
	var path := exe_dir.path_join("king_champion.json")
	var data := {
		"champion": king_streak_holder,
		"points": king_streak,
		"streak": king_streak,
		"target": king_crown_target,
		"rule": "first to N total wins (points)",
		"total_fights": king_history.size(),
		"wins": king_wins.duplicate(),
		"history": king_history.duplicate(true),
	}
	StrategyIO.export_report_file(data, path)


func _king_refresh_hud() -> void:
	var crown: String = ""
	if king_crowned:
		crown = "  ♛♛ %s KING (%d pts)!" % [king_streak_holder.to_upper(), king_streak]
	else:
		var lead: String = "-"
		var lead_pts: int = 0
		for s in king_roster:
			if int(king_wins.get(s, 0)) > lead_pts:
				lead_pts = int(king_wins.get(s, 0))
				lead = s
		crown = "  |  leader %s %d/%d pts" % [lead.to_upper(), lead_pts, king_crown_target]
	var txt: String = "♛ KING HILL  #%d  •  throne %s  •  wins A%d B%d G%d%s" % [
		king_round, king_champion.to_upper(),
		king_wins["alpha"], king_wins["beta"], king_wins["gamma"], crown
	]
	if king_board_label != null and is_instance_valid(king_board_label):
		king_board_label.text = txt
	else:
		attack_feed_label.text = txt
