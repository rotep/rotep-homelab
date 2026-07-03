#!/bin/bash
# setup-claude-agent-lxc.sh
# claude-agent LXC (VMID 121) の完全セットアップスクリプト
# pve-01 上で root として実行する
#
# 使用例:
#   LXC作成後: bash setup-claude-agent-lxc.sh
#   または: VMID=121 AGENT_IP=192.168.8.91 bash setup-claude-agent-lxc.sh

set -euo pipefail

VMID="${VMID:-121}"
LXC_TEMPLATE="local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst"
AGENT_IP="${AGENT_IP:-192.168.8.91}"
GATEWAY="${GATEWAY:-192.168.8.1}"
STORAGE="${STORAGE:-local-zfs}"

echo "=== claude-agent LXC セットアップ ==="
echo "VMID: $VMID, IP: $AGENT_IP"

# --- STEP 1: LXC 作成 ---
echo "[1/6] LXC 作成..."
pct create "$VMID" "$LXC_TEMPLATE" \
  --hostname claude-agent \
  --memory 2048 \
  --cores 2 \
  --net0 "name=eth0,bridge=vmbr0,ip=${AGENT_IP}/24,gw=${GATEWAY}" \
  --nameserver "$GATEWAY" \
  --storage "$STORAGE" \
  --rootfs "${STORAGE}:16" \
  --features nesting=1 \
  --unprivileged 1

pct start "$VMID"
echo "LXC $VMID 起動中... 10秒待機"
sleep 10

# --- STEP 2: 基本パッケージ ---
echo "[2/6] 基本パッケージインストール..."
pct exec "$VMID" -- bash -c "
  apt-get update -qq &&
  apt-get install -y curl git tmux mosh python3 python3-pip sudo openssh-server 2>&1 | tail -5
"

# --- STEP 3: Node.js 22 インストール ---
echo "[3/6] Node.js 22 インストール..."
pct exec "$VMID" -- bash -c "
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash - &&
  apt-get install -y nodejs 2>&1 | tail -3
"

# --- STEP 4: agent ユーザー作成 ---
echo "[4/6] agent ユーザー作成..."
pct exec "$VMID" -- bash -c "
  id agent 2>/dev/null || useradd -m -s /bin/bash agent
  echo 'agent ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/agent
  chmod 440 /etc/sudoers.d/agent
  mkdir -p /home/agent/.ssh /home/agent/workspace /home/agent/.kube
  chown -R agent:agent /home/agent
"

# --- STEP 5: kubectl インストール ---
echo "[5/6] kubectl インストール..."
pct exec "$VMID" -- bash -c "
  KUBECTL_VER=\$(curl -Ls https://dl.k8s.io/release/stable.txt) &&
  curl -LO \"https://dl.k8s.io/release/\${KUBECTL_VER}/bin/linux/amd64/kubectl\" &&
  install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl &&
  rm kubectl &&
  kubectl version --client
"

# --- STEP 6: Claude Code インストール ---
echo "[6/6] Claude Code インストール..."
pct exec "$VMID" -- bash -c "
  npm install -g @anthropic-ai/claude-code &&
  claude --version
"

echo ""
echo "=== セットアップ完了 ==="
echo "次のステップ:"
echo "  1. Tailscale: ./add-tailscale-lxc.sh $VMID \$TS_AUTHKEY"
echo "  2. kubeconfig: pct exec $VMID -- bash -c 'cat > /home/agent/.kube/config' < homelab.yaml"
echo "  3. SSH鍵生成: pct exec $VMID -- sudo -u agent ssh-keygen -t ed25519 -f /home/agent/.ssh/id_ed25519 -N ''"
echo "  4. systemd: pve-01 上で claude-agent.service を設定"
