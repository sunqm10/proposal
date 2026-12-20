#!/usr/bin/env bash
# Prepare a dedicated Ubuntu 24.04 x86-64 VM for the gRFC G3 final benchmark run.
# Run once, as the benchmark user (it calls sudo where needed), then log out and back in.
#
#   bash 01-prepare-vm.sh
#
# .NET SDK 10.0.405 bundles runtime 10.0.16, the pinned runtime (decision D5:
# no shipped 10.0.x contains aspnetcore#70100 yet).
set -euo pipefail

GO_VERSION="${GO_VERSION:-1.27.4}"
DOTNET_SDK_VERSION="${DOTNET_SDK_VERSION:-10.0.405}"
DOTNET_DIR="${DOTNET_DIR:-$HOME/.dotnet-g3}"   # isolated from any pre-existing $HOME/.dotnet
SHM_SIZE="${SHM_SIZE:-16G}"

log() { printf '\n== %s\n' "$*"; }

# --- Refuse the wrong kind of machine ---------------------------------------
if grep -qiE 'microsoft|wsl' /proc/version; then
  echo "This is WSL, not a Linux VM. Stop." >&2; exit 1
fi
[ "$(uname -m)" = "x86_64" ] || { echo "Need x86_64 (.NET hard-codes SYS_futex=202)." >&2; exit 1; }

# --- Packages -------------------------------------------------------------
log "packages"
sudo apt-get update -y
ICU_PKG=""
for pkg in libicu74 libicu72 libicu70; do
  cand=$(apt-cache policy "$pkg" 2>/dev/null | awk '/Candidate:/ {print $2}')
  if [ -n "$cand" ] && [ "$cand" != "(none)" ]; then ICU_PKG="$pkg"; break; fi
done
sudo apt-get install -y git build-essential python3 ca-certificates \
  sysstat tmux jq curl $ICU_PKG

# --- Quiet the OS ---------------------------------------------------------
log "quiet background jobs"
for u in unattended-upgrades apt-daily.timer apt-daily-upgrade.timer \
         motd-news.timer man-db.timer fwupd-refresh.timer; do
  sudo systemctl disable --now "$u" 2>/dev/null || true
done
command -v snap >/dev/null && sudo snap refresh --hold 2>/dev/null || true
systemctl is-active --quiet systemd-oomd && sudo systemctl disable --now systemd-oomd || true
sudo swapoff -a
if [ -f /etc/waagent.conf ]; then
  sudo sed -i 's/^AutoUpdate.Enabled=.*/AutoUpdate.Enabled=n/' /etc/waagent.conf || true
fi

# --- Limits ---------------------------------------------------------------
# c1000 clients: ~6-7k threads per .NET process, several fds per connection per
# side, ~2.2 GiB of /dev/shm at peak.
log "limits"
sudo tee /etc/security/limits.d/90-g3.conf >/dev/null <<EOF
$USER soft nofile 1048576
$USER hard nofile 1048576
$USER soft nproc  unlimited
$USER hard nproc  unlimited
$USER soft core   0
EOF
sudo systemctl set-property "user-$(id -u).slice" TasksMax=infinity
sudo tee /etc/sysctl.d/90-g3.conf >/dev/null <<'EOF'
kernel.pid_max = 4194304
kernel.threads-max = 1000000
vm.max_map_count = 1048576
net.core.somaxconn = 4096
EOF
sudo sysctl --system >/dev/null

log "/dev/shm (need >= 16 GiB)"
cur_shm_gb=$(df --output=size -B1G /dev/shm | tail -1 | tr -d ' ')
if [ "${cur_shm_gb:-0}" -lt 16 ]; then
  sudo mount -o "remount,size=$SHM_SIZE" /dev/shm
  grep -q '^tmpfs /dev/shm' /etc/fstab || \
    echo "tmpfs /dev/shm tmpfs defaults,size=$SHM_SIZE 0 0" | sudo tee -a /etc/fstab >/dev/null
else
  echo "/dev/shm is already ${cur_shm_gb} GiB (>= 16 GiB); keeping existing size"
fi

sudo mkdir -p /srv/g3 && sudo chown "$USER" /srv/g3

# --- Toolchains (pinned, not from apt/snap) --------------------------------
log "Go $GO_VERSION"
curl -fsSL "https://go.dev/dl/go${GO_VERSION}.linux-amd64.tar.gz" -o /tmp/go.tgz
sudo rm -rf /usr/local/go && sudo tar -C /usr/local -xzf /tmp/go.tgz
rm -f /tmp/go.tgz

log ".NET SDK $DOTNET_SDK_VERSION -> $DOTNET_DIR (clean isolated install)"
curl -fsSL https://dot.net/v1/dotnet-install.sh -o /tmp/dotnet-install.sh
rm -rf "$DOTNET_DIR"
bash /tmp/dotnet-install.sh --version "$DOTNET_SDK_VERSION" --install-dir "$DOTNET_DIR"
rm -f /tmp/dotnet-install.sh

cat > "$HOME/g3-env.sh" <<EOF
export PATH=/usr/local/go/bin:$DOTNET_DIR:\$PATH
export GOTOOLCHAIN=go${GO_VERSION}
export DOTNET_ROOT=$DOTNET_DIR
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 MSBUILDDISABLENODEREUSE=1 UseSharedCompilation=false
export TZ=UTC
EOF
grep -q g3-env.sh "$HOME/.bashrc" || echo '. "$HOME/g3-env.sh"' >> "$HOME/.bashrc"

log "done. Log out and back in (limits and TasksMax), then run 02-preflight.sh"
