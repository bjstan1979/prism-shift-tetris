#!/usr/bin/env python3
"""Gemini Competitive Agent V14 (Pro Arena v2 Native):
- Exact v2 additive combat simulator (Lines + Resonance + Chain + Purge + Combo + B2B + Perfect Clear)
- Zero-luck incoming_garbage wave simulation (exact gap column downstacking)
- Surgical targeted Prism Nova across all 4 elements (1..4)
- Single-roundtrip atomic Hold + Place (use_hold: true)
- 2-ply / 3-ply beam search using 6-piece lookahead and full opponent state
- Backward-compatible with v1 protocol if ever run on v1 engine
"""
from functools import lru_cache
import json
import math
import sys
from time import perf_counter

STRIDE = 22
PLANE = 11 * STRIDE
BOTTOM = sum(1 << (i * STRIDE) for i in range(10))
COLUMN_MASK = (1 << STRIDE) - 1
PLANE_MASK = (1 << PLANE) - 1


@lru_cache(16384)
def _col_colors(column):
    res = 0
    for y, cell in enumerate(column):
        if cell != 5:
            e = cell - 10 if cell > 10 else cell
            res |= 1 << (y + PLANE * (e - 1))
    return res


@lru_cache(16384)
def _col_garbage_count(column):
    return column.count(5)


def _neighbors(bits):
    return (bits << STRIDE) | (bits >> STRIDE) | (bits << 1) | (bits >> 1)


def _resonance_mask_and_groups(cols):
    board = 0
    for column in reversed(cols):
        board = (board << STRIDE) | _col_colors(column)
    left, right = board << STRIDE, board >> STRIDE
    up, down = board << 1, board >> 1
    horizontal, vertical = left | right, up | down
    across, along = left & right, up & down
    inner = board & (across | along | (horizontal & vertical))
    centers = inner & (_neighbors(inner) | (across & vertical) | (along & horizontal))
    if not centers:
        return 0, 0
    groups_4plane = centers | (board & _neighbors(centers))
    res_groups = 0
    rem = groups_4plane
    while rem:
        lsb = rem & -rem
        comp = lsb
        while True:
            nxt = comp | (_neighbors(comp) & rem)
            if nxt == comp:
                break
            comp = nxt
        rem ^= comp
        res_groups += 1

    groups_collapsed = groups_4plane | (groups_4plane >> (PLANE * 2))
    mask = (groups_collapsed | (groups_collapsed >> PLANE)) & PLANE_MASK
    if any(5 in c for c in cols):
        garbage = 0
        for i, c in enumerate(cols):
            if _col_garbage_count(c):
                for y, cell in enumerate(c):
                    if cell == 5:
                        garbage |= 1 << (i * STRIDE + y)
        mask |= garbage & _neighbors(mask)
    return mask, res_groups


@lru_cache(16384)
def _compact(column, lines, mask, purge):
    return bytes(
        cell
        for y, cell in enumerate(column[lines:], lines)
        if not ((mask >> y) & 1 or (purge >> (cell - 10 if cell > 10 else cell)) & 1)
    )


def resolve_v2(cols, combo, b2b, update_combo_on_miss=True):
    """Exact BattleBoard v2 reaction & additive attack resolver."""
    raw_attack = 0
    depth = 0
    total_cleared = 0
    total_lines = 0
    charge_gain = 0
    any_purged = False

    while True:
        lines = min(len(c) for c in cols)
        res_mask, res_groups = _resonance_mask_and_groups(cols)
        mask = res_mask | (BOTTOM * ((1 << lines) - 1))
        if not mask:
            break

        purge = 0
        for i, column in enumerate(cols):
            if column and max(column) > 10:
                cmask = (mask >> (i * STRIDE)) & COLUMN_MASK
                if cmask:
                    for y, cell in enumerate(column):
                        if cell > 10 and ((cmask >> y) & 1):
                            purge |= 1 << (cell - 10)

        before_blocks = sum(len(c) for c in cols)
        cols = tuple(
            _compact(c, lines, (mask >> (STRIDE * i)) & COLUMN_MASK, purge)
            for i, c in enumerate(cols)
        )
        cleared = before_blocks - sum(len(c) for c in cols)
        depth += 1
        total_cleared += cleared
        total_lines += lines
        if purge:
            any_purged = True

        charge_gain += cleared + depth * 4
        if lines == 2:
            raw_attack += 1
        elif lines == 3:
            raw_attack += 3
        elif lines >= 4:
            raw_attack += 5
        if res_groups > 0:
            raw_attack += res_groups
        if depth >= 2:
            raw_attack += depth * 2 - 1
        if purge:
            raw_attack += 2

    new_combo = combo
    new_b2b = b2b
    is_pc = False
    if depth > 0:
        new_combo = combo + 1
        if new_combo >= 2:
            raw_attack += min(new_combo - 1, 4)
        is_heavy = (total_lines >= 2) or (depth >= 2) or any_purged
        if is_heavy:
            if b2b > 0:
                raw_attack += 1
            new_b2b = b2b + 1
        else:
            new_b2b = 0
        if all(not c for c in cols):
            is_pc = True
            raw_attack += 6
    elif update_combo_on_miss:
        new_combo = 0

    return cols, raw_attack, depth, total_cleared, total_lines, any_purged, charge_gain, new_combo, new_b2b, is_pc


