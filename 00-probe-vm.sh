#!/usr/bin/env bash
# Read-only probe of a candidate Linux VM before running gRFC G3 benchmarks.
# Makes no changes to the system. Paste the full output back to the coordinator.
set -u

sec() { printf '\n===== %s =====\n' "$*"; }

sec "BASIC"
echo "utc: $(date -u +%FT%TZ)"
echo "user: $(whoami)  uid=$(id -u)  groups=$(id -Gn)"
echo "host: $(hostname)  arch=$(uname -m)"
echo "uname: $(uname -a)"
[ -r /etc/os-release ] && grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release
echo "wsl: $(grep -qiE 'microsoft|wsl' /proc/version && echo YES || echo NO)"
echo "uptime: $(uptime)"
echo "sudo_nopasswd: $(sudo -n true 2>/dev/null && echo YES || echo NO_OR_NEEDS_PASS)"

sec "EXISTING G3 STATE & PROCESSES"
echo "tmux_sessions:"
if command -v tmux >/dev/null 2>&1; then
  tmux ls 2>&1 || true
else
  echo "  (tmux not installed)"
fi
echo "lock_file: $(ls -l /tmp/grfc-g3-bench.lock 2>/dev/null || echo none)"
echo "g3_out:"
ls -la "$HOME/g3-out" 2>/dev/null || echo "  (none)"
echo "srv_g3:"
ls -la /srv/g3 2>/dev/null || echo "  (none)"
for d in /srv/g3/grpc-go /srv/g3/grpc-dotnet-shm; do
  if [ -d "$d/.git" ]; then
    echo "repo $d: HEAD=$(git -C "$d" rev-parse HEAD 2>/dev/null || echo err) dirty=$(git -C "$d" status --porcelain --untracked-files=no 2>/dev/null | wc -l)"
  fi
done
echo "existing_results_json:"
find /srv/g3 "$HOME" -maxdepth 7 -name 'results.json' 2>/dev/null | head -n 30 || true
echo "udsctl_lines: $([ -f /srv/g3/udsctl.jsonl ] && wc -l < /srv/g3/udsctl.jsonl || echo none)"
echo "g3_related_procs:"
pgrep -af 'RingBench|GrpcClient|GrpcAspNetCoreServer|run_official_harness|grfcbench|benchmain|udsctl|run_g3_matrix|03-gate|04-run-all|mpstat' 2>/dev/null || echo "  (none)"
echo "leftover_shm:"
ls /dev/shm /tmp 2>/dev/null | grep -E 'grpc_shm_|bench_shm_' | head -n 20 || echo "  (none)"

sec "HARDWARE & CLOUD"
vm_size=$(curl -s -H Metadata:true --max-time 2 'http://169.254.169.254/metadata/instance/compute/vmSize?api-version=2021-02-01&format=text' 2>/dev/null || true)
vm_loc=$(curl -s -H Metadata:true --max-time 2 'http://169.254.169.254/metadata/instance/compute/location?api-version=2021-02-01&format=text' 2>/dev/null || true)
echo "azure_imds: vmSize=${vm_size:-unknown} location=${vm_loc:-unknown}"
lscpu 2>/dev/null | grep -E 'Model name|Architecture|CPU\(s\)|Thread\(s\) per core|Core\(s\) per socket|Socket\(s\)|NUMA node\(s\)|Hypervisor|Virtualization' || true
echo "clocksource: $(cat /sys/devices/system/clocksource/clocksource0/current_clocksource 2>/dev/null || echo unknown)"
echo "thp: $(cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null || echo unknown)"
echo "swap: $(swapon --noheadings 2>/dev/null | tr '\n' ';' || echo none)"
echo "ntp_sync: $(timedatectl show -p NTPSynchronized --value 2>/dev/null || echo unknown)"
echo "memory:"
free -h 2>/dev/null || true
echo "disks:"
df -h / /tmp /dev/shm /srv 2>/dev/null || df -h / /tmp /dev/shm 2>/dev/null || true

sec "CPU QUIESCENCE (3s sample)"
if command -v mpstat >/dev/null 2>&1; then
  mpstat 1 3 2>/dev/null || true
elif command -v python3 >/dev/null 2>&1; then
  python3 - <<'PY'
import time
def read():
    with open('/proc/stat') as f:
        p = [int(x) for x in f.readline().split()[1:]]
    return p
a = read(); time.sleep(3); b = read()
d = [y - x for x, y in zip(a, b)]
tot = sum(d) or 1
idle = (d[3] + (d[4] if len(d) > 4 else 0)) * 100.0 / tot
steal = (d[7] if len(d) > 7 else 0) * 100.0 / tot
print(f"proc_stat_3s: idle={idle:.2f}% steal={steal:.2f}% busy={100.0-idle:.2f}%")
PY
else
  echo "(no mpstat or python3)"
fi

sec "LIMITS & BACKGROUND SERVICES"
echo "ulimit_n: soft=$(ulimit -Sn) hard=$(ulimit -Hn) nproc_soft=$(ulimit -Su)"
for k in kernel.pid_max kernel.threads-max vm.max_map_count net.core.somaxconn; do
  printf '%s = %s\n' "$k" "$(sysctl -n "$k" 2>/dev/null || cat "/proc/sys/${k//./\/}" 2>/dev/null || echo unknown)"
done
echo "user_TasksMax: $(systemctl show -p TasksMax --value "user-$(id -u).slice" 2>/dev/null || echo unknown)"
for u in unattended-upgrades apt-daily.timer apt-daily-upgrade.timer systemd-oomd walinuxagent; do
  st=$(systemctl is-active "$u" 2>/dev/null || true)
  printf 'service %-25s %s\n' "$u" "${st:-inactive/absent}"
done
echo "mdatp: $(command -v mdatp >/dev/null 2>&1 && (mdatp health --field healthy 2>/dev/null || echo installed) || echo not_installed)"

sec "TOOLCHAINS & PACKAGES"
for c in git curl tmux jq python3 gcc mpstat go dotnet; do
  p=$(command -v "$c" 2>/dev/null || true)
  printf '%-10s %s\n' "$c" "${p:-MISSING}"
done
[ -x /usr/local/go/bin/go ] && echo "usr_local_go: $(/usr/local/go/bin/go version 2>/dev/null)"
command -v go >/dev/null 2>&1 && echo "path_go: $(go version 2>/dev/null)"
for d in "$HOME/.dotnet/dotnet" "$(command -v dotnet 2>/dev/null || true)"; do
  if [ -n "$d" ] && [ -x "$d" ]; then
    echo "dotnet($d): $($d --version 2>/dev/null)"
    $d --list-runtimes 2>/dev/null | sed 's/^/  /'
    break
  fi
done
command -v python3 >/dev/null 2>&1 && python3 --version
dpkg -s libicu74 >/dev/null 2>&1 && echo "libicu74: installed" || echo "libicu74: MISSING"
[ -f "$HOME/g3-env.sh" ] && { echo "g3-env.sh:"; cat "$HOME/g3-env.sh"; }

sec "NETWORK CONNECTIVITY"
for url in \
  https://github.com/sunqm10/grpc-go-shmem.git/info/refs?service=git-upload-pack \
  https://go.dev/dl/ \
  https://proxy.golang.org \
  https://dot.net/v1/dotnet-install.sh \
  https://api.nuget.org/v3/index.json; do
  code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 6 "$url" 2>&1 || true)
  printf '%-75s -> %s\n' "$url" "$code"
done

echo ""
echo "===== PROBE DONE ====="
