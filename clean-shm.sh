#!/usr/bin/env bash
# Remove leftover SHM segment files, only when no benchmark or test is running.
set -euo pipefail
. "$HOME/g3-linux-run/common.sh"
if pgrep -af "$BENCH_PROCS|dotnet test|go test|testhost" >/dev/null; then
  echo "something is still running; not cleaning:" >&2
  pgrep -af "$BENCH_PROCS|dotnet test|go test|testhost" >&2; exit 1
fi
n=$(find /dev/shm /tmp -maxdepth 1 \( -name 'grpc_shm_*' -o -name 'bench_shm_*' \) | wc -l)
find /dev/shm /tmp -maxdepth 1 \( -name 'grpc_shm_*' -o -name 'bench_shm_*' \) -exec rm -f {} +
echo "removed $n leftover segment files"
