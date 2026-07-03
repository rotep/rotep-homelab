# 失敗点と改善方法の記録

ホームラボの構築・運用中に遭遇した問題と解決策の記録。  
次回同様の問題に当たった時、または AI エージェントが参照する際の資料として活用する。

---

## ネットワーク系

### D-Link スイッチのデフォルトIP

- **DGS-1100-08PV2のデフォルト管理IP**: `10.90.90.90`（サブネット `255.0.0.0`）
- `192.168.0.1` や `192.168.1.1` ではない
- アクセス前にPC側を `10.x.x.x` に合わせること

### D-Link ウェブUIがログイン後すぐリダイレクトされる

- **原因**: `Host` ヘッダーが管理IPと異なるとセッションが即切断される
- **解決策**: リバースプロキシで `proxy_set_header Host 10.90.90.90;` を明示

### OpenWrt UCIコマンドエラー

- 匿名セクション（named sectionなし）は `@device[0]` 形式になるがインデックスが変わる
- **安全な方法**: SSH経由でファイルを直接読み込み・文字列置換・書き戻し
- SFTPは Dropbear に sftp-server パッケージがないと使えない → `cat > /path/to/file` で代替

### Hyper-V NIC の MACアドレス混乱

- ExternalSwitch が物理NICを占有し、MACアドレスが `+1` の仮想NICとして現れる
- DHCPリクエストは仮想NICのMACで送られる

---

## Proxmox 系

### LXC 作成時のストレージ名誤り

- pve-02 に `local-lvm` は **存在しない** → `local-zfs` を使う
- 事前に `pvesm status` でストレージ名を確認する

### DNS 未設定の LXC

- 新規 LXC は `/etc/resolv.conf` が空の場合がある
- `apt-get update` が失敗したら `echo "nameserver 8.8.8.8" >> /etc/resolv.conf`

### qdevice の自動起動不良

- `pve-02` 再起動後、qdevice LXC が自動起動しないことがある
- 復旧: `pct start 200` → 各PVEで `systemctl restart corosync-qdevice`

### Proxmox apt update 失敗

- Subscription リポジトリが有効だと 402 エラーが出る
- `/etc/apt/sources.list.d/pve-enterprise.list` をコメントアウト
- `/etc/apt/sources.list.d/pve-no-subscription.list` に切り替え

---

## k3s / Kubernetes 系

### kubelet がスワップ有効だと起動拒否

- 全 k3s ノードで必須: `swapoff -a && sed -i '/ swap / s/^/#/' /etc/fstab`

### kube-vip は k3s 起動前に配置する

- `/var/lib/rancher/k3s/server/manifests/kube-vip.yaml` はk3s起動前に配置
- 後から追加しても場合によって認識されない

### etcd クォーラム喪失と回復

- 3ノード中2ノードが停止するとetcdがリードオンリーになりAPIサーバーがタイムアウト
- 停止しているノードを起動するだけで自動回復する（手動介入不要）
- `kubectl` が応答しない場合は `sudo journalctl -u k3s -n 50` でetcdログを確認

---

## Windows / WSL 系

### 非管理者シェルからのネットワーク設定変更不可

- `netsh` や `New-NetIPAddress` は管理者権限が必要
- UAC昇格 (`Start-Process powershell -Verb RunAs`) は非対話型環境（Session 0）では機能しない
- **回避策**: ルーターやPVEノードを中継点にする

### SFTP サブシステム非互換

- OpenWrt / Dropbear には sftp-server がデフォルトでインストールされていない
- `paramiko` の `ssh.open_sftp()` は EOF エラーで失敗する
- **回避策**: `cat > /path/to/file` へ stdin 経由でデータを流す

---

## エージェント運用系

### Python paramiko の文字コードエラー

- 日本語を含む出力を `cp932` でデコードしようとすると失敗
- 常に `decode('utf-8', errors='ignore')` または `errors='replace'` を指定する

### SSH タイムアウト

- ネットワーク障害や VM 停止中にSSH接続すると timeout する
- `timeout=5` で接続タイムアウトを設定し、try-except で安全に処理する