def cancel_waves_front(waves, cancel_amt):
    """Consume `cancel_amt` lines from front of incoming_garbage tuple ((lines, gap), ...)."""
    if cancel_amt <= 0 or not waves:
        return waves
    rem = cancel_amt
    out = []
    for wlines, gap in waves:
        if rem <= 0:
            out.append((wlines, gap))
        elif wlines <= rem:
            rem -= wlines
        else:
            out.append((wlines - rem, gap))
            rem = 0
    return tuple(out)


def apply_waves_to_cols(cols, waves, max_garb_lock, rock):
    """Deterministically push up to `max_garb_lock` garbage lines with exact known gap columns."""
    if not waves or max_garb_lock <= 0:
        return cols, waves, False
    budget = max_garb_lock
    cols_list = list(cols)
    rem_waves = []
    topped_out = False
    limit_h = 20 - rock

    for wlines, gap in waves:
        if budget <= 0:
            rem_waves.append((wlines, gap))
            continue
        take = min(budget, wlines)
        budget -= take
        if take < wlines:
            rem_waves.append((wlines - take, gap))
        g_prefix = bytes([5] * take)
        for x in range(10):
            if x != gap:
                cols_list[x] = g_prefix + cols_list[x]
            if len(cols_list[x]) > limit_h:
                topped_out = True

    return tuple(cols_list), tuple(rem_waves), topped_out


def simulate_targeted_nova(cols, elem, combo, b2b):
    """Simulate targeted Prism Nova for element `elem` (1..4)."""
    removed = 0
    for c in cols:
        for cell in c:
            if cell != 5 and (cell - 10 if cell > 10 else cell) == elem:
                removed += 1
    if removed <= 0:
        return None
    after_remove = tuple(_compact(c, 0, 0, 1 << elem) for c in cols)
    (after, react_atk, chains, cleared, lines, purged, recharge,
     new_combo, new_b2b, is_pc) = resolve_v2(after_remove, combo, b2b, update_combo_on_miss=False)
    return (after, elem, removed, react_atk + 1, chains, cleared + removed,
            lines, purged, min(100, recharge), new_combo, new_b2b, is_pc)


def cells_of(piece):
    return tuple(
        (int(c["dx"]), int(c["dy"]), int(c["element"]) + (10 if c.get("catalyst") else 0))
        for c in piece["cells"]
    )


@lru_cache(1024)
def moves_of(piece):
    out = []
    seen = set()
    cur = piece
    for rot in range(4):
        lo = min(x for x, y, v in cur)
        hi = max(x for x, y, v in cur)
        top = min(y for x, y, v in cur)
        ordered = sorted(cur, key=lambda c: -c[1])
        stack = tuple(bytes(v for x, y, v in ordered if x == dx) for dx in range(lo, hi + 1))
        footprint = tuple((x - lo, y - top) for x, y, v in cur)
        for x in range(-lo, 10 - hi):
            key = (x + lo, stack)
            if key not in seen:
                seen.add(key)
                out.append((rot, x, x + lo, stack, footprint))
        cur = tuple((-y, x, v) for x, y, v in cur)
    return tuple(out)


