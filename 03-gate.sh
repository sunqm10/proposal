#!/usr/bin/env bash
# On the VM, before the matrix: clone both repos at the frozen SHAs, run both
# test suites and every preset's --smoke. Stops at the first failure.
# About 1.5-2.5 h. Smoke output goes to each repo's out/g3-smoke/ (not data).
#
#   tmux new -s gate 'bash ~/g3-linux-run/03-gate.sh 2>&1 | tee -a ~/g3-out/gate.log'
set -euo pipefail
. "$HOME/g3-linux-run/common.sh"
ulimit -n "$(ulimit -Hn)"
exec 9>/tmp/grfc-g3-bench.lock
flock -n 9 || { echo "the run or another gate holds /tmp/grfc-g3-bench.lock" >&2; exit 1; }

step() { printf '\n==== %s  %s\n' "$(date -u +%FT%TZ)" "$*"; }

step "clone at frozen SHAs"
clone_both
assert_quiet

# ---- Go --------------------------------------------------------------------
cd "$GO_DIR"
export GOTOOLCHAIN=go1.27.4
step "go: -race internal/transport + experimental/shm"
go test -race -count=1 ./internal/transport/ ./experimental/shm/...
bash "$HOME/g3-linux-run/clean-shm.sh"   # mono unit tests leave ~20 segment files
step "go: plugin -race"
( cd plugin/shmsc && go test -race -count=1 ./... )
step "go: plugin GRPC_SHM_HEAVY x3"
( cd plugin/shmsc && GRPC_SHM_HEAVY=1 go test -count=3 ./... -run \
  'CloseRace|ConcurrentDial|Scale|ControlLock|Unprocessed|Refus|StreamLimit|ServerStop|GracefulStop|ListenerClose|Ordering|ZeroLength|Spin|ParkedFrame|SendAllThenRead|BDP|RingClosed|WaitForChange|DeferredPublish|NotifyClose|MultiAnchorNeverPublishes|CommitAfterLastAnchor|AsyncHeaders|ServerStreamContextIndependent' )
step "go: experimental/shm CloseRace, heavy"
GRPC_SHM_HEAVY=1 go test -count=1 -run CloseRace ./experimental/shm/...
bash "$HOME/g3-linux-run/clean-shm.sh"   # mono unit tests leave ~20 segment files

for p in default frame16k spin; do
  step "go: --smoke $p"
  bash benchmark/shmsccmp/run_g3_matrix.sh --smoke --shm-profile "$p" \
    --suites "grfcbench official" --models "multiplexed clients" --go go1.27.4 --host-note "$HOST_NOTE"
  verify_preset go smoke "$p"
  assert_quiet
done

# ---- .NET --------------------------------------------------------------------
cd "$NET_DIR"
step ".NET: restore test + benchmark projects (NuGetAudit=false)"
restore_dotnet_bench
step ".NET: dotnet test (expect 501 passed, default wake = eventfd)"
"$DOTNET_ROOT/dotnet" test test/Grpc.Net.SharedMemory.Tests -c Release --no-restore -p:NuGetAudit=false 2>&1 | tee "$OUT/gate-dotnet-test.log"   # pipefail: a failure stops here
bash "$HOME/g3-linux-run/clean-shm.sh"

for p in default frame16k spin futex; do
  step ".NET: --smoke $p"
  bash benchmark-shm/run_g3_matrix.sh --smoke --dotnet "$DOTNET_ROOT/dotnet" --shm-profile "$p" --host-note "$HOST_NOTE"
  verify_preset dotnet smoke "$p"
  assert_quiet
done

step "GATE OK. All tests and smoke results.json verified (wake.observed = configured, 0 skipped, ring_lag 0). Start 04-run-all.sh"
