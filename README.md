# Prism Shift (棱镜偏移)

An original **4-Way Gravity & Elemental Resonance** puzzle game built for **Godot 4.7** (GL Compatibility, zero external asset dependencies—all visuals and synth SFX are procedurally generated).

---

## Core Original Mechanics

Unlike traditional Tetris where seven monochrome tetrominoes only fall downward and clear horizontal rows, **Prism Shift** takes place in a **10×10 Square Arena** built around four interlocking mechanics:

### 1. Rotatable 4-Way Gravity Field (`Q` / `E`)
- Gravity can pull in **any of the 4 cardinal directions**: **Down (↓)**, **Left (←)**, **Up (↑)**, and **Right (→)**.
- You get **1 Gravity Shift per spawned piece** (resets each time a piece locks).
- Rotating gravity immediately **cascades every settled block** on the 10×10 board toward the new gravity floor—turning gravity itself into an offensive combo tool—and switches the spawn edge and falling direction of the active piece.

### 2. Chimera Dual-Element Polyominoes
- Pieces range from **2-cell Dominoes** up to the rare **5-cell Prism Cross**, and each piece carries **2 different Elemental Polarities** across its cells:
  - **Solar (Amber)** — Diamond glyph
  - **Frost (Ice Blue)** — Crosshair glyph
  - **Pulse (Magenta)** — Ring glyph
  - **Verdant (Emerald)** — Triangle glyph

### 3. Dual-Track Clearing & Cascade Chains
Whenever a piece locks or gravity shifts, the board resolves reactions in a **chain loop**:
- **Track A — Polarity Line Clear**: Filling a complete **row** (under ↓ / ↑ gravity) or **column** (under ← / → gravity) clears the entire line.
- **Track B — 4+ Elemental Resonance**: Any **4 or more orthogonally connected blocks** of the same element detonate in a Resonance Burst.
- **Gravity Cascades**: After every clear, remaining blocks fall into the newly opened gaps along the active gravity vector. If that cascade forms new 4+ clusters or full lines, a **Chain Reaction (`x2`, `x3`, `x4`...)** triggers automatically with escalating score multipliers.

### 4. Prism Catalyst (`★`) & Prism Nova (`F`)
- **Prism Catalyst (`★`)**: Every 5th spawned piece contains a glowing white-star Catalyst cell. Including a Catalyst in any Line Clear or 4+ Resonance triggers a **Prism Purge**, vaporizing **every block of that element** across the entire 10×10 arena.
- **Prism Nova (`F`)**: Clearing blocks charges the **Prism Nova** meter (`0%–100%`). At `100%`, press `F` to vaporize the most abundant element currently on the board and kick off a fresh cascade.

---

## Controls

| Key | Action |
| :--- | :--- |
| `←` `→` `↑` `↓` / `W` `A` `S` `D` | Move piece (perpendicular to gravity) / Soft Drop (along gravity) |
| `Space` | Hard Drop (instant slam in gravity direction) |
| `Z` / `X` (or `J` / `K`) | Rotate active piece CCW / CW (with wall kicks) |
| `Q` / `E` | Rotate Gravity Field 90° CCW / CW (1 shift per piece) |
| `C` / `Shift` | Hold / Swap piece |
| `F` | Activate **Prism Nova** (when charge reaches 100%) |
| `P` / `Esc` | Pause / Resume |
| `R` | Restart game |
| `M` | Mute / Unmute procedural synth SFX |

*(Tip: When gravity is `DOWN`, pressing `↑` / `W` also rotates the active piece clockwise.)*

---

## Running in Godot 4.7

1. Open **Godot 4.7**.
2. Click **Import** and select `prism-shift-tetris/project.godot`.
3. Press **F5** (or click **Run Project**) to launch immediately.

---

## Project Structure

```text
prism-shift-tetris/
├── project.godot          # Godot 4.7 configuration (GL Compatibility, 1120x760)
├── icon.svg               # Project icon
├── README.md              # Game rules, controls, and setup guide
├── scenes/
│   └── Main.tscn          # Main scene (Control root + AudioSynth)
└── scripts/
    ├── GameData.gd        # Grid constants, elements, Chimera shapes, gravity math
    ├── AudioSynth.gd      # Procedural 16-bit PCM AudioStreamWAV synth SFX
    ├── BoardView.gd       # 10x10 arena renderer, glyphs, ghost, particles, popups
    ├── PiecePreview.gd    # Next & Hold piece preview renderer
    └── Main.gd            # Game loop, 4-way gravity cascade, BFS resonance, HUD
```
