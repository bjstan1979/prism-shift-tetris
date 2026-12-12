GEMINI_BOT_V11 (Linux x86_64 Native Binary - Nuitka Compiled)
=============================================================
1. Keep `gemini_bot_v11` and `gemini_bot_v11.json` in the same Linux/WSL directory (avoid /mnt/c).
2. Ensure executable permission:
     chmod +x gemini_bot_v11
3. Load `gemini_bot_v11.json` directly in the headless duel runner (or game UI):
     /home/stan/bin/godot --headless --path /home/stan/projects/prism-shift-tetris --script duel_runner.gd -- \
       DUEL_BEST_OF=5 DUEL_LEFT=agent DUEL_RIGHT=agent \
       DUEL_LEFT_PATH=/home/stan/projects/prism-shift-tetris/agents/gemini_bot_v11.json \
       DUEL_RIGHT_PATH=/path/to/opponent.json

Requirements: Linux x86_64, GLIBC >= 2.38 (WSL2 Ubuntu 24.04+).
