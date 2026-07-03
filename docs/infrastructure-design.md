# ホームラボ インフラ構築設計書

**最終更新:** 2026-07-02  
**ステータス:** 稼働中

---

## 1. 設計思想

### 基本方針
- **HA（高可用性）優先**: 単一障害点を排除
- **シンプルさ**: 管理コストを最小化
- **Git管理**: 全設定をコードとして管理

### 前バージョンからの変更

| 項目 | 旧構成 | 新構成 |
|---|---|---|
| QDevice | Windows Hyper-V VM | Proxmox LXC |
| PBS | Windows Hyper-V VM | Proxmox VM |
| Hyper-V | 稼働中 | **廃止** |
| k3s | なし | **3CP HA構成** |
| エージェント | なし | **claude-agent LXC** |

---

## 2. 物理トポロジー

```
ONU
 └─ Flint 2 GL-MT6000（WAN: MAP-E / LAN / Tailscale SR / Wi-Fi 6）
      └─ D-Link DGS-1100-08PV2（管理 / PoE 64W）
           ├─ Port 1: Flint 2 LAN（アップリンク）
           ├─ Port 2: pve-01（Beelink N100）
           ├─ Port 3: pve-02（HP EliteDesk 800 G8）
           ├─ Port 4: ramalong（メインPC / Core Ultra 9 285K）
           ├─ Port 5: PiKVM（PoE給電）
           ├─ Port 6: MT3000 IoT AP（PoE給電）
           ├─ Port 7: 予備PoE
           └─ Port 8: 空き
```

---

## 3. IPアドレス設計

### 静的割り当て（.1〜.99 / DHCP範囲外）

| IP後半 | ホスト名 | 役割 | 物理機 |
|---|---|---|---|
| .1 | flint2 | ルーター / Tailscale SR | GL-MT6000 |
| .4 | pikvm | PiKVM | Raspberry Pi |
| .5 | unbound | DNS LXC | pve-01 |
| .6 | monitoring | Grafana/Loki/Prometheus LXC | pve-01 |
| .10 | ramalong | メインPC | Intel Core Ultra 9 |
| .11 | pve-01 | Proxmox VE | Beelink N100 |
| .12 | pve-02 | Proxmox VE | HP EliteDesk 800 G8 |
| .15 | mt3000 | IoT AP | GL.iNet MT3000 |
| .20 | qdevice | QDevice LXC | pve-02 |
| .30 | pbs | PBS VM | pve-01 |
| .50 | webserver | Webserver VM | pve-02 |
| .61 | dlink | D-Link スイッチ管理 | DGS-1100-08PV2 |
| .71 | k3s-cp1 | k3s CP VM | pve-02 |
| .72 | k3s-cp2 | k3s CP VM | pve-01 |
| .73 | k3s-cp3 | k3s CP VM | pve-02 |
| .80 | k3s-vip | kube-vip VIP | — |
| .90 | homelable | ネットワーク可視化 LXC | pve-01 |
| .91 | claude-agent | AIエージェント LXC | pve-01 |

### DHCP 範囲: `.100〜.199`

### MetalLB プール: `.210〜.230`

---

## 4. VM/LXC 一覧

| ホスト | VMID | 名前 | 種別 | 状態 |
|---|---|---|---|---|
| pve-01 | 101 | homelable | LXC | running |
| pve-01 | 106 | monitoring | LXC | running |
| pve-01 | 104 | k3s-cp2 | VM | running |
| pve-01 | 121 | claude-agent | LXC | running |
| pve-01 | 300 | pbs | VM | running |
| pve-01 | 9001 | ubuntu-2404-template | VM template | stopped |
| pve-02 | 100 | webserver | VM | running |
| pve-02 | 102 | k3s-cp1 | VM | running |
| pve-02 | 103 | k3s-cp3 | VM | running |
| pve-02 | 200 | qdevice | LXC | running |
| pve-02 | 9000 | ubuntu-2404-template | VM template | stopped |

---

## 5. k3s HAクラスタ

### ノード構成

| ノード | 物理機 | 役割 | IP |
|---|---|---|---|
| k3s-cp1 | pve-02 VM | CP + worker | .71 |
| k3s-cp2 | pve-01 VM | CP専用 | .72 |
| k3s-cp3 | pve-02 VM | CP + worker | .73 |
| ram | T490s ベアメタル | worker | Tailscale |

### インストール済みコンポーネント

| コンポーネント | 役割 |
|---|---|
| k3s v1.36.2 | Kubernetes（etcd内蔵） |
| kube-vip | HA VIP（.80） |
| MetalLB | LoadBalancer IP払い出し |
| coredns | クラスタ内DNS |
|metrics-server | リソースメトリクス |
| local-path-provisioner | デフォルトStorageClass |
| ArgoCD v2.11.x | GitOps継続的デリバリー (App-of-Apps構成) |
| Longhorn v1.8.0 | 高可用性ブロック永続ストレージ (/mnt/longhorn) |
| Sealed Secrets v2.16.x | GitOps向けシークレット暗号化管理 (kubeseal) |

---

## 6. Agentic エージェント構成

```
[ramalong / スマートフォン]
  │ Tailscale SSH / mosh
  ▼
[claude-agent LXC (.91)]
  ├── Claude Code（systemd常駐）
  ├── tmux（セッション永続化）
  ├── kubectl（k3s VIP参照）
  └── SSH → pve-01/pve-02
```

---

## 7. 落とし穴チェックリスト

| 項目 | 対処 |
|---|---|
| pve-02 ストレージ | `local-zfs`（`local-lvm`は存在しない） |
| k3s VM SSH | `ubuntu` ユーザー必須（root不可） |
| D-Link デフォルトIP | `10.90.90.90`（`192.168.0.1`ではない） |
| D-Link ログイン | Hostヘッダーが異なると即セッション切断 |
| qdevice 自動起動 | pve-02再起動後は手動で `pct start 200` |
| MetalLBとDHCP重複 | `.210〜.230` はDHCP範囲外 |
| スワップ有効でkubelet | 全VMで `swapoff -a`、fstab修正必須 |

---

## 8. 将来の拡張計画

| 項目 | 優先度 |
|---|---|
| VLAN分離（10/20/30） | D-Link設定完了後 |
| T490s worker 正式参加 | Tailscale経由でagent参加 |
| cert-manager | TLS自動化 |
| nginx Ingress | HTTPルーティング |
| Grafana/Loki/Prometheus on k3s | 監視スタック |
