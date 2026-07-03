#!/bin/bash
# add-tailscale-lxc.sh
# 指定した Proxmox LXC コンテナに Tailscale を導入する標準スクリプト
#
# 使用例:
#   ./scripts/add-tailscale-lxc.sh 121 tskey-auth-xxxx
#   VMID=121 TS_AUTHKEY=tskey-auth-xxxx ./scripts/add-tailscale-lxc.sh

set -euo pipefail

VMID="${1:-${VMID:?'VMID required as first argument or VMID env var'}}"
AUTHKEY="${2:-${TS_AUTHKEY:?'Auth key required as second argument or TS_AUTHKEY env var'}}"
HOSTNAME="${3:-}"  # オプション: Tailscaleでのホスト名（省略時はLXCのhostnameを使用）

echo "=== Tailscale LXC Setup ==="
echo "VMID: $VMID"
echo "Hostname override: ${HOSTNAME:-'(use LXC hostname)'}"

# LXC が running かチェック
STATUS=$(pct status "$VMID" | awk '{print $2}')
if [[ "$STATUS" != "running" ]]; then
    echo "Starting LXC $VMID..."
    pct start "$VMID"
    sleep 5
fi

# Tailscale インストール
echo "Installing Tailscale in LXC $VMID..."
pct exec "$VMID" -- bash -c "
    apt-get update -qq 2>&1 | tail -1 &&
    apt-get install -y curl 2>&1 | tail -1 &&
    curl -fsSL https://tailscale.com/install.sh | sh
"

# Tailscale 起動
TS_UP_CMD="tailscale up --authkey='$AUTHKEY' --ssh --accept-routes"
if [[ -n "$HOSTNAME" ]]; then
    TS_UP_CMD="$TS_UP_CMD --hostname='$HOSTNAME'"
fi

echo "Starting Tailscale..."
pct exec "$VMID" -- bash -c "$TS_UP_CMD"

# ステータス確認
echo "=== Tailscale Status ==="
pct exec "$VMID" -- tailscale status

echo "=== Done: Tailscale setup complete for LXC $VMID ==="
