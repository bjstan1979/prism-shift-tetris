#!/usr/bin/env python3
"""Gemini Competitive Agent V17 (Prism Shift Pro Arena v2).

6-ply deduplicated bitboard beam search with:
- Pure cached bitboard resonance/gravity/cascade engine (`resolve`)
- Nova-in-tree with calibrated reserve bonus (`NOVA_RES = 2.5`)
- Multiplier-exact normalized damage & cancel-prevention gain
- Cap-aware Overdrive danger padding & quadratic incoming-wave threat
- Opponent Overdrive combo wave projection (Turn-0 net-out)
- Overdrive colored-ammo floor (`AMMO_MIN = 12, AMMO_W = 0.35`) preventing empty-board combo drops
- Horizon decay `0.97` & 200ms soft deadline (safely within 250ms engine timeout)
"""

import heapq
import json
import sys
from functools import lru_cache
from time import perf_counter

BEAM_W = 20
MAX_DEPTH = 6
DEADLINE_SEC = 0.200
NOVA_RES = 2.5
PROJ_OPP = 0.85
PROJ_MIN_CMB = 3
PROJ_MIN_ROCK = 3
DECAY = 0.97
WAVE_PEN = 0.40
CANCEL_B = 0.35
WAVE_THREAT_W = 0.35
AMMO_W = 0.35
AMMO_MIN = 12
STEP_H_W = 0.14

STRIDE = 22
_SQ = tuple(i * i for i in range(25))
PLANE = 11 * STRIDE
BOTTOM = sum(1 << (i * STRIDE) for i in range(10))
COLUMN_MASK = (1 << STRIDE) - 1
PLANE_MASK = (1 << PLANE) - 1


@lru_cache(16384)
def colors(column):
    return sum(
        1 << (y + PLANE * (cell % 10 - 1)) for y, cell in enumerate(column) if cell != 5
    )


def neighbors(bits):
    return (bits << STRIDE) | (bits >> STRIDE) | (bits << 1) | (bits >> 1)


def resonance(cols):
    board = 0
    for column in reversed(cols):
        board = (board << STRIDE) | colors(column)
    left, right = board << STRIDE, board >> STRIDE
    up, down = board << 1, board >> 1
    horizontal, vertical = left | right, up | down
    across, along = left & right, up & down
    inner = board & (across | along | (horizontal & vertical))
    centers = inner & (neighbors(inner) | (across & vertical) | (along & horizontal))
    if not centers:
        return 0, 0
    groups = centers | (board & neighbors(centers))
    total = 0
    unvisited = groups
    while unvisited:
        cluster = unvisited & -unvisited
        while True:
            grown = cluster | (neighbors(cluster) & groups)
            if grown == cluster:
                break
            cluster = grown
        unvisited ^= cluster
        total += 1
    groups |= groups >> (PLANE * 2)
    mask = (groups | (groups >> PLANE)) & PLANE_MASK
    if any(5 in c for c in cols):
        garbage = sum(
            ((1 << c.count(5)) - 1) << (i * STRIDE) for i, c in enumerate(cols)
        )
        mask |= garbage & neighbors(mask)
    return mask, total


@lru_cache(16384)
def compact(column, lines, mask, purge):
    return bytes(
        cell
        for y, cell in enumerate(column[lines:], lines)
        if not (mask >> y & 1 or purge >> (cell % 10) & 1)
    )


@lru_cache(32768)
def resolve(cols):
    attack = depth = charge = 0
    heavy = False
    while True:
        lines = min(map(len, cols))
        mask, groups = resonance(cols)
        if not (lines or mask):
            if depth and not any(cols):
                attack += 6
            return cols, attack, charge, heavy
        mask |= BOTTOM * ((1 << lines) - 1)
        purge = 0
        for i, column in enumerate(cols):
            if column and max(column) > 10:
                for y, cell in enumerate(column):
                    if cell > 10 and mask >> (i * STRIDE + y) & 1:
                        purge |= 1 << (cell - 10)
        after = tuple(
            compact(c, lines, (mask >> (STRIDE * i)) & COLUMN_MASK, purge)
            for i, c in enumerate(cols)
        )
        depth += 1
        charge += sum(map(len, cols)) - sum(map(len, after)) + 4 * depth
        attack += (0, 0, 1, 3, 5)[min(lines, 4)] + groups + 2 * bool(purge)
        if depth > 1:
            attack += 2 * depth - 1
        if depth > 1 or purge or lines >= 2:
            heavy = True
        cols = after


def piece(p):
    return tuple(
        (c["dx"], c["dy"], c["element"] + 10 * c["catalyst"]) for c in p["cells"]
    )


@lru_cache(1024)
def footprint(shape):
    top = min(y for x, y, e in shape)
    return tuple((x, y - top + 1) for x, y, e in shape)


