#!/bin/bash
# setup-monitoring-lxc.sh
# monitoring LXC (VMID 106) の作成と Grafana/Loki/Prometheus の自動セットアップスクリプト
# pve-01 上で root として実行する
#

set -euo pipefail

VMID="106"
LXC_TEMPLATE="local:vztmpl/debian-13-standard_13.1-2_amd64.tar.zst"
MONITORING_IP="192.168.8.6"
GATEWAY="192.168.8.1"
STORAGE="local-zfs"

echo "=== monitoring LXC 作成 & セットアップ ==="
echo "VMID: $VMID, IP: $MONITORING_IP"

# 既存のコンテナ確認
if pct status "$VMID" >/dev/null 2>&1; then
  echo "警告: VMID $VMID は既に存在します。再作成のため削除します..."
  pct stop "$VMID" >/dev/null 2>&1 || true
  pct destroy "$VMID"
fi

# --- STEP 1: LXC 作成 ---
echo "[1/4] LXC 作成..."
pct create "$VMID" "$LXC_TEMPLATE" \
  --hostname monitoring \
  --memory 2048 \
  --cores 2 \
  --net0 "name=eth0,bridge=vmbr0,ip=${MONITORING_IP}/24,gw=${GATEWAY}" \
  --nameserver "$GATEWAY" \
  --storage "$STORAGE" \
  --rootfs "${STORAGE}:16" \
  --features nesting=1 \
  --unprivileged 1 \
  --onboot 1

pct start "$VMID"
echo "LXC $VMID 起動中... 10秒待機"
sleep 10

# --- STEP 2: 基本パッケージ & Prometheus インストール ---
echo "[2/4] パッケージと Prometheus のインストール..."
pct exec "$VMID" -- bash -c "
  apt-get update -qq &&
  apt-get install -y curl gpg apt-transport-https ca-certificates prometheus unzip 2>&1 | tail -5
"

# Prometheus の設定ファイルを更新
echo "[2.1/4] Prometheus 設定ファイル更新..."
PROMETHEUS_CONFIG=$(cat << 'EOF'
global:
  scrape_interval: 15s

scrape_configs:
  - job_name: 'prometheus'
    static_configs:
      - targets: ['localhost:9090']
  - job_name: 'node-exporter'
    static_configs:
      - targets:
          - '192.168.8.11:9100'  # pve-01
          - '192.168.8.12:9100'  # pve-02
          - '192.168.8.71:9100'  # k3s-cp1
          - '192.168.8.72:9100'  # k3s-cp2
          - '192.168.8.73:9100'  # k3s-cp3
EOF
)

pct exec "$VMID" -- bash -c "echo '$PROMETHEUS_CONFIG' > /etc/prometheus/prometheus.yml"
pct exec "$VMID" -- systemctl restart prometheus

# --- STEP 3: Loki インストール ---
echo "[3/4] Loki のインストール..."
pct exec "$VMID" -- bash -c "
  LOKI_VER=\$(curl -s https://api.github.com/repos/grafana/loki/releases/latest | grep tag_name | cut -d '\"' -f 4) &&
  echo \"Loki 最新バージョン: \$LOKI_VER\" &&
  curl -fsSL -O \"https://github.com/grafana/loki/releases/download/\${LOKI_VER}/loki-linux-amd64.zip\" &&
  unzip -q loki-linux-amd64.zip &&
  mv loki-linux-amd64 /usr/local/bin/loki &&
  chmod +x /usr/local/bin/loki &&
  rm -f loki-linux-amd64.zip
"

# Loki 設定ファイル作成
LOKI_CONFIG=$(cat << 'EOF'
auth_enabled: false
server:
  http_listen_port: 3100
common:
  path_prefix: /tmp/loki
  storage:
    filesystem:
      chunks_directory: /tmp/loki/chunks
      rules_directory: /tmp/loki/rules
  replication_factor: 1
  ring:
    kvstore:
      store: inmemory
schema_config:
  configs:
    - from: 2020-10-24
      store: tsdb
      object_store: filesystem
      schema: v13
      index:
        prefix: index_
        period: 24h
limits_config:
  allow_structured_metadata: false
EOF
)

pct exec "$VMID" -- mkdir -p /etc/loki
pct exec "$VMID" -- bash -c "echo '$LOKI_CONFIG' > /etc/loki/local-config.yaml"

# Loki systemd サービス作成
LOKI_SERVICE=$(cat << 'EOF'
[Unit]
Description=Loki service
After=network.target

[Service]
Type=simple
User=root
ExecStart=/usr/local/bin/loki -config.file=/etc/loki/local-config.yaml
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
)

pct exec "$VMID" -- bash -c "echo '$LOKI_SERVICE' > /etc/systemd/system/loki.service"
pct exec "$VMID" -- bash -c "systemctl daemon-reload && systemctl enable --now loki"

# --- STEP 4: Grafana インストール & プロビジョニング ---
echo "[4/4] Grafana のインストール..."
pct exec "$VMID" -- bash -c "
  mkdir -p /etc/apt/keyrings/ &&
  curl -fsSL https://apt.grafana.com/gpg.key | gpg --dearmor | tee /etc/apt/keyrings/grafana.gpg > /dev/null &&
  echo 'deb [signed-by=/etc/apt/keyrings/grafana.gpg] https://apt.grafana.com stable main' | tee /etc/apt/sources.list.d/grafana.list &&
  apt-get update -qq &&
  apt-get install -y grafana 2>&1 | tail -5
"

# データソースプロビジョニング設定
GRAFANA_DATASOURCES=$(cat << 'EOF'
apiVersion: 1
datasources:
  - name: Prometheus
    type: prometheus
    access: proxy
    url: http://localhost:9090
    isDefault: true
  - name: Loki
    type: loki
    access: proxy
    url: http://localhost:3100
EOF
)

pct exec "$VMID" -- mkdir -p /etc/grafana/provisioning/datasources
pct exec "$VMID" -- bash -c "echo '$GRAFANA_DATASOURCES' > /etc/grafana/provisioning/datasources/default.yaml"
pct exec "$VMID" -- systemctl enable --now grafana-server

echo ""
echo "=== monitoring LXC 構築完了 ==="
echo "Grafana WebUI: http://${MONITORING_IP}:3000"
echo "Prometheus API: http://${MONITORING_IP}:9090"
echo "Loki API: http://${MONITORING_IP}:3100"
