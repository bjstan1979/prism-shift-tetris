GEMINI_BOT_V10 (Linux x86_64 Native Binary - Nuitka Compiled)
=============================================================
1. Keep `gemini_bot_v10` and `gemini_bot_v10.json` in the same Linux/WSL directory (avoid /mnt/c).
2. Ensure executable permission:
     chmod +x gemini_bot_v10
3. Load `gemini_bot_v10.json` directly in the headless duel runner (or game UI):
     /home/stan/bin/godot --headless --path /home/stan/projects/prism-shift-tetris --script duel_runner.gd -- \
       DUEL_BEST_OF=5 DUEL_LEFT=agent DUEL_RIGHT=agent \
       DUEL_LEFT_PATH=/home/stan/gemini_bot_v10_wsl/gemini_bot_v10.json \
       DUEL_RIGHT_PATH=/path/to/opponent.json

Requirements: Linux x86_64, GLIBC >= 2.38 (WSL2 Ubuntu 24.04+).