@lru_cache(1024)
def moves(shape, tight):
    done = set()
    out = []
    for rot in range(4):
        lo = min(x for x, y, v in shape)
        hi = max(x for x, y, v in shape)
        ordered = sorted(shape, key=lambda c: -c[1])
        stack = tuple(
            bytes(v for x, y, v in ordered if x == dx) for dx in range(lo, hi + 1)
        )
        if tight or stack not in done:
            done.add(stack)
            fp = footprint(shape)
            for x in range(-lo, 10 - hi):
                out.append((rot, x, x + lo, stack, fp))
        shape = tuple((-y, x, v) for x, y, v in shape)
    return tuple(out)


def actions(state, queue, limit, grid=None):
    cols, heights, idx, held, can_hold, _, _, charge, _ = state
    qlen = len(queue)
    if idx >= qlen:
        return
    tight = max(heights) + 3 > limit
    if charge >= 100:
        board = b"".join(cols)
        for elem in (1, 2, 3, 4):
            if elem in board or elem + 10 in board:
                delete = bytes((elem, elem + 10))
                yield (
                    (elem, 0, 0, False),
                    tuple(c.translate(None, delete) for c in cols),
                    idx,
                    held,
                )
    for swap in (False, True):
        if swap:
            if not can_hold:
                break
            if held:
                shape = held
                nxt = idx + 1
            else:
                if idx + 1 >= qlen:
                    break
                shape = queue[idx + 1]
                nxt = idx + 2
            if tight and any(heights[4 + x] + d > limit for x, d in footprint(shape)):
                continue
            spare = queue[idx]
        else:
            shape = queue[idx]
            spare = held
            nxt = idx + 1
        for rot, x, i, stack, fp in moves(shape, tight):
            if tight:
                if grid is not None:
                    if any(grid[d - 1][x + dx] for dx, d in fp):
                        continue
                elif any(heights[x + dx] + d > limit for dx, d in fp):
                    continue
            drop = tuple(c + a for c, a in zip(cols[i:], stack))
            yield (
                (0, rot, x, swap),
                cols[:i] + drop + cols[i + len(stack) :],
                nxt,
                spare,
            )


@lru_cache(4096)
def lift(waves, damage, cap):
    cut = waves[damage : damage + cap]
    stacks = tuple(bytes([5]) * (len(cut) - cut.count(x)) for x in range(10))
    top = len(cut.lstrip(cut[:1]))
    return stacks, waves[damage + cap :], top


def expand(state, queue, rules_tuple, grid=None):
    _, _, _, _, can_hold, combo, b2b, charge, waves = state
    limit, next_limit, mul, cap = rules_tuple
    qlen = len(queue)
    wlen = len(waves)
    for action, board, nxt, spare in actions(state, queue, limit, grid):
        nova = bool(action[0])
        after, raw, gain, heavy = resolve(board)
        if gain:
            raw += min(combo, 4) + int(heavy and b2b)
            cm = combo + 1
            back = heavy
        else:
            cm = combo if nova else 0
            back = b2b
        raw += nova
        power = min(100, (0 if nova else charge) + gain)
        damage = (raw * mul + 3) // 4
        h = tuple(map(len, after))
        rise = 0
        if damage < wlen:
            if nova:
                left = waves[damage:]
            else:
                add, left, top = lift(waves, damage, cap)
                rise = min(wlen - damage, cap)
                after = tuple(a + c for a, c in zip(add, after))
        else:
            left = b""
        peak = max(h)
        if peak + rise > next_limit:
            continue
        if rise:
            first_gap = waves[damage]
            actual = tuple(
                v + rise if v or i != first_gap else top for i, v in enumerate(h)
            )
        else:
            actual = h
        if nxt < qlen and peak + rise + 3 > next_limit and any(
            actual[4 + x] + d > next_limit for x, d in footprint(queue[nxt])
        ):
            continue
        canceled = min(damage, wlen)
        yield (
            action,
            (
                after,
                actual,
                nxt,
                spare,
                can_hold if nova else True,
                cm,
                back,
                power,
                left,
            ),
            raw,
            damage,
            canceled,
            rise,
        )


def value(state, limit, cap=4):
    cols, _, _, _, _, combo, b2b, charge, waves = state
    h = tuple(map(len, cols))
    peak = max(h)
    total = sum(h)
    d_pad = min(cap, 7.5) if limit <= 16 else 5.0
    danger = peak + d_pad - limit
    if danger < 0.0:
        danger = 0.0
    w_d = peak + min(len(waves), cap) + 3.0 - limit
    if w_d < 0.0:
        w_d = 0.0
    ammo_pen = 0.0
    if limit <= 16:
        colored = total - sum(c.count(5) for c in cols)
        if colored < AMMO_MIN:
            ammo_pen = (AMMO_MIN - colored) * AMMO_W
    sq = _SQ
    return (
        (combo if combo < 4 else 4) * 2.5
        + (0.8 if b2b else 0.0)
        + charge * 0.012
        + (NOVA_RES if charge == 100 else 0.0)
        - peak * 0.8
        - total * 0.14
        - (
            sq[h[0]] + sq[h[1]] + sq[h[2]] + sq[h[3]] + sq[h[4]]
            + sq[h[5]] + sq[h[6]] + sq[h[7]] + sq[h[8]] + sq[h[9]]
        ) * 0.022
        - (h[3] + h[4] + h[5]) * 0.14
        - len(waves) * WAVE_PEN
        - danger * danger * 0.6
        - w_d * w_d * WAVE_THREAT_W
        - ammo_pen
    )


