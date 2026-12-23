# Shared by the gate and run scripts. Sourced, not executed.
. "$HOME/g3-env.sh"

GO_REPO_URL="https://github.com/sunqm10/grpc-go-shmem.git"
GO_BRANCH="bench/shm-v1.86-grfc-g3"
GO_BENCH_SHA="35a5c361c86793a210e217c1c0dc870ec8407aad"   # transport feat/shm-v1.86 cb84bd77c is its ancestor
NET_REPO_URL="https://github.com/sunqm10/grpc-dotnet-shm.git"
NET_BRANCH="bench/grfc-g3"
NET_BENCH_SHA="81ecf96471ea85bf656031085d435659c31158cc"  # transport fix/shm-flow-control 7aa88eb2, same src/ and test/

ROOT=/srv/g3
GO_DIR="$ROOT/grpc-go"
NET_DIR="$ROOT/grpc-dotnet-shm"
OUT="$HOME/g3-out"
mkdir -p "$OUT"

BENCH_PROCS='RingBench|GrpcClient|GrpcAspNetCoreServer|run_official_harness|grfcbench|benchmain|udsctl'

# Describes the machine; it must not claim the host was idle (measured per block).
vm_size=$(curl -s -H Metadata:true --max-time 3 'http://169.254.169.254/metadata/instance/compute/vmSize?api-version=2021-02-01&format=text' || echo unknown)
HOST_NOTE="Azure ${vm_size}, $(lscpu | awk -F: '/Model name/{sub(/^ +/,"",$2);print $2; exit}'), $(nproc) vCPUs, $(free -g | awk '/Mem:/{print $2}') GiB, $(. /etc/os-release; echo "$PRETTY_NAME") kernel $(uname -r), dedicated VM"

clone_at() {  # <url> <branch> <dir> <sha>
  if [ ! -d "$3/.git" ]; then
    sudo mkdir -p "$ROOT" && sudo chown "$USER" "$ROOT"
    git clone --branch "$2" "$1" "$3"
  fi
  if ! git -C "$3" cat-file -e "$4^{commit}" 2>/dev/null; then
    git -C "$3" fetch -q origin "$2"
  fi
  git -C "$3" checkout -q --detach "$4"
  [ "$(git -C "$3" rev-parse HEAD)" = "$4" ] || { echo "HEAD != $4 in $3" >&2; exit 1; }
  [ -z "$(git -C "$3" status --porcelain --untracked-files=no)" ] || { echo "$3 is dirty" >&2; exit 1; }
}

clone_both() {
  clone_at "$GO_REPO_URL"  "$GO_BRANCH"  "$GO_DIR"  "$GO_BENCH_SHA"
  clone_at "$NET_REPO_URL" "$NET_BRANCH" "$NET_DIR" "$NET_BENCH_SHA"
}

assert_quiet() {
  if pgrep -af "$BENCH_PROCS" >/dev/null; then
    echo "a benchmark process is already running:" >&2; pgrep -af "$BENCH_PROCS" >&2; exit 1
  fi
  if ls /dev/shm /tmp 2>/dev/null | grep -qE 'grpc_shm_|bench_shm_'; then
    echo "leftover SHM segments in /dev/shm or /tmp (run: bash ~/g3-linux-run/clean-shm.sh)" >&2; exit 1
  fi
}

# Pre-restore the .NET test and benchmark projects (run_g3_matrix.sh builds
# with --no-restore; Directory.Build.props sets TreatWarningsAsErrors=true).
restore_dotnet_bench() {
  local p
  for p in \
    test/Grpc.Net.SharedMemory.Tests/Grpc.Net.SharedMemory.Tests.csproj \
    benchmark-shm/ringbench/RingBench.csproj \
    perf/benchmarkapps/GrpcAspNetCoreServer/GrpcAspNetCoreServer.csproj \
    perf/benchmarkapps/GrpcClient/GrpcClient.csproj; do
    if [ ! -f "$NET_DIR/$(dirname "$p")/obj/project.assets.json" ]; then
      "$DOTNET_ROOT/dotnet" restore "$NET_DIR/$p" -p:NuGetAudit=false -v q --nologo
    fi
  done
}

