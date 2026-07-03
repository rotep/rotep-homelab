# 🏠 rotep-homelab

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Kubernetes](https://img.shields.io/badge/Kubernetes-v1.36-blue.svg)](https://kubernetes.io/)
[![GitOps](https://img.shields.io/badge/GitOps-ArgoCD-orange.svg)](https://argoproj.github.io/cd/)

2台の物理ノードによる **Proxmox VE クラスタ** と **k3s HA クラスタ** で構成された、高可用性（HA）ホームラボのインフラ定義リポジトリです。
本環境は、**GitOps（ArgoCD）による宣言的な構成管理** と、**Prometheus/Loki/Grafana を用いたフルスタックな自動監視体制** を実現しています。

さらに、インフラの自動構築および運用は、LXC コンテナ内の AI エージェント（Claude Code）とのペアプログラミングによって迅速に反復・構築されています。

---

## 🗺️ アーキテクチャ

### 1. 物理ネットワークトポロジー
ONU を起点に、ギガビット L2 マネージドスイッチおよび物理サーバー群を以下のように接続しています。

```mermaid
graph TD
    ONU[ONU] --> Router[Flint 2 ルーター<br>MAP-E / Tailscale SR]
    Router --> Switch[D-Link L2 スイッチ<br>DGS-1100-08PV2 / PoE]
    
    Switch --> PVE01[pve-01: Beelink N100<br>Mini PC / 16GB RAM]
    Switch --> PVE02[pve-02: HP EliteDesk 800 G8<br>Intel Core i7 / 64GB RAM]
    Switch --> PiKVM[PiKVM / PoE]
    Switch --> IoT_AP[MT3000 IoT AP / PoE]
```

### 2. 監視 & GitOps システム連携図
Git リポジトリへのプッシュを契機として ArgoCD がクラスタ状態を同期し、稼働した K8s リソースおよび物理ノードのログとメトリクスは自動的に `monitoring` LXC へ集約されます。

```mermaid
flowchart LR
    subgraph Git_GitHub [GitHub]
        Repo[rotep-homelab]
    end

    subgraph PVE_Cluster [Proxmox VE 仮想化基盤]
        subgraph VM_k3s [k3s HA クラスタ]
            ArgoCD[ArgoCD]
            Longhorn[Longhorn]
            ExporterK8s[Node Exporter<br>DaemonSet]
            PromtailK8s[Promtail<br>DaemonSet]
        end
        
        subgraph LXC_Monitoring [monitoring LXC]
            Prometheus[Prometheus]
            Loki[Loki]
            Grafana[Grafana]
        end
        
        PVE01_Host[pve-01 Node Exporter / Promtail]
        PVE02_Host[pve-02 Node Exporter / Promtail]
    end

    Repo -->|Webhook / Polling| ArgoCD
    ArgoCD -->|GitOps デプロイ| ExporterK8s & PromtailK8s
    
    %% メトリクス収集の流れ
    PVE01_Host -->|Metrics / 9100| Prometheus
    PVE02_Host -->|Metrics / 9100| Prometheus
    ExporterK8s -->|Metrics / 9100| Prometheus
    
    %% ログ収集の流れ
    PVE01_Host -->|Logs / 3100| Loki
    PVE02_Host -->|Logs / 3100| Loki
    PromtailK8s -->|Logs / 3100| Loki
    
    %% 可視化の流れ
    Prometheus --> Grafana
    Loki --> Grafana
```

---

## 🛠️ 技術スタック

### 1. ハードウェア
* **pve-01**: Beelink N100 Mini PC (Intel N100 4C/4T, 16GB DDR5, 512GB SSD)
* **pve-02**: HP EliteDesk 800 G8 (Intel Core i7 8C/16T, 64GB DDR4, 1TB ZFS)
* **スイッチ**: D-Link DGS-1100-08PV2 (8ポート L2 マネージドスイッチ, PoE+ 64W)
* **ルーター**: Flint 2 (GL-MT6000, Tailscale サブネットルーター兼用)
* **アウトオブバンド管理**: PiKVM (PoE 給電)

### 2. ソフトウェア & インフラ
* **仮想化プラットフォーム**: Proxmox VE (PVE 7.x/8.x) クラスタ構成
* **クォーラム管理**: Corosync QDevice (VMID 200) による少数ノードのHA定足数補完
* **ネットワーク管理**: Tailscale による安全なメッシュVPN接続
* **Kubernetes クラスタ**: k3s HA構成 (etcd内蔵 CP VM 3台, VIP: `192.168.8.80`)
* **ロードバランサー**: kube-vip (HA VIP), MetalLB (L2 LoadBalancer)
* **永続ストレージ**: Longhorn (高可用性ブロックストレージレプリケーション)
* **シークレット管理**: Sealed Secrets (暗号化したシークレットの Git 管理)
* **GitOps 継続的デリバリー**: ArgoCD (App-of-Apps によるインフラ統合同期)
* **自動監視スタック**: Prometheus (メトリクス), Loki (ログ), Promtail (ログ収集), Grafana (可視化ダッシュボード)

---

## 📂 リポジトリ構成

```text
rotep-homelab/
├── argocd/
│   ├── root-application.yaml   # 全アプリを統括する App-of-Apps マニフェスト
│   └── apps/                   # 各コンポーネント定義 (Longhorn, Monitoring, Sealed Secrets)
├── k3s/
│   ├── system/                 # k3s 基盤設定 (Namespace, MetalLB)
│   └── monitoring/             # K8s クラスタ内監視エージェント (Node Exporter, Promtail)
├── scripts/
│   ├── setup-monitoring-lxc.sh # 監視用LXCの作成およびGrafana/Loki/Prometheusの構築・起動
│   ├── setup-node-agents.sh    # PVE物理ホストへの Node Exporter/Promtail 自動導入スクリプト
│   └── provision-dashboard.sh  # Grafana ダッシュボードテンプレートの自動ダウンロード・適用
├── docs/
│   ├── infrastructure-design.md # 詳細なインフラ物理・論理設計書
│   └── secret-management.md    # Sealed Secrets によるシークレット暗号化ガイド
└── README.md
```

---

## 🚀 特徴的な自動化スクリプトの紹介

### 1. 監視スタックのワンショット構築 ([setup-monitoring-lxc.sh](file:///G:/My%20Drive/dev/enviroment2026/enviroment20260701/rotep-homelab/scripts/setup-monitoring-lxc.sh))
Proxmox ホスト上で実行することで、監視コンテナ (VMID: 106) の作成、最新の Loki/Grafana/Prometheus の自動導入、systemd サービスへの登録、および Prometheus 宛先ターゲットの設定までを一貫して自動化します。
Loki v3.7+ の仕様変更に対応した、最新スキーマ `v13` と制限設定の自動構成が含まれています。

### 2. エージェント自動配布 ([setup-node-agents.sh](file:///G:/My%20Drive/dev/enviroment2026/enviroment20260701/rotep-homelab/scripts/setup-node-agents.sh))
監視対象の各物理ホストに配布して実行します。Proxmox 無償版環境で発生しがちな `apt-get update` の有償ライセンス認証エラーを自動でバイパスし、安定して Node Exporter と Promtail をパッケージ導入する機構を備えています。

### 3. ダッシュボードのプロビジョニング自動化 ([provision-dashboard.sh](file:///G:/My%20Drive/dev/enviroment2026/enviroment20260701/rotep-homelab/scripts/provision-dashboard.sh))
Grafana を起動した際、初期状態では空のダッシュボードリストに、インターネット経由で最新の **Node Exporter Full** (ID: `1860`) および **Loki Logs App** (ID: `13639`) テンプレートをダウンロード・置換し、データソースを紐づけて即座に適用します。

---

## 🔒 セキュリティとシークレットの管理
本リポジトリでは機密情報（パスワードやAPIキー、プライベート認証情報）を平文でコミットしないよう徹底されています。
* K8s リソースでシークレットが必要な場合、`kubeseal` バイナリを使用してあらかじめクラスタ公開鍵で暗号化した `SealedSecret` のみを追加します。
* リポジトリ接続用の Secret 設定例は [homelab-repo-secret.example.yaml](file:///G:/My%20Drive/dev/enviroment2026/enviroment20260701/rotep-homelab/k3s/system/homelab-repo-secret.example.yaml) を参照して独自に作成・適用してください。

---

## 📄 ライセンス
このプロジェクトは **MIT ライセンス** の下で公開されています。詳細については `LICENSE` ファイルを参照してください。
