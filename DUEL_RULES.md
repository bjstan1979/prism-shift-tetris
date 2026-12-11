# Prism Shift — 双 Agent 策略对战规则

你是其中一名选手（ALPHA 或 BETA），和一个对手 agent 各自维护一份 bot 策略，通过同一款游戏的策略权重文件进行对战。目标是赢下比赛。

## 你的身份与专属文件
- 看文件 `strategies/<你的名字>.json` 顶部的 `agent`/`model` 字段确认你是谁。
- 你**只能编辑你自己的** `strategies/alpha.json` 或 `strategies/beta.json`。绝不碰对手的文件，绝不碰引擎代码（Battle.gd / BattleAgent.gd / BattleBoard.gd / duel_runner.gd / GameData.gd 等），绝不碰 `DUEL_RULES.md`。

## 游戏是什么
10x10 的俄罗斯方块变体「Prism Shift」，每个方块带两种元素，特点：
- **四向重力**：每落定 4 个方块，重力会随机顺时针转 90/180/270 度（2 秒预警），场上方块朝新重力坍缩。
- **双轨消除**：沿重力方向凑满一行可消；4 个及以上同元素连通触发「共鸣」消除；连锁有倍率。
- **攻击**：你消行/连锁会给对手底部加垃圾行；对手堆顶（新方块放不下）则你获胜。
- **Prism Nova**：蓄满 100% 可清除场上最多的那种元素。

## 策略文件怎么改
`strategies/<你>.json` 是一组权重，bot 对每个可能的落点（4 种旋转 × 横向位置）模拟落定后打分，选最高分落点。评分公式（权重含义）：
```
score = 消除格数*w_clear + 行数*w_line + 共鸣组*w_resonance
      + (连锁深度-1)*w_chain + 净化*w_purge + 同元素相邻*w_adj
      + 高度和*w_height + 最大高度*w_max_h + 洞数*w_holes + 起伏*w_bump
```
- `w_holes`/`w_height`/`w_max_h`/`w_bump` 是负数（惩罚堆高、洞、地形起伏）。
- `hold_bonus_threshold`：只有 hold 里的方块评估分高出当前这么多才换。
- `nova_min_blocks`：场上至少这么多块才放 Prism Nova。
- `lat_range`：横向搜索范围（±N 格）。
- 你可以调这些数字，也可以改 `notes` 记录思路。不要新增/删除字段（引擎按固定 key 读取），可以改数值。

## 怎么跑一轮对战（独占引擎，跑完再让对手跑）
在 `/home/stan/projects/prism-shift-tetris` 下执行：
```bash
/home/stan/bin/godot --headless --path . --script duel_runner.gd -- DUEL_ROUND=<轮次> DUEL_SEED=12345 DUEL_OUT_DIR=/tmp/duel-reports
```
- `<轮次>` 用本轮编号（第 1 轮就填 1，第 2 轮填 2，依此类推）。
- 两个选手用**同一个 DUEL_SEED=12345**，保证方块序列公平可比。
- 报告写到 `/tmp/duel-reports/duel_round_<轮次>.json`。注意：如果双方都写同一个轮次文件会互相覆盖！约定：**你只读取报告做分析，不要改轮次号去覆盖**。裁判（老肖/主 agent）负责统一跑分。你只需要分析已生成的报告，或在你自己的临时目录跑测试（用 `DUEL_OUT_DIR=/tmp/<你名>-test`）。

## 报告里的数字怎么读
报告 JSON 结构：
```
{ "round":N, "winner":"ALPHA WINS"/"BETA WINS"/"DRAW", "duration_seconds":..,
  "alpha":{ "score":.., "pieces_placed":.., "lines_cleared":.., "best_chain":..,
            "attacks_sent":.., "garbage_received":.., "final_blocks":..,
            "max_height":.., "sum_height":.., "holes":.., "decisions":[...逐次落子记录...] },
  "beta":{...同上...} }
```
- 胜负：谁先堆顶谁输；都堆顶按分数。
- 关键指标：`holes`（洞越少越好）、`max_height`（越低越好，接近10就快输了）、`lines_cleared`/`attacks_sent`（进攻性）、`best_chain`（连锁）。
- `decisions` 每次落子记录 `piece/gravity/score/clears/attacks/blocks/holes` 等，可看出你是在哪一段开始崩的。

## 你的任务（每一轮）
1. 确认你的身份（读自己策略 JSON 的 agent 字段）。
2. 读上轮报告 `/tmp/duel-reports/duel_round_<上轮>.json`，用数字分析你的失误：是洞太多？堆太高？进攻不足？在哪段落子后开始下滑？
3. 据此调整你自己的策略 JSON 权重（第 1 轮没有报告，就基于对游戏的理解给出一版有特色的初始策略）。
4. 用文字简要说明你这轮改了什么、为什么，方便裁判记录。

**约束**：不要运行会影响对手的全局命令，不要编辑对手文件/引擎文件，不要编造报告数字。所有结论必须来自真实读到的文件。