def initial(s, rock):
    cols = tuple(bytes(v for v in reversed(c) if v and v != 6) for c in zip(*s["grid"]))
    heights = tuple(max(0, h - rock) for h in s["heights"])
    active = s.get("active_piece")
    nq = s.get("next_queue") or []
    queue = ((piece(active),) if active and active.get("cells") else ()) + tuple(
        piece(p) for p in nq if p and p.get("cells")
    )
    hp = s.get("hold_piece")
    held = piece(hp) if hp and hp.get("cells") else ()
    waves = b"".join(
        bytes([int(w["gap"])]) * int(w["lines"])
        for w in (s.get("incoming_garbage") or [])
        if int(w.get("lines", 0)) > 0
    )
    return (
        cols,
        heights,
        0,
        held,
        bool(s.get("can_hold", True)),
        int(s.get("combo", 0)),
        int(s.get("b2b", 0)) > 0,
        int(s.get("prism_charge", 0)),
        waves,
    ), queue


def rules(turn):
    tier = max(0, (turn - 30) // 30)
    avail = 20 - min(18, max(0, (turn - 105) // 15))
    return (
        avail,
        avail - int((turn + 1) % 15 == 0 and turn >= 119 and avail > 2),
        min(12, 4 + tier),
        min(6, 4 + tier),
    )


def decide(obs):
    t_start = perf_counter()
    deadline = t_start + DEADLINE_SEC
    s = obs.get("self", {})
    proto_ver = int(obs.get("protocol_version", 2))
    turn = int(obs.get("turn", 0))
    ms = obs.get("match_state") or {}
    rock = int(ms.get("bedrock_rows", s.get("bedrock_rows", 0)))

    state, queue = initial(s, rock)
    if not queue:
        return {"action": "place", "x": 4, "rot": 0}

    opp = obs.get("opponent") or {}
    opp_combo = int(opp.get("combo", 0))

    rule0 = rules(turn)
    if ms:
        limit0 = max(2, 20 - rock)
        rule0 = (
            limit0,
            max(2, limit0 - int(ms.get("next_bedrock_in_turns", 999) == 1)),
            max(4, round(4 * float(ms.get("attack_multiplier", 1.0)))),
            max(4, int(ms.get("max_garbage_per_lock", 4))),
        )

    best = (0, 0, 4, False)
    beam = [(0.0, None, state)]
    decay = 1.0
    max_d = min(MAX_DEPTH, len(queue) - (1 if state[3] else 2))
    if max_d < 1:
        max_d = 1

    for depth in range(max_d):
        frontier = {}
        rule = rule0 if depth == 0 else rules(turn + depth)
        mul = rule[2]
        inv_mul4 = 4.0 / mul
        next_limit = rule[1]
        cap = rule[3]

        proj_wave = b""
        if depth == 0 and opp_combo >= PROJ_MIN_CMB and rock >= PROJ_MIN_ROCK:
            est = int(round(min(opp_combo, 4) * mul * PROJ_OPP / 4.0))
            if est > 0:
                proj_wave = bytes([4]) * est

        grid0 = s.get("grid") if depth == 0 else None
        for past, first, node in beam:
            node_wlen = len(node[8])
            for action, child, raw, damage, canceled, rise in expand(node, queue, rule, grid0):
                if proj_wave:
                    excess = damage - node_wlen
                    if excess < 0:
                        excess = 0
                    rem_proj = len(proj_wave) - excess
                    if rem_proj > 0:
                        child = child[:8] + (child[8] + proj_wave[:rem_proj],)
                gain = damage * inv_mul4 + (CANCEL_B if (canceled > 0 and rise == 0) else 0.0)
                health = value(child, next_limit, cap)
                score = past + decay * (gain + health)
                old = frontier.get(child)
                if old is None or score > old[0]:
                    frontier[child] = (
                        score,
                        past + decay * (gain + health * STEP_H_W),
                        first or action,
                    )
            if perf_counter() > deadline:
                frontier.clear()
                break
        if not frontier:
            break
        top = heapq.nlargest(BEAM_W, frontier.items(), key=lambda c: c[1][0])
        best = top[0][1][2]
        beam = [(v[1], v[2], k) for k, v in top]
        decay *= DECAY
        if perf_counter() > deadline:
            break

    elem, rot, x, hold = best
    if elem:
        return {"action": "nova", "element": elem} if proto_ver >= 2 else {"action": "nova"}
    if hold and proto_ver < 2:
        return {"action": "hold"}
    return {"action": "place", "x": x, "rot": rot, "use_hold": hold}


def main():
    for line in sys.stdin:
        if line.strip():
            try:
                act = decide(json.loads(line))
            except Exception:
                act = {"action": "place", "x": 4, "rot": 0}
            print(json.dumps(act), flush=True)


if __name__ == "__main__":
    main()
