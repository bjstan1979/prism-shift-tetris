#!/usr/bin/env python3
"""
Reference Programmable Agent for Prism Shift (10x20 Classic Gravity Arena).
Protocol: Persistent NDJSON over stdin/stdout (1 JSON observation line -> 1 JSON action line).

Demonstrates capabilities impossible in flat linear JSON weights:
- Opponent-aware Prism Nova kill-shot / emergency defense
- Regime switching (survival downstack vs aggressive resonance/line attack)
- Fast pure-Python 10x20 cascade + resonance simulator (<5ms/move)
"""

import json
import sys
from collections import deque


def rotate_cells(cells, rot):
    out = []
    for c in cells:
        dx, dy = int(c["dx"]), int(c["dy"])
        for _ in range(rot):
            dx, dy = -dy, dx
        out.append((dx, dy, int(c["element"]), bool(c["catalyst"])))
    return out


def spawn_y(cells):
    return -min(dy for _, dy, _, _ in cells)


def valid(grid, cells, ox, oy, w, h):
    for dx, dy, _, _ in cells:
        x, y = ox + dx, oy + dy
        if x < 0 or x >= w or y < 0 or y >= h:
            return False
        if grid[y][x] != 0:
            return False
    return True


def cascade(grid, w, h):
    for x in range(w):
        wy = h - 1
        for y in range(h - 1, -1, -1):
            v = grid[y][x]
            if v != 0:
                if wy != y:
                    grid[wy][x] = v
                    grid[y][x] = 0
                wy -= 1


def find_and_clear(grid, w, h):
    to_clear = set()
    purge_elems = set()
    lines = 0
    res_groups = 0

    for y in range(h):
        if all(grid[y][x] != 0 and grid[y][x] != 6 for x in range(w)):
            lines += 1
            for x in range(w):
                to_clear.add((x, y))
                if grid[y][x] > 10:
                    purge_elems.add(grid[y][x] - 10)

    visited = [[False] * w for _ in range(h)]
    for y in range(h):
        for x in range(w):
            v = grid[y][x]
            if v == 0 or visited[y][x]:
                continue
            elem = v - 10 if v > 10 else v
            if elem == 5 or elem == 6:
                visited[y][x] = True
                continue
            q = deque([(x, y)])
            visited[y][x] = True
            grp = []
            while q:
                cx, cy = q.popleft()
                grp.append((cx, cy))
                for nx, ny in ((cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)):
                    if 0 <= nx < w and 0 <= ny < h and not visited[ny][nx]:
                        nv = grid[ny][nx]
                        if nv != 0 and (nv - 10 if nv > 10 else nv) == elem:
                            visited[ny][nx] = True
                            q.append((nx, ny))
            if len(grp) >= 4:
                res_groups += 1
                for gx, gy in grp:
                    to_clear.add((gx, gy))
                    if grid[gy][gx] > 10:
                        purge_elems.add(elem)
                    for nx, ny in ((gx + 1, gy), (gx - 1, gy), (gx, gy + 1), (gx, gy - 1)):
                        if 0 <= nx < w and 0 <= ny < h and grid[ny][nx] == 5:
                            to_clear.add((nx, ny))

    purged = False
    if purge_elems:
        purged = True
        for y in range(h):
            for x in range(w):
                v = grid[y][x]
                if v != 0 and (v - 10 if v > 10 else v) in purge_elems:
                    to_clear.add((x, y))

    for cx, cy in to_clear:
        grid[cy][cx] = 0

    return len(to_clear), lines, res_groups, purged


def evaluate(grid, cells, ox, oy, w, h, danger_mode):
    sim = [row[:] for row in grid]
    for dx, dy, elem, cat in cells:
        sim[oy + dy][ox + dx] = elem + (10 if cat else 0)
    cascade(sim, w, h)

    total_cleared = 0
    total_lines = 0
    total_res = 0
    chains = 0
    purged = False
    for _ in range(5):
        cl, ln, rg, pg = find_and_clear(sim, w, h)
        if cl == 0:
            break
        chains += 1
        total_cleared += cl
        total_lines += ln
        total_res += rg
        purged = purged or pg
        cascade(sim, w, h)

    heights = [0] * w
    holes = 0
    for x in range(w):
        seen = False
        for y in range(h):
            if sim[y][x] != 0:
                if not seen:
                    heights[x] = h - y
                    seen = True
            elif seen:
                holes += 1

    max_h = max(heights)
    sum_h = sum(heights)
    bump = sum(abs(heights[i] - heights[i + 1]) for i in range(w - 1))

    if danger_mode:
        # Emergency downstack & survival regime
        return (
            total_cleared * 38.0
            + total_lines * 85.0
            + total_res * 95.0
            + max(0, chains - 1) * 110.0
            + (120.0 if purged else 0.0)
            - sum_h * 3.8
            - max_h * 14.0
            - holes * 26.0
            - bump * 4.5
        )

    # Normal balanced offense regime
    return (
        total_cleared * 32.0
        + total_lines * 68.0
        + total_res * 105.0
        + max(0, chains - 1) * 95.0
        + (105.0 if purged else 0.0)
        - sum_h * 2.0
        - max_h * 7.5
        - holes * 20.0
        - bump * 3.0
    )


def best_move(grid, piece, w, h, danger_mode):
    best_sc = -1e18
    best_r, best_x = 0, w // 2 - 1
    raw_cells = piece.get("cells", [])
    for r in range(4):
        rc = rotate_cells(raw_cells, r)
        sy = spawn_y(rc)
        for ox in range(w):
            if not valid(grid, rc, ox, sy, w, h):
                continue
            oy = sy
            while valid(grid, rc, ox, oy + 1, w, h):
                oy += 1
            sc = evaluate(grid, rc, ox, oy, w, h, danger_mode)
            if sc > best_sc:
                best_sc = sc
                best_r, best_x = r, ox
    return best_sc, best_r, best_x


def decide(obs):
    w = int(obs.get("width", 10))
    h = int(obs.get("height", 20))
    me = obs.get("self", {})
    opp = obs.get("opponent", {})
    grid = me.get("grid", [[0] * w for _ in range(h)])

    my_max_h = int(me.get("max_height", 0))
    opp_max_h = int(opp.get("max_height", 0))
    pending_g = int(me.get("pending_garbage", 0))
    charge = int(me.get("prism_charge", 0))

    # Opponent-aware & survival-aware Prism Nova trigger
    if charge >= 100 and (my_max_h >= 12 or opp_max_h >= 13 or pending_g >= 3):
        blocks = sum(1 for row in grid for v in row if v != 0)
        if blocks >= 10:
            return {"action": "nova"}

    danger = (my_max_h >= 11) or (pending_g >= 3)
    active = me.get("active_piece", {})
    sc_cur, r_cur, x_cur = best_move(grid, active, w, h, danger)

    if me.get("can_hold", False):
        hold_cand = me.get("hold_piece") or {}
        if not hold_cand:
            nq = me.get("next_queue") or []
            hold_cand = nq[0] if nq else {}
        if hold_cand:
            sc_hold, _, _ = best_move(grid, hold_cand, w, h, danger)
            if sc_hold > sc_cur + (4.0 if danger else 6.5):
                return {"action": "hold"}

    return {"action": "place", "rot": r_cur, "x": x_cur}


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            obs = json.loads(line)
            act = decide(obs)
        except Exception as exc:
            act = {"action": "place", "rot": 0, "x": 4, "error": str(exc)}
        sys.stdout.write(json.dumps(act) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()
