#!/usr/bin/env bash
# The gRFC G3 final matrix on the Linux VM: both languages, strictly one at a
# time, in priority order. Resumable: re-run the same command after any
# interruption (each driver resumes its own cells; finished presets are skipped).
#
#   tmux new -s g3 'bash ~/g3-linux-run/04-run-all.sh 2>&1 | tee -a ~/g3-out/run-all.log'
#
# Never commit on the VM: committing moves HEAD and both drivers refuse to
# resume across a commit.
set -euo pipefail
. "$HOME/g3-linux-run/common.sh"

GO_DRIVER="bash $GO_DIR/benchmark/shmsccmp/run_g3_matrix.sh --suites \"grfcbench official\" --models \"multiplexed clients\" --go go1.27.4 --host-note \"$HOST_NOTE\""
NET_DRIVER="bash $NET_DIR/benchmark-shm/run_g3_matrix.sh --dotnet $DOTNET_ROOT/dotnet --host-note \"$HOST_NOTE\""

# <name>|<language>|<command, run from that repository's root>   (hours: Windows-preview estimates)
# Minimal citable set = go-udsctl + go-default + net-default (~44 h).
PLAN=(
  "go-udsctl|go|bash $HOME/g3-linux-run/go-udsctl.sh"            # ~0.8 h  D1 stock v1.86.0 UDS control
  "go-default|go|$GO_DRIVER"                                     # ~20.4 h
  "net-default|dotnet|$NET_DRIVER --shm-profile default"         # ~23 h   eventfd
  "go-frame16k|go|$GO_DRIVER --shm-profile frame16k"             # ~9.8 h
  "net-frame16k|dotnet|$NET_DRIVER --shm-profile frame16k"       # ~11 h
  "go-spin|go|$GO_DRIVER --shm-profile spin"                     # ~12 h
  "net-spin|dotnet|$NET_DRIVER --shm-profile spin"               # ~13 h   futex + spin
  "net-futex|dotnet|$NET_DRIVER --shm-profile futex"             # ~7 h    reduced, c1-c100
)

exec 9>/tmp/grfc-g3-bench.lock
flock -n 9 || { echo "another run or gate holds /tmp/grfc-g3-bench.lock" >&2; exit 1; }
ulimit -n "$(ulimit -Hn)"

clone_both
restore_dotnet_bench
pgrep -f 'mpstat 5' >/dev/null || nohup mpstat 5 >> "$OUT/mpstat.log" 2>&1 9>&- </dev/null &   # %steal must stay ~0; close fd 9 so lock is not inherited

echo "host note: $HOST_NOTE"
for entry in "${PLAN[@]}"; do
  IFS='|' read -r name lang cmd <<<"$entry"
  [ -f "$OUT/.done-$name" ] && { echo "== skip $name (done)"; continue; }
  dir=$GO_DIR; [ "$lang" = dotnet ] && dir=$NET_DIR
  assert_quiet
  echo "== $(date -u +%FT%TZ) start $name"
  set +e
  ( cd "$dir" && eval "$cmd" ) 2>&1 | tee -a "$OUT/$name.log"
  rc=${PIPESTATUS[0]}
  set -e
  echo "== $(date -u +%FT%TZ) end $name rc=$rc"
  [ "$rc" -eq 0 ] || { echo "$name failed (rc=$rc): look at $OUT/$name.log, fix, re-run to resume" >&2; exit "$rc"; }
  if [ "$name" = go-udsctl ]; then
    verify_udsctl
  else
    verify_preset "$lang" full "${name#*-}"
  fi
  assert_quiet
  touch "$OUT/.done-$name"
done

echo "== all presets done. Copy off the VM:"
echo "   $OUT  /srv/g3/udsctl.jsonl"
echo "   $GO_DIR/benchmark/shmsccmp/out/g3/linux/"
echo "   $NET_DIR/benchmark-shm/out/g3/linux/"
