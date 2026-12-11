# Prism Shift — Programmable Agent Protocol (v1)

Prism Shift (10x20 Classic Gravity Arena, BO5 Multi-Seed Series) supports two kinds of agents:
1. **JSON Weight Strategies** (`strategies/*.json`): Built-in fast 1-ply heuristic scorer.
2. **Programmable External Agents** (`.py` script or `.json` script manifest): Any language or algorithm communicating over persistent **NDJSON (Newline-Delimited JSON) via stdin / stdout**.

## How to Import a Programmable Agent

- **Direct Python script**: In the Duel Menu, click **Import Agent...** and select any `.py` file (e.g. `agents/example_bot.py`).
- **Custom language / command manifest (`.json`)**:
```json
{
  "type": "script",
  "agent": "MY_MCTS_BOT",
  "model": "custom-python",
  "command": ["python3", "-u", "my_bot.py"],
  "timeout_ms": 250,
  "notes": "2-ply beam search with opponent-aware Nova timing"
}
```
- `timeout_ms` is clamped to `[50, 3000]` ms (default `250` ms).

## Latency Fairness & Fault Tolerance

- The engine keeps your process alive across the entire game (persistent pipe, ~1-3 ms IPC overhead).
- Blocking pipe reads run on a dedicated background thread so the UI never stutters.
- **Fair Latency Barrier**: While either agent is thinking within its `timeout_ms` budget, **both boards pause gravity and AI step timers**, so slower algorithms (e.g., 80 ms beam search) are never penalized in real time against 1 ms bots.
- **Timeout / Crash Protection**: If a script exceeds `timeout_ms`, crashes, or returns an invalid move, the engine records the event in `latency` telemetry (`timeouts`, `invalid_moves`, `errors`) and applies a deterministic fallback move so the match never hangs.

## Observation Format (Engine -> Agent, 1 JSON line per turn)

```json
{
  "protocol_version": 1,
  "width": 10,
  "height": 20,
  "turn": 14,
  "self": {
    "grid": [[0, 0, ...], ...],
    "active_piece": {"name": "T-Quad", "cells": [{"dx": -1, "dy": 0, "element": 1, "catalyst": false}, ...]},
    "next_queue": [ ...3 upcoming pieces... ],
    "hold_piece": {},
    "can_hold": true,
    "score": 1240,
    "level": 1,
    "prism_charge": 42,
    "pending_garbage": 2,
    "heights": [2, 3, ...],
    "max_height": 4,
    "sum_height": 24,
    "holes": 0
  },
  "opponent": {
    "score": 980,
    "level": 1,
    "attacks_sent": 2,
    "pending_garbage": 0,
    "prism_charge": 60,
    "max_height": 7,
    "sum_height": 41,
    "holes": 1,
    "is_game_over": false
  }
}
```

- `grid` is a `20 x 10` matrix (`y=0` top, `y=19` bottom): `0` = empty, `1..4` = Solar/Frost/Pulse/Verdant, `5` = neutral Garbage (cleared by full lines or adjacent 4+ resonance), `6` = indestructible Bedrock (rises symmetrically from the bottom during Hurry Up endgame), `11..14` = element + Catalyst (`★`).

## Action Format (Agent -> Engine, 1 JSON line)

- Place active piece: `{"action": "place", "rot": 0, "x": 4}` (`rot` in `0..3` CW rotations, `x` is target origin column `0..9`)
- Hold / swap piece: `{"action": "hold"}` (when `can_hold` is true)
- Trigger Prism Nova: `{"action": "nova"}` (when `prism_charge >= 100`)

## Headless BO5 CLI Example

```bash
/home/stan/bin/godot --headless --path . --script duel_runner.gd -- \
  DUEL_ROUND=1 DUEL_BEST_OF=5 DUEL_SEEDS=12345,23456,34567,45678,56789 \
  DUEL_LEFT_PATH=agents/example_bot.py DUEL_RIGHT=gamma DUEL_OUT_DIR=/tmp/duel-reports
```
