#!/usr/bin/env bash
# Safely stop any active Round-4 run, archive Round-4 logs/results, clean SHM
# leftovers, and wipe Round-4 output dirs so Round 5 starts cleanly at the new
# frozen SHAs without commit-guard or mixed-cell conflicts.
set -euo pipefail
. "$HOME/g3-linux-run/common.sh"

echo "== 1. stopping g3-main tmux and any active benchmark/driver processes"
tmux kill-session -t g3-main 2>/dev/null || true
pkill -f '03-04-all\.sh|03-gate\.sh|04-run-all\.sh|run_g3_matrix\.sh|mpstat 5' 2>/dev/null || true
pkill -f "$BENCH_PROCS" 2>/dev/null || true
for _ in 1 2 3 4 5; do
  if ! pgrep -af "$BENCH_PROCS|03-gate|04-run-all|run_g3_matrix" >/dev/null; then
    break
  fi
  sleep 1
done
if pgrep -af "$BENCH_PROCS|03-gate|04-run-all|run_g3_matrix" >/dev/null; then
  echo "benchmark processes still alive; stop them first:" >&2
  pgrep -af "$BENCH_PROCS|03-gate|04-run-all|run_g3_matrix" >&2
  exit 1
fi

echo "== 2. cleaning leftover SHM segments"
bash "$HOME/g3-linux-run/clean-shm.sh"

echo "== 3. archiving Round-4 artifacts -> ~/g3-round4-archive.tar.gz"
tar -czf "$HOME/g3-round4-archive.tar.gz" --ignore-failed-read --warning=no-file-changed \
  -C "$HOME" g3-out \
  -C /srv/g3 \
    udsctl.jsonl \
    grpc-go/benchmark/shmsccmp/out/g3/linux \
    grpc-dotnet-shm/benchmark-shm/out/g3/linux || [ $? -eq 1 ]
ls -lh "$HOME/g3-round4-archive.tar.gz"

echo "== 4. resetting output dirs while keeping host.txt & prepare.log"
TMPKEEP=$(mktemp -d)
[ -f "$OUT/host.txt" ] && cp "$OUT/host.txt" "$TMPKEEP/"
[ -f "$OUT/prepare.log" ] && cp "$OUT/prepare.log" "$TMPKEEP/"
rm -rf "$OUT" \
       /srv/g3/udsctl.jsonl \
       "$GO_DIR/benchmark/shmsccmp/out/g3/linux" \
       "$GO_DIR/benchmark/shmsccmp/out/g3-smoke/linux" \
       "$NET_DIR/benchmark-shm/out/g3/linux" \
       "$NET_DIR/benchmark-shm/out/g3-smoke/linux"
mkdir -p "$OUT"
[ -f "$TMPKEEP/host.txt" ] && cp "$TMPKEEP/host.txt" "$OUT/"
[ -f "$TMPKEEP/prepare.log" ] && cp "$TMPKEEP/prepare.log" "$OUT/"
rm -rf "$TMPKEEP"

echo "== RESET FOR ROUND 5 OK. Next:"
echo "   tmux new-session -d -s g3-main 'bash ~/g3-linux-run/03-04-all.sh'"
