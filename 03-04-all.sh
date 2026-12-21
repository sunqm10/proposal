#!/usr/bin/env bash
# Run 03-gate.sh followed by 04-run-all.sh with strict pipefail so any gate
# failure stops immediately and never starts 04-run-all.sh.
#
#   tmux new-session -d -s g3-main 'bash ~/g3-linux-run/03-04-all.sh'
set -euo pipefail
OUT="$HOME/g3-out"
mkdir -p "$OUT"
bash "$HOME/g3-linux-run/03-gate.sh" 2>&1 | tee -a "$OUT/gate.log"
bash "$HOME/g3-linux-run/04-run-all.sh" 2>&1 | tee -a "$OUT/run-all.log"