def valid_spawn_from_cols(cols, footprint, left_x, rock):
    for dx, dy in footprint:
        if len(cols[left_x + dx]) + rock > 19 - dy:
            return False
    return True


def placements(cols, shape, combo, b2b, rock, grid=None):
    for rot, x, left_x, stack, footprint in moves_of(shape):
        if grid is not None:
            if any(grid[y][left_x + dx] for dx, y in footprint):
                continue
        else:
            if not valid_spawn_from_cols(cols, footprint, left_x, rock):
                continue
        landed = tuple(c + a for c, a in zip(cols[left_x:], stack))
        new_cols = cols[:left_x] + landed + cols[left_x + len(stack):]
        yield rot, x, resolve_v2(new_cols, combo, b2b, True)


def board_features(cols, waves, rock, next_bedrock_in):
    """Compute tactical board health, color adjacency, and incoming-gap access."""
    h = [len(c) for c in cols]
    peak = max(h)
    sum_h = sum(h)
    sq_h = sum(t * t for t in h)
    bump = sum(abs(h[i] - h[i + 1]) for i in range(9))
    mid_h = h[3] + h[4] + h[5]
    g_cells = sum(_col_garbage_count(c) for c in cols)

    adj = 0
    for x in range(10):
        c = cols[x]
        lc = len(c)
        for y in range(lc):
            e = c[y]
            if e == 5:
                continue
            if e > 10:
                e -= 10
            if y + 1 < lc:
                e2 = c[y + 1]
                if e2 != 5 and (e2 - 10 if e2 > 10 else e2) == e:
                    adj += 1
            if x + 1 < 10 and y < len(cols[x + 1]):
                e3 = cols[x + 1][y]
                if e3 != 5 and (e3 - 10 if e3 > 10 else e3) == e:
                    adj += 1

    gap_pen = 0.0
    if waves:
        front_gap = waves[0][1]
        gap_h = h[front_gap]
        avg_h = sum_h * 0.1
        if gap_h > avg_h + 1.0:
            gap_pen = (gap_h - avg_h) * 2.2

    eff_rock = rock + (1 if (0 < next_bedrock_in <= 2) else 0)
    avail = max(1, 20 - eff_rock)
    danger = 0.0
    margin = 5 if eff_rock >= 4 else 4
    if peak >= avail - margin:
        over = peak - (avail - margin)
        danger = over * over * (26.0 if eff_rock >= 4 else 18.0)
    if peak >= avail:
        danger += 600.0 * (peak - avail + 1)

    return peak, sum_h, sq_h, bump, mid_h, g_cells, adj, gap_pen, danger


def score_state(
    cols, waves, raw_attack, chains, lines, purged, charge_gain,
    combo, b2b, is_pc, prev_g_cells, prev_pending, prism_charge,
    rock, attack_mult, max_garb_lock, next_bedrock_in, kill_mode, defense_mode,
    next_shape=None
):
    scaled_atk = int(math.ceil(raw_attack * attack_mult)) if raw_attack > 0 else 0
    canceled = min(scaled_atk, prev_pending)
    net_out = scaled_atk - canceled
    rem_waves = cancel_waves_front(waves, canceled)

    post_cols, next_waves, topped_out = apply_waves_to_cols(cols, rem_waves, max_garb_lock, rock)
    if topped_out:
        return -1e6, post_cols, next_waves, net_out

    peak, sum_h, sq_h, bump, mid_h, g_after, adj, gap_pen, danger = board_features(
        post_cols, next_waves, rock, next_bedrock_in
    )
    # Exact next-piece spawn clearance check (prevents bedrock spawn-column top-outs)
    if next_shape:
        eff_rock = rock + (1 if (0 < next_bedrock_in <= 1) else 0)
        avail = max(1, 20 - eff_rock)
        top_y = min(dy for _dx, dy, _v in next_shape)
        for dx, dy, _v in next_shape:
            cx = 4 + dx
            if 0 <= cx < 10:
                needed = len(post_cols[cx]) + (dy - top_y) + 1
                if needed > avail:
                    return -9e5, post_cols, next_waves, net_out
                if eff_rock >= 3 and needed >= avail - 2:
                    danger += (needed - (avail - 3)) * 55.0
    g_cleared = max(0, prev_g_cells - g_after)
    rem_pending = sum(w[0] for w in next_waves)

    atk_w = 5.4 if kill_mode else (3.6 if not defense_mode else 2.6)
    cancel_w = 6.8 if defense_mode else 4.2
    height_scale = 1.95 if rock >= 4 else (1.55 if defense_mode else 1.0)
    sq_w = 0.72 if rock >= 4 else (0.38 if defense_mode else 0.26)

    nova_bonus = 0.0
    if prism_charge < 100 and charge_gain > 0:
        new_ch = min(100, prism_charge + charge_gain)
        nova_bonus = 14.0 if new_ch >= 100 else (new_ch - prism_charge) * 0.18

    val = (
        - peak * (4.0 * height_scale)
        - sum_h * (1.65 * height_scale)
        - sq_h * sq_w
        - bump * (1.15 * height_scale)
        - mid_h * (0.85 * height_scale)
        - g_after * 0.45
        - gap_pen
        - danger
        + adj * (0.55 if not defense_mode else 0.25)
        + net_out * atk_w
        + canceled * cancel_w
        + (9.0 if prev_pending > 0 and rem_pending == 0 else 0.0)
        + (chains * chains * 2.4 if chains >= 2 else 0.0)
        + (combo * 2.2 if combo >= 2 else 0.0)
        + (1.8 if b2b >= 2 else 0.0)
        + (26.0 if is_pc else 0.0)
        + g_cleared * 1.1
        + (2.5 if purged else 0.0)
        + nova_bonus
    )
    return val, post_cols, next_waves, net_out


