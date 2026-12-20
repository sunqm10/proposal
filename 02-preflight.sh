#!/usr/bin/env bash
# Assert the VM is fit for the final run and record a host file.
# Run after 01-prepare-vm.sh and a re-login. Exits non-zero on any failed check.
#
#   bash 02-preflight.sh <out-dir>
set -uo pipefail
. "$HOME/g3-env.sh"
OUT="${1:-$HOME/g3-out}"; mkdir -p "$OUT"
fail=0
check() { if eval "$2"; then printf 'ok    %s\n' "$1"; else printf 'FAIL  %s\n' "$1"; fail=1; fi; }

echo "== machine"
check "not WSL"                         "! grep -qiE 'microsoft|wsl' /proc/version"
check "x86_64 architecture"             "[ \"\$(uname -m)\" = x86_64 ]"
check "16 logical CPUs"                 "[ \"\$(nproc)\" -eq 16 ]"
check "1 NUMA node"                     "[ \"\$(lscpu | awk -F: '/NUMA node\\(s\\)/{gsub(/ /,\"\",\$2);print \$2}')\" = 1 ]"
check "clocksource tsc/hyperv"          "grep -qE 'tsc|hyperv' /sys/devices/system/clocksource/clocksource0/current_clocksource"
check "swap off"                        "[ -z \"\$(swapon --noheadings)\" ]"
check "chrony/ntp synchronised"         "timedatectl show -p NTPSynchronized --value | grep -q yes"
check "/ free >= 5 GiB"                 "[ \"\$(df --output=avail -B1G / | tail -1 | tr -d ' ')\" -ge 5 ]"

echo "== limits"
check "ulimit -Hn >= 65536"             "[ \"\$(ulimit -Hn)\" -ge 65536 ]"
check "ulimit -n  >= 65536"             "[ \"\$(ulimit -n)\" -ge 65536 ]"
check "kernel.pid_max >= 100000"        "[ \"\$(cat /proc/sys/kernel/pid_max)\" -ge 100000 ]"
check "kernel.threads-max >= 100000"    "[ \"\$(cat /proc/sys/kernel/threads-max)\" -ge 100000 ]"
check "net.core.somaxconn >= 4096"      "[ \"\$(cat /proc/sys/net/core/somaxconn)\" -ge 4096 ]"
check "vm.max_map_count >= 262144"      "[ \"\$(cat /proc/sys/vm/max_map_count)\" -ge 262144 ]"
check "user TasksMax infinity/large"    "t=\$(systemctl show -p TasksMax --value user-\$(id -u).slice); [ \"\$t\" = infinity ] || [ \"\$t\" -ge 50000 ]"
check "/dev/shm free >= 8 GiB"          "[ \"\$(df --output=avail -B1G /dev/shm | tail -1 | tr -d ' ')\" -ge 8 ]"
check "/dev/shm has no leftover segs"   "[ -z \"\$(ls /dev/shm | grep -E 'grpc_shm_|bench_shm_' )\" ]"

echo "== toolchains"
check "go is ${GOTOOLCHAIN}"            "go version | grep -q \"\${GOTOOLCHAIN#go}\""
check "one .NET 10 runtime"             "[ \"\$(dotnet --list-runtimes | grep -c 'Microsoft.NETCore.App 10\\.')\" -eq 1 ]"
check "runtime is 10.0.16"             "dotnet --list-runtimes | grep -q 'Microsoft.NETCore.App 10.0.16 '"
check "one ASP.NET 10 runtime"          "[ \"\$(dotnet --list-runtimes | grep -c 'Microsoft.AspNetCore.App 10\\.')\" -eq 1 ]"
check "ASP.NET runtime is 10.0.16"      "dotnet --list-runtimes | grep -q 'Microsoft.AspNetCore.App 10.0.16 '"

echo "== quiet"
check "no benchmark processes"          "! pgrep -af 'RingBench|GrpcClient|GrpcAspNetCoreServer|run_official_harness|grfcbench|benchmain' >/dev/null"
idle=$(mpstat 5 1 | awk '/Average/ {print $NF}')
steal=$(mpstat 5 1 | awk '/Average/ {print $(NF-3)}')
check "idle >= 97% over 5 s (got $idle)" "awk -v i=\"$idle\" 'BEGIN{exit !(i>=97)}'"
check "steal <= 0.5% (got $steal)"       "awk -v s=\"$steal\" 'BEGIN{exit !(s<=0.5)}'"

echo "== host file -> $OUT/host.txt"
{
  echo "captured_utc: $(date -u +%FT%TZ)"
  echo "uname: $(uname -a)"
  echo "cmdline: $(cat /proc/cmdline)"
  echo "vm_size: $(curl -s -H Metadata:true --max-time 3 'http://169.254.169.254/metadata/instance/compute/vmSize?api-version=2021-02-01&format=text' || echo unknown)"
  echo "location: $(curl -s -H Metadata:true --max-time 3 'http://169.254.169.254/metadata/instance/compute/location?api-version=2021-02-01&format=text' || echo unknown)"
  echo "thp: $(cat /sys/kernel/mm/transparent_hugepage/enabled) defrag=$(cat /sys/kernel/mm/transparent_hugepage/defrag) shmem=$(cat /sys/kernel/mm/transparent_hugepage/shmem_enabled)"
  echo "cpuidle: $(cat /sys/devices/system/cpu/cpuidle/current_driver 2>/dev/null)"
  echo "clocksource: $(cat /sys/devices/system/clocksource/clocksource0/current_clocksource)"
  echo "idle_pct_5s: $idle  steal_pct_5s: $steal"
  echo "go: $(go version)"
  echo "dotnet: $(dotnet --version)"; dotnet --list-runtimes
  echo "--- df"; df -h / /srv /dev/shm /tmp 2>/dev/null || df -h / /dev/shm
  echo "--- lscpu"; lscpu
  echo "--- vulnerabilities"; grep -H . /sys/devices/system/cpu/vulnerabilities/*
  echo "--- mdatp"; command -v mdatp >/dev/null && mdatp health || echo "not installed"
} > "$OUT/host.txt" 2>&1

[ "$fail" -eq 0 ] && echo "PREFLIGHT OK" || { echo "PREFLIGHT FAILED"; exit 1; }