---

## LXC 関連

### unprivileged LXC での TUN デバイス使用不可 (Tailscale 起動不可)

- **原因**: unprivileged LXC ではデフォルトで TUN デバイス (`/dev/net/tun`) にアクセスできないため、`tailscaled` 等のネットワーク接続デーモンが起動に失敗する。
- **解決策**:
  1. Proxmox ホスト側で対象コンテナの設定ファイル（`/etc/pve/lxc/<VMID>.conf`）に以下を追記する。
     ```ini
     lxc.cgroup2.devices.allow: c 10:200 rwm
     lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file
     ```
  2. コンテナを `pct stop <VMID>` ＆ `pct start <VMID>` で再起動する。（`pct restart` や `pct set --features tun=1` は Proxmox のバージョンやスキーマによってはエラーになるため、上記構成ファイルを直接編集する方法が最も安全かつ確実）

---

## GitOps / ArgoCD / シークレット管理系

### ArgoCD + Helm フック (PreSync) の権限不足によるデプロイブロック（Longhorn）

- **原因**: クリーンインストール時であっても Helm chart の仕様により `pre-upgrade` フック（Job）が `PreSync` フェーズで実行される場合がある。この時、Job が必要とする `ServiceAccount` や `ClusterRole` 等の RBAC がまだクラスタ内に同期されていないため、Job Pod の作成自体が権限不足（Forbidden）で拒否され、ArgoCD の同期処理全体がスタックする。
- **解決策**:
  1. 対象の namespace に、該当する `ServiceAccount` を手動で事前作成する。
  2. 一時的に `cluster-admin` 権限をバインドしたダミーの ClusterRoleBinding を作成して Job Pod の実行（名前解決や API アクセス）を成功（Succeeded）させる。
  3. Job が正常に完了すると ArgoCD の同期が進み、正規の RBAC が適用される。適用完了後に一時的な Binding は削除する。

### ArgoCD 認証用 Secret の SealedSecret 移行に伴うデッドロック（鶏と卵）

- **原因**: ArgoCD 自身が GitHub プライベートリポジトリをクローンするために使う認証トークン（`homelab-repo-secret`）を `SealedSecret` に移行する際、既存の平文 Secret を先に削除し、かつ `SealedSecret` マニフェストを Git リポジトリ内にのみ配置すると、ArgoCD は「リポジトリをクローンするために Secret が必要」だが「Secret を復元するためにリポジトリ内の SealedSecret が必要」というデッドロック状態（`authentication required: Repository not found`）に陥る。
- **解決策**:
  - トークンを暗号化した `SealedSecret` マニフェストをリポジトリへ Push した後、**初回適用（または更新時）のみ、ローカルから手動で `kubectl apply` してクラスタ側でブートストラップ（即時復号）を実行する**。
  - 平文の Secret が復元されたことを確認後、ArgoCD のリフレッシュを実行すればデッドロックが解消され、GitOps 同期が正常に戻る。

---

## AI エージェント運用・パフォーマンス系

### AI エージェント（Claude Code）でのトークン消費爆発とコマンド出力長

- **原因**: k3s 稼働中に `kubectl get pods -A` や `pvecm status` などの情報量が多いコマンドを実行すると、数千トークン規模の冗長な出力がプロンプト履歴に蓄積され、APIコストの高騰やコンテキスト窓の圧迫を招く。
- **解決策**:
  1. CLI 出力圧縮ツール **RTK (Rust Token Killer)** をエージェント環境に導入する。
  2. `rtk init -g --auto-patch` を実行して、自動コマンドフックをグローバル登録する。
  3. コマンド実行時に出力を自動的に切り詰め・圧縮（主要部のみ抽出）してエージェントに渡すことで、トークン消費量を 60〜90% 削減できる。
  4. RTK の書き込み先である `~/.claude/` などのディレクトリが未作成の場合、初期化エラー（`No such file or directory`）になるため、事前に `/home/agent/.claude` および `/home/agent/.config` ディレクトリを作成し所有権を付与しておくこと。



