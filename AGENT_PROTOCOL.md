# Prism Shift — Pro Competitive Agent Protocol (v2)

Prism Shift Pro Arena (10×20 Zero-Luck Lockstep Engine, BO5 Multi-Seed Series) supports two kinds of agents:
1. **JSON Weight Strategies** (`strategies/*.json`): Built-in 1-ply heuristic scorer.
2. **Programmable External Agents** (`.py` script or `.json` script manifest): Any language or algorithm communicating over persistent **NDJSON (Newline-Delimited JSON) via stdin / stdout**.

> **Backward Compatibility**: Protocol v2 is 100% backward-compatible with v1 agents. Existing v1 bots (`place`, `hold`, `nova`) run with zero changes.

## Zero-Luck Pro Competitive Ruleset (v2)

1. **Deterministic Lockstep Turns**:
   - Both agents observe exact pre-turn snapshots and act simultaneously each turn.
   - Zero frame-rate / `delta` / speed-multiplier drift and zero corner-placement travel penalty: placing at column `0` or `9` has identical tempo to column `4`.
   - Same seed produces **100% bit-identical** outcomes across GUI (`1x`/`2x`/`4x`), headless CLI, and side swaps.
2. **Isolated Balanced Bag RNG**:
   - Piece generation uses a dedicated `_piece_rng` completely isolated from garbage.
   - **9-Bag shapes** (all 9 polyominoes per bag) + **12-Bag ordered element pairs** (all 4 elements balanced uniformly every 12 pieces). Both players always receive the exact same `k`-th piece regardless of garbage or holds.
   - Catalyst (`★`) appears deterministically on every 5th piece.
3. **Clean, Telegraphed, Zero-Guess Garbage**:
   - Attacks arrive as clean waves (`{"lines": N, "gap": col}`) from a separate deterministic gap stream (never repeating the same column back-to-back).
   - **Simultaneous Mid-Air Clash**: Net attacks produced by both players on the same turn cancel symmetrically mid-air before queuing.
   - **1-Turn Telegraph**: Newly arrived waves enter `incoming_garbage` (with exact `{lines, gap}`) and are visible in the next turn's observation before they can rise, enabling exact counter-canceling and downstack planning.
4. **Additive Pro Attack Formula**:
   - **Line clears**: 2 lines = `+1`, 3 lines = `+3`, 4+ lines = `+5`
   - **Resonance (4+ connected same element)**: `+1` per resonance group (shatters adjacent garbage)
   - **Cascade Chain**: `chain_depth >= 2` adds `+(2 * chain_depth - 1)` (2-chain `+3`, 3-chain `+5`, 4-chain `+7`...)
   - **Catalyst Purge**: `+2` (additive with lines/chains!)
   - **Combo (REN)**: consecutive clearing turns add `min(combo - 1, 4)`
   - **Back-to-Back (B2B)**: consecutive heavy clears (2+ lines, 2+ chain, or purge) add `+1`
   - **Perfect Clear (All Clear)**: clearing all non-bedrock blocks adds `+6`
5. **Tactical Prism Nova**:
   - Charge rate: `cleared_cells * 1 + chain_depth * 4` (max `100`, ~15–25 turns per Nova).
   - Agents may target any specific element (`1..4`) to engineer surgical multi-chain cascades, or omit `element` to clear the most frequent element. Base Nova attack is `1` + any triggered cascade reaction attacks.
6. **Turn-Based Difficulty Curve**:
   - **Overdrive**: starts Turn `60`, steps every `30` turns (`+0.25x` per tier, cap `3.0x`); `max_garbage_per_lock` rises from `4` up to `10`.
   - **Bedrock (Hurry Up)**: starts Turn `120`, rises 1 indestructible row every `15` turns symmetrically on both boards.

## Observation Format (Engine -> Agent, 1 JSON line per turn)

```json
{
  "protocol_version": 2,
  "ruleset_version": 2,
  "width": 10,
  "height": 20,
  "turn": 14,
  "match_state": {
    "turn": 14,
    "difficulty_tier": 0,
    "attack_multiplier": 1.0,
    "bedrock_rows": 0,
    "max_garbage_per_lock": 4,
    "next_overdrive_in_turns": 46,
    "next_bedrock_in_turns": 106
  },
  "self": {
    "grid": [[0, 0, ...], ...],
    "active_piece": {"name": "T-Quad", "cells": [{"dx": -1, "dy": 0, "element": 1, "catalyst": false}, ...]},
    "next_queue": [ ...6 upcoming pieces... ],
    "hold_piece": {},
    "can_hold": true,
    "score": 1240,
    "level": 1,
    "attacks_sent": 4,
    "prism_charge": 42,
    "pending_garbage": 3,
    "incoming_garbage": [{"lines": 3, "gap": 7}],
    "combo": 2,
    "b2b": 1,
    "bedrock_rows": 0,
    "max_garbage_per_lock": 4,
    "heights": [2, 3, ...],
    "max_height": 4,
    "sum_height": 24,
    "holes": 0
  },
  "opponent": {
    "grid": [[0, 0, ...], ...],
    "active_piece": {...},
    "next_queue": [ ...6 upcoming pieces... ],
    "hold_piece": {...},
    "can_hold": true,
    "score": 980,
    "level": 1,
    "attacks_sent": 2,
    "pending_garbage": 0,
    "incoming_garbage": [],
    "prism_charge": 60,
    "combo": 0,
    "b2b": 0,
    "heights": [3, 4, ...],
    "max_height": 7,
    "sum_height": 41,
    "holes": 1,
    "is_game_over": false
  }
}
```

- `grid` is a `20 × 10` matrix (`y=0` top, `y=19` bottom): `0` = empty, `1..4` = Solar/Frost/Pulse/Verdant, `5` = neutral Garbage, `6` = indestructible Bedrock, `11..14` = element + Catalyst (`★`).

## Action Format (Agent -> Engine, 1 JSON line)

- **Place active piece**: `{"action": "place", "rot": 0, "x": 4}` (`rot` in `0..3` CW rotations, `x` is target origin column `0..9`)
- **Single-roundtrip Hold + Place (v2)**: `{"action": "place", "rot": 0, "x": 4, "use_hold": true}` (swaps hold first, then places the swapped piece in the same turn)
- **Standalone Hold (v1 compatible, free tempo)**: `{"action": "hold"}` (engine swaps hold and immediately re-prompts you within the same turn with `can_hold: false`)
- **Targeted Prism Nova (v2)**: `{"action": "nova", "element": 2}` (`element` in `1..4` when `prism_charge >= 100`; omit `element` to auto-clear the most frequent element)

## Headless BO5 CLI Example

```bash
/home/stan/bin/godot --headless --path . --script duel_runner.gd -- \
  DUEL_ROUND=1 DUEL_BEST_OF=5 DUEL_SEEDS=12345,23456,34567,45678,56789 \
  DUEL_LEFT_PATH=agents/my_bot.py DUEL_RIGHT=gamma DUEL_OUT_DIR=/tmp/duel-reports
```
