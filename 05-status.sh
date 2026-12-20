#!/usr/bin/env bash
# Read-only status dashboard for background gRFC G3 VM runs.
set -u
OUT="${1:-$HOME/g3-out}"

echo "===== $(date -u +%FT%TZ)  G3 STATUS ====="
echo "-- tmux sessions:"
tmux ls 2>&1 || true

echo ""
echo "-- active benchmark/gate processes:"
pgrep -af '01-prepare-vm|03-gate|04-run-all|run_g3_matrix|RingBench|GrpcClient|GrpcAspNetCoreServer|run_official_harness|grfcbench|benchmain|udsctl|go test|dotnet test' || echo "  (none)"

echo ""
echo "-- preset progress ($OUT):"
for name in go-udsctl go-default net-default go-frame16k net-frame16k go-spin net-spin net-futex; do
  if [ -f "$OUT/.done-$name" ]; then
    printf '  [DONE] %s  (%s)\n' "$name" "$(stat -c %y "$OUT/.done-$name" 2>/dev/null | cut -d. -f1)"
  elif [ -f "$OUT/$name.log" ]; then
    printf '  [RUN ] %s  (log: %s bytes)\n' "$name" "$(stat -c %s "$OUT/$name.log" 2>/dev/null)"
  else
    printf '  [WAIT] %s\n' "$name"
  fi
done

echo ""
echo "-- disk & /dev/shm:"
df -h / /dev/shm 2>/dev/null || true

if [ -f "$OUT/mpstat.log" ]; then
  echo ""
  echo "-- latest mpstat:"
  tail -n 5 "$OUT/mpstat.log"
fi

for logf in "$OUT/run-all.log" "$OUT/gate.log" "$OUT/prepare.log"; do
  if [ -f "$logf" ]; then
    echo ""
    echo "-- tail -n 15 $logf:"
    tail -n 15 "$logf"
    break
  fi
done