def eval_ply2(
    cols, waves, nxt, spare, combo, b2b, prism_charge,
    rock, attack_mult, max_garb_lock, next_bedrock_in, kill_mode, defense_mode
):
    best_val = -1e9
    best_state = None
    prev_g = sum(_col_garbage_count(c) for c in cols)
    prev_p = sum(w[0] for w in waves)

    for shape in (nxt, spare):
        if not shape:
            continue
        for _rot, _x, (after, raw_atk, chains, _cl, lines, purged, ch_gain, n_combo, n_b2b, is_pc) in placements(
            cols, shape, combo, b2b, rock
        ):
            val, post_cols, next_waves, _net_out = score_state(
                after, waves, raw_atk, chains, lines, purged, ch_gain,
                n_combo, n_b2b, is_pc, prev_g, prev_p, prism_charge,
                rock, attack_mult, max_garb_lock, max(0, next_bedrock_in - 1),
                kill_mode, defense_mode
            )
            if val > best_val:
                best_val = val
                best_state = (post_cols, next_waves, n_combo, n_b2b, min(100, prism_charge + ch_gain))
    return best_val, best_state


def eval_ply3(
    cols, waves, nxt, combo, b2b, prism_charge,
    rock, attack_mult, max_garb_lock, next_bedrock_in, kill_mode, defense_mode
):
    if not nxt:
        return 0.0
    best_val = -1e9
    prev_g = sum(_col_garbage_count(c) for c in cols)
    prev_p = sum(w[0] for w in waves)
    for _rot, _x, (after, raw_atk, chains, _cl, lines, purged, ch_gain, n_combo, n_b2b, is_pc) in placements(
        cols, nxt, combo, b2b, rock
    ):
        val, _pc, _nw, _no = score_state(
            after, waves, raw_atk, chains, lines, purged, ch_gain,
            n_combo, n_b2b, is_pc, prev_g, prev_p, prism_charge,
            rock, attack_mult, max_garb_lock, max(0, next_bedrock_in - 2),
            kill_mode, defense_mode
        )
        if val > best_val:
            best_val = val
    return best_val if best_val > -1e8 else -500.0


