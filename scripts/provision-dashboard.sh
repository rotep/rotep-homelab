#!/bin/bash
# provision-dashboard.sh
# monitoring LXC 内に Node Exporter Full ダッシュボードを自動プロビジョニングするスクリプト
# pve-01 上で root として実行する
#

set -euo pipefail

echo "=== Node Exporter Full ダッシュボードのプロビジョニング ==="

# ディレクトリ作成
pct exec 106 -- mkdir -p /var/lib/grafana/dashboards

# JSONダウンロード
echo "ダッシュボードテンプレート (ID: 1860, Node Exporter) をダウンロード中..."
pct exec 106 -- curl -fsSL -o /var/lib/grafana/dashboards/node-exporter.json https://grafana.com/api/dashboards/1860/revisions/37/download

echo "ダッシュボードテンプレート (ID: 13639, Loki Logs) をダウンロード中..."
pct exec 106 -- curl -fsSL -o /var/lib/grafana/dashboards/loki-logs.json https://grafana.com/api/dashboards/13639/revisions/2/download

# データソースのプレースホルダー置換
echo "データソースの紐付けを調整中..."
pct exec 106 -- sed -i 's/\${DS_PROMETHEUS}/Prometheus/g' /var/lib/grafana/dashboards/node-exporter.json
pct exec 106 -- sed -i 's/\${DS_LOKI}/Loki/g' /var/lib/grafana/dashboards/loki-logs.json

# プロビジョニング設定ファイルの作成
DASHBOARD_PROV=$(cat << 'EOF'
apiVersion: 1
providers:
  - name: 'dashboards'
    orgId: 1
    folder: ''
    type: file
    disableDeletion: false
    editable: true
    options:
      path: /var/lib/grafana/dashboards
EOF
)

pct exec 106 -- bash -c "echo '$DASHBOARD_PROV' > /etc/grafana/provisioning/dashboards/default.yaml"

# Grafana サービスをリスタート
echo "Grafana を再起動して変更を適用中..."
pct exec 106 -- systemctl restart grafana-server

echo "=== プロビジョニング完了 ==="