verify_udsctl() {
  python3 - /srv/g3/udsctl.jsonl <<'PY'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
if not p.is_file():
    sys.exit(f"verify_udsctl: missing {p}")
lines = [l for l in p.read_text(encoding="utf-8").splitlines() if l.strip()]
if len(lines) != 64:
    sys.exit(f"verify_udsctl: expected 64 lines in {p}, got {len(lines)}")
for i, line in enumerate(lines, 1):
    row = json.loads(line)
    if row.get("failed_calls", 0) != 0 or row.get("ops", 0) <= 0:
        sys.exit(f"verify_udsctl: bad row {i}: {row}")
print(f"verify_udsctl OK: 64 rows, 0 failed_calls ({p})")
PY
}

# Guard against swallowed non-zero exits in run_g3_matrix.sh's run_block.
# Usage: verify_preset <go|dotnet> <smoke|full> <preset>
verify_preset() {
  local lang="$1" mode="$2" preset="$3" base sha suites
  if [ "$lang" = go ]; then
    base="$GO_DIR/benchmark/shmsccmp/out/$([ "$mode" = smoke ] && echo g3-smoke || echo g3)/linux"
    sha="$GO_BENCH_SHA"
    suites="grfcbench official"
  else
    base="$NET_DIR/benchmark-shm/out/$([ "$mode" = smoke ] && echo g3-smoke || echo g3)/linux"
    sha="$NET_BENCH_SHA"
    suites="ringbench official"
  fi
  [ "$preset" = default ] || base="$base/profile-$preset"

  python3 - "$lang" "$mode" "$preset" "$base" "$sha" "$suites" <<'PY'
import json, pathlib, sys
lang, mode, preset, base_s, expected_sha, suites_s = sys.argv[1:7]
base = pathlib.Path(base_s)
suites = suites_s.split()
errors = []
for suite in suites:
    for arm in ("default", "equal"):
        p = base / suite / arm / "results.json"
        if not p.is_file():
            errors.append(f"missing {p}")
            continue
        try:
            d = json.loads(p.read_text(encoding="utf-8"))
        except Exception as e:
            errors.append(f"invalid JSON {p}: {e}")
            continue
        if d.get("commit") != expected_sha:
            errors.append(f"{p}: commit {d.get('commit')} != {expected_sha}")
        if d.get("dirty"):
            errors.append(f"{p}: dirty=True")
        runs = d.get("runs") or []
        shm_runs = [r for r in runs if r.get("transport") == "shm"]
        if not runs or not shm_runs:
            errors.append(f"{p}: empty runs (total={len(runs)}, shm={len(shm_runs)})")
        if mode == "full" and not d.get("complete"):
            errors.append(f"{p}: complete={d.get('complete')} (expected True)")
        if mode == "smoke":
            if lang == "dotnet" and not d.get("complete"):
                errors.append(f"{p}: smoke complete={d.get('complete')} (expected True)")
            skipped = d.get("skipped") or []
            if skipped:
                errors.append(f"{p}: smoke has {len(skipped)} skipped entries")
            for idx, r in enumerate(shm_runs):
                w = r.get("wake") or {}
                cfg, obs = w.get("configured"), w.get("observed")
                if not cfg or obs != cfg:
                    errors.append(f"{p}: shm run[{idx}] wake mismatch configured={cfg!r} observed={obs!r}")
                if lang == "dotnet":
                    lag = r.get("ring_lag_bytes")
                    if lag not in (None, 0):
                        errors.append(f"{p}: shm run[{idx}] ring_lag_bytes={lag}")
if errors:
    for e in errors:
        print("VERIFY FAIL:", e, file=sys.stderr)
    sys.exit(1)
print(f"verify_preset OK: {lang} {mode} {preset} ({base})")
PY
}