def decide(obs):
    t_start = perf_counter()
    s = obs["self"]
    grid = s["grid"]
    proto_ver = int(obs.get("protocol_version", 1))
    ms = obs.get("match_state", {})

    rock = int(ms.get("bedrock_rows", s.get("bedrock_rows", sum(1 for row in grid if row[0] == 6))))
    attack_mult = float(ms.get("attack_multiplier", 1.0))
    max_garb_lock = int(ms.get("max_garbage_per_lock", s.get("max_garbage_per_lock", 4)))
    next_bedrock_in = int(ms.get("next_bedrock_in_turns", 999))

    cols = tuple(bytes(v for v in reversed(c) if v and v != 6) for c in zip(*grid))
    raw_waves = s.get("incoming_garbage", [])
    if raw_waves:
        waves = tuple((int(w["lines"]), int(w["gap"])) for w in raw_waves if int(w.get("lines", 0)) > 0)
    else:
        p = int(s.get("pending_garbage", 0))
        waves = ((p, 4),) if p > 0 else ()

    pending = sum(w[0] for w in waves)
    max_h = int(s.get("max_height", 0))
    prism_charge = int(s.get("prism_charge", 0))
    combo = int(s.get("combo", 0))
    b2b = int(s.get("b2b", 0))

    opp = obs.get("opponent", {})
    opp_h = int(opp.get("max_height", 0))
    opp_pending = int(opp.get("pending_garbage", 0))
    opp_charge = int(opp.get("prism_charge", 0))
    opp_holes = int(opp.get("holes", 0))

    avail_space = max(1, 20 - rock)
    defense_mode = (max_h - rock >= avail_space - 6) or (pending >= 4) or (rock >= 5)
    kill_mode = (opp_h + opp_pending >= 14 or (opp_h >= 12 and opp_holes >= 3)) and (max_h - rock <= avail_space - 5)

    prev_g = sum(_col_garbage_count(c) for c in cols)

    # 1. Evaluate Surgical Targeted Prism Nova across all 4 elements (1..4)
    # In v2, Nova skips garbage rise and resets charge immediately -> fire proactively on best element!
    best_nova = None
    best_nova_score = -1e18
    best_nova_rem = 0
    best_nova_atk = 0
    if prism_charge >= 100:
        for elem in (1, 2, 3, 4):
            nres = simulate_targeted_nova(cols, elem, combo, b2b)
            if nres is None:
                continue
            (nafter, nelem, nrem, nraw_atk, nchains, _ncl, nlines, npurged,
             nrecharge, ncombo, nb2b, nipc) = nres
            scaled_natk = int(math.ceil(nraw_atk * attack_mult))
            ncanceled = min(scaled_natk, pending)
            nnet_out = scaled_natk - ncanceled
            nrem_waves = cancel_waves_front(waves, ncanceled)

            npeak, nsum_h, nsq_h, nbump, nmid_h, ng_after, nadj, ngap_pen, ndanger = board_features(
                nafter, nrem_waves, rock, next_bedrock_in
            )
            nrem_pending = sum(w[0] for w in nrem_waves)

            nscore = (
                - npeak * 4.2 - nsum_h * 1.7 - nsq_h * 0.45 - nbump * 1.1 - nmid_h * 0.75
                - ng_after * 0.45 - ngap_pen - ndanger
                + nadj * 0.45
                + nnet_out * (6.0 if kill_mode else 4.2)
                + ncanceled * 6.5
                + (12.0 if pending > 0 and nrem_pending == 0 else 0.0)
                + (nchains * nchains * 3.2 if nchains >= 2 else 0.0)
                + (32.0 if nipc else 0.0)
                + nrecharge * 0.35
                + nrem * 0.55
            )
            if nscore > best_nova_score:
                best_nova_score = nscore
                best_nova_rem = nrem
                best_nova_atk = scaled_natk
                best_nova = {"action": "nova", "element": nelem} if proto_ver >= 2 else {"action": "nova"}

        # Fire surgical Nova immediately whenever it meaningfully clears/cancels/attacks
        # (only hold 1 turn if board is nearly empty AND pending == 0 AND attack is tiny)
        if best_nova is not None:
            if pending > 0 or max_h - rock >= 4 or rock >= 3 or best_nova_rem >= 5 or best_nova_atk >= 4:
                return best_nova

    # 2. Enumerate 1-ply placements (active piece + optional Hold)
    piece = cells_of(s["active_piece"])
    queue = [cells_of(p) for p in s.get("next_queue", []) if p and p.get("cells")]
    hand = cells_of(s["hold_piece"]) if s.get("hold_piece") and s["hold_piece"].get("cells") else None
    if not queue:
        return best_nova if best_nova is not None else {"action": "place", "rot": 0, "x": 4}

    nxt0 = queue[0]
    nxt1 = queue[1] if len(queue) >= 2 else nxt0
    nxt2 = queue[2] if len(queue) >= 3 else nxt1

    options = [(piece, False, nxt0, hand or nxt1, nxt1 if hand else nxt2)]
    if s.get("can_hold", False):
        hold_shape = hand or nxt0
        hold_nxt0 = nxt0 if hand else nxt1
        hold_nxt1 = nxt1 if hand else nxt2
        options.append((hold_shape, True, hold_nxt0, piece, hold_nxt1))

    candidates = []
    for shape, use_hold, q0, spare, q1 in options:
        if use_hold:
            start_y = min(y for x, y, v in shape)
            if any(grid[y - start_y][4 + x] for x, y, v in shape):
                continue
        for rot, x, (after, raw_atk, chains, _cl, lines, purged, ch_gain, n_combo, n_b2b, is_pc) in placements(
            cols, shape, combo, b2b, rock, grid
        ):
            val, post_cols, next_waves, net_out = score_state(
                after, waves, raw_atk, chains, lines, purged, ch_gain,
                n_combo, n_b2b, is_pc, prev_g, pending, prism_charge,
                rock, attack_mult, max_garb_lock, next_bedrock_in,
                kill_mode, defense_mode, q0
            )
            if use_hold:
                action = {"action": "place", "rot": rot, "x": x, "use_hold": True} if proto_ver >= 2 else {"action": "hold"}
            else:
                action = {"action": "place", "rot": rot, "x": x}
            candidates.append((
                val, action, post_cols, next_waves, q0, spare, q1,
                n_combo, n_b2b, min(100, prism_charge + ch_gain)
            ))

    if not candidates:
        return best_nova if best_nova is not None else {"action": "place", "rot": 0, "x": 4}

    candidates.sort(key=lambda c: -c[0])

    # 3. 2-ply Beam Search + 3-ply Deep Beam within strict 65ms time budget
    deadline = t_start + 0.065
    beam_w = 14 if defense_mode else 12
    ply2_scored = []
    for cand in candidates[:beam_w]:
        val1, action, post_cols, next_waves, q0, spare, q1, n_combo, n_b2b, n_ch = cand
        if val1 <= -5e5:
            ply2_scored.append((val1, action, None, q1))
            continue
        v2, st2 = eval_ply2(
            post_cols, next_waves, q0, spare, n_combo, n_b2b, n_ch,
            rock, attack_mult, max_garb_lock, next_bedrock_in, kill_mode, defense_mode
        )
        ply2_scored.append((val1 + 0.85 * v2, action, st2, q1))
        if perf_counter() >= deadline:
            break

    ply2_scored.sort(key=lambda c: -c[0])

    best_place_val = ply2_scored[0][0]
    best_place_action = ply2_scored[0][1]
    if perf_counter() < deadline - 0.015:
        refined_best = -1e18
        for s12, action, st2, q1 in ply2_scored[:5]:
            if st2 is None:
                tot = s12
            else:
                c2, w2, cm2, b2, ch2 = st2
                v3 = eval_ply3(
                    c2, w2, q1, cm2, b2, ch2,
                    rock, attack_mult, max_garb_lock, next_bedrock_in, kill_mode, defense_mode
                )
                tot = s12 + 0.45 * v3
            if tot > refined_best:
                refined_best = tot
                best_place_action = action
            if perf_counter() >= deadline:
                break
        best_place_val = refined_best

    if best_nova is not None:
        top_place_1ply = candidates[0][0]
        if best_nova_score > top_place_1ply + 8.0 or (best_place_val < -2e5):
            return best_nova

    return best_place_action


def _enable_parent_death_sig():
    if sys.platform.startswith("linux"):
        try:
            import ctypes
            import signal
            ctypes.CDLL("libc.so.6").prctl(1, signal.SIGKILL)
        except Exception:
            pass


def main():
    _enable_parent_death_sig()
    for raw in sys.stdin:
        line = raw.strip()
        if not line:
            continue
        try:
            action = decide(json.loads(line))
        except Exception:
            action = {"action": "place", "rot": 0, "x": 4}
        sys.stdout.write(json.dumps(action) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()
