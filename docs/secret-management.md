# シークレット管理設計・運用手順 (secret-management.md)

本ホームラボ環境における Kubernetes 上の機密情報（Secret）の管理設計、選定理由、および具体的な運用手順について記載します。

---

## 1. シークレット管理ツールの選定

### 採用ツール
* **Sealed Secrets (Bitnami)**

### 選定理由
1. **GitOps（Git内完結）との親和性**
   * 暗号化されたシークレット（`SealedSecret`）は誰でも復号できない公開鍵暗号化データであるため、Git のパブリックまたはプライベートリポジトリに安全にコミットできます。
2. **外部サービス非依存（自己完結性）**
   * 1Password や HashiCorp Vault などの外部シークレットストアや SaaS に依存することなく、ホームラボの k3s クラスタ内部で復号キーペアが自己完結します。
   * インターネット切断時や外部サービス障害時でも、クラスタ単体でシークレットの管理と適用が維持されるため、インフラの堅牢性に極めて寄与します。
3. **運用コストの低さ**
   * ローカルに `kubeseal` バイナリを1つダウンロードするだけで、APIキーや接続情報の暗号化が即時に行えるため、開発環境との親和性が最も高いと判断しました。

---

## 2. 運用手順

### ① 新規シークレットの暗号化手順 (メインPCから実行)
プレーンな Kubernetes Secret マニフェスト（または既存のクラスタ内 Secret）を `kubeseal` CLI に通すことで、暗号化された `SealedSecret` を生成します。

```powershell
# クラスタ内の既存Secretを暗号化してファイル出力する場合のコマンド例
$env:KUBECONFIG="C:\Users\ramal\.kube\homelab.yaml"

kubectl get secret <SECRET_NAME> -n <NAMESPACE> -o yaml | `
  ./bin/kubeseal.exe --controller-name=sealed-secrets --controller-namespace=kube-system -o yaml | `
  Out-File -Encoding utf8 <OUTPUT_FILE_PATH>.yaml
```

### ② デプロイと自動復号
生成された暗号化マニフェスト（例: `homelab-repo-sealedsecret.yaml`）をリポジトリの該当する GitOps パスに格納し、GitHub へ push します。

1. ArgoCD がリポジトリの変更を検知し、`SealedSecret` カスタムリソースをクラスタに同期（Apply）します。
2. `kube-system` で動作する Sealed Secrets コントローラーが検知し、自動的に復号して同一 Namespace 内に通常の `Secret` リソースを復元します。

---

## 3. 注意事項とトラブルシューティング
* **ブートストラップ時のデッドロック:**
  * GitHub のリポジトリ接続用トークン（例: `homelab-repo-secret`）を暗号化して GitOps に載せる場合、ArgoCD がリポジトリからファイルをクローンするためにこの Secret を必要とするため、**「初回のみ手動で `SealedSecret` を `kubectl apply` する」** ブートストラップ手順が必要になります（手動適用した瞬間に Secret が復号・作成され、ArgoCD の同期エラーが自動解消されます）。
