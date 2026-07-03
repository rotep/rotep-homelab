#!/bin/bash
# setup-node-agents.sh
# 各監視対象ノード（PVEホスト / k3sノード）に Node Exporter と Promtail をセットアップするスクリプト
# 各ノード上で root として実行する
#

set -euo pipefail

MONITORING_IP="192.168.8.6"
HOSTNAME=$(hostname)

echo "=== 監視エージェント（Node Exporter / Promtail）のセットアップ ==="
echo "ホスト名: $HOSTNAME"

# --- STEP 0: PVE サブスクリプションリポジトリの無効化（エラー回避） ---
if [ -f /etc/apt/sources.list.d/pve-enterprise.list ]; then
  echo "PVE Enterprise リポジトリを無効化します..."
  mv /etc/apt/sources.list.d/pve-enterprise.list /etc/apt/sources.list.d/pve-enterprise.list.bak
fi
if [ -f /etc/apt/sources.list.d/pve-enterprise.sources ]; then
  echo "PVE Enterprise (sources) を無効化します..."
  mv /etc/apt/sources.list.d/pve-enterprise.sources /etc/apt/sources.list.d/pve-enterprise.sources.bak
fi
if [ -f /etc/apt/sources.list.d/ceph.list ]; then
  echo "Ceph Enterprise リポジトリを無効化します..."
  mv /etc/apt/sources.list.d/ceph.list /etc/apt/sources.list.d/ceph.list.bak
fi
if [ -f /etc/apt/sources.list.d/ceph.sources ]; then
  echo "Ceph Enterprise (sources) を無効化します..."
  mv /etc/apt/sources.list.d/ceph.sources /etc/apt/sources.list.d/ceph.sources.bak
fi

# --- STEP 1: Prometheus Node Exporter インストール ---
echo "[1/2] Node Exporter インストール..."
if apt-get update -qq && apt-get install -y prometheus-node-exporter 2>&1 | tail -5; then
  systemctl enable --now prometheus-node-exporter
  echo "Node Exporter 起動完了 (Port: 9100)"
else
  echo "警告: パッケージからのインストールに失敗しました。手動でバイナリから導入するか、または既存のインストールを確認してください。"
fi

# --- STEP 2: Promtail インストール ---
echo "[2/2] Promtail インストール..."
if [ ! -f /usr/local/bin/promtail ]; then
  apt-get install -y unzip -qq
  PROMTAIL_VER="v3.0.0"
  echo "Promtail バージョン: $PROMTAIL_VER"
  curl -fsSL -O "https://github.com/grafana/loki/releases/download/${PROMTAIL_VER}/promtail-linux-amd64.zip"
  unzip -q promtail-linux-amd64.zip
  mv promtail-linux-amd64 /usr/local/bin/promtail
  chmod +x /usr/local/bin/promtail
  rm -f promtail-linux-amd64.zip
else
  echo "Promtail は既にインストールされています。"
fi

# Promtail 設定ファイル作成
mkdir -p /etc/promtail

PROMTAIL_CONFIG=$(cat << EOF
server:
  http_listen_port: 9080
  grpc_listen_port: 0

positions:
  filename: /tmp/positions.yaml

clients:
  - url: http://${MONITORING_IP}:3100/loki/api/v1/push

scrape_configs:
  - job_name: system
    static_configs:
      - targets:
          - localhost
        labels:
          job: varlogs
          host: ${HOSTNAME}
          __path__: /var/log/*.log
EOF
)

echo "$PROMTAIL_CONFIG" > /etc/promtail/config.yaml

# Promtail systemd ユニット作成
PROMTAIL_SERVICE=$(cat << 'EOF'
[Unit]
Description=Promtail service
After=network.target

[Service]
Type=simple
User=root
ExecStart=/usr/local/bin/promtail -config.file=/etc/promtail/config.yaml
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
)

echo "$PROMTAIL_SERVICE" > /etc/systemd/system/promtail.service
systemctl daemon-reload
systemctl enable --now promtail

echo "=== $HOSTNAME 上のエージェントセットアップ完了 ==="
