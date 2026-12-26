# ${YOUR_REPOSITORY_NAME}

ローカルで Markdown を書き、GitHub に push したら Qiita / Zenn へ自動投稿できる記事管理基盤。

> システム構成・処理フローの詳細は [ARCHITECTURE.md](ARCHITECTURE.md) を参照。

## v1.0.1 の開発環境

Node.js 26 と npm 12、Python 3.15 を使用します。Zenn CLI は npm ci、原稿検査は python3.15 -m pip install -r requirements.txt で導入します。
Terraform の GitHub provider は infra/github/.terraform.lock.hcl に記録します。設定だけを調べる場合は infra/github で terraform init -backend=false と terraform validate を実行します。

### API migration note

投稿コマンドでは対象を --path、--all、または --base-sha で明示してください。変更がない場合は投稿しません。
手動実行のワークフローは公開用の全件を選択します。通常の push では変更した原稿のみを選びます。Qiita が記事IDを返さない場合はエラーにします。
同期には Git に設定した通常の認証を使用します。初期設定を行うときは、事前に gh で対象リポジトリにアクセスできるアカウントを選択してください。

## 事前準備

セットアップの前に、以下のサービス登録・連携を済ませてください。

| サービス | 必要な準備 | 参考リンク |
| --- | --- | --- |
| Qiita | アカウント登録済 | [Qiita](https://qiita.com/) |
| Qiita API | アクセストークン発行済（`write_qiita` scope） | [トークン発行画面](https://qiita.com/settings/tokens/new) |
| Zenn | GitHub 連携設定済（本リポジトリの `master` ブランチ） | [Zenn GitHub連携ガイド](https://zenn.dev/zenn/articles/connect-to-github) |

## 導入手順

### 方法1: GitHub CLI (gh) を使う場合 (推奨)

GitHub CLI がインストールされている場合は、以下のコマンドで Fork から Clone まで一気に完了できます。

```bash
# リポジトリ名を決める (例: my-blog)
export YOUR_REPOSITORY_NAME=xxxxx

# 本家を Fork してローカルにクローン
gh repo fork yukiyukiyukihiro/katana-blogs --clone --remote --fork-name ${YOUR_REPOSITORY_NAME}
cd ${YOUR_REPOSITORY_NAME}
```

### 方法2: Web 画面から操作する場合

1. **Fork**: GitHub上で [yukiyukiyukihiro/katana-blogs](https://github.com/yukiyukiyukihiro/katana-blogs) を自分のアカウントに Fork します。
2. **Clone**: Fork した自分のリポジトリをローカルにクローンします。

   ```bash
   # リポジトリ名を決める（例: my-blog）
   export YOUR_REPOSITORY_NAME=xxxxx

   git clone https://github.com/自分のユーザー名/${YOUR_REPOSITORY_NAME}.git
   cd ${YOUR_REPOSITORY_NAME}
   ```

## 初期セットアップ

初回セットアップは対話式スクリプトで完了します。

```bash
bash scripts/setup.sh
```

Git フックは `origin` の push URL から自分のフォークを特定し、その Issue を確認します。
SSH ホスト別名などを使う場合は `WEB_CONTENT_REPO=owner/repo` で対象を明示できます。
`bash scripts/web-content-hooks.sh issue-repository` で選択先を確認できます。

スクリプトが行うこと:

1. **リモート設定**: `origin` (自分のフォーク) と `upstream` (本家) を構成
2. **ツールインストール**: Homebrew, tfenv, Terraform, GitHub CLI の確認・インストール
3. **トークン設定**: Qiita Access Token を入力し `infra/github/terraform.tfvars` を生成
4. **Secrets 登録**: `terraform apply` で GitHub Actions Secrets に反映

## メンテナンス

### Upstream との同期

本家リポジトリ (`yukiyukiyukihiro/katana-blogs`) の更新を自分のフォークに取り込むには、以下のコマンドを実行します。

```bash
bash scripts/sync_upstream.sh
```

このコマンドは `upstream` からフェッチし、現在のブランチに `upstream/master` をマージします。

## ローカルコマンド

依存インストール:

```bash
python3 -m pip install --requirement requirements.txt
npm ci
```

Zenn ローカルプレビュー:

```bash
npx zenn preview
```

Qiita (draft / publish) をまとめて検証:

```bash
python3 scripts/publish_articles.py validate --all
```

Qiita (publish 対象だけ) を dry-run:

```bash
python3 scripts/publish_articles.py publish --all --dry-run
```

## 注意事項

- **CI が自動で push する**: workflow は `item_id` の書き戻しや `articles/` の同期コミットを `master` に push する。ローカルとの差分が生まれるため、**作業開始前に `git pull` を習慣化すること**
- `blogs/draft/` 配下は workflow の投稿対象外。ここに置いたまま master に push しても投稿されない。
  - **注意**: リポジトリを Public に設定している場合、下書き（draft/）の内容も GitHub 上で公開される。下書きを非公開にしたい場合は、リポジトリを **Private** に設定することを推奨。
- Qiita はフロントマターの `item_id` が空なら新規作成、値があれば更新処理
- Zenn への連携は、CI が `blogs/publish/<article>/zenn.md` を `articles/<article>.md` としてコピーし、Zenn の GitHub 連携が検知する仕組み
- Qiita 単体 / Zenn 単体での運用にも対応（片方のファイルだけ配置すればよい）

## 原稿を公開前に検査する

Python 3.15 で `python -m pip install -r requirements.txt` を実行します。
依存を更新するときは直接依存を `requirements.in` で指定し、
`uv pip compile --python-version 3.15 --universal --upgrade --no-header requirements.in --output-file requirements.txt`
で推移依存も固定します。
`python scripts/publish_articles.py validate --all` は下書きと公開用を検査します。
公開用だけを調べるときは `--all` を外してください。検査は原稿を変更せず、投稿APIにも接続しません。
`publish` でも全対象を先に検査するため、エラーが1件でもあれば投稿を開始しません。
`publish --all --dry-run` では投稿先の ID と slug を確認できます。

`article-lint.yml` で共通の執筆ルールと投稿先の設定を分けます。以下の上下限は設定例です。

```yaml
title: {max: 60}
platforms:
  zenn: {max: 70, unit: utf16}
  qiita: {}
body: {min: 200, max: 8000}
headings: {levels: [2, 3], min: 2, max: 10}
words: ["正本"]
severity: {words: warning, body: warning}
```

指定しない上下限は適用しません。重大度は既定で error です。warning は投稿を止めません。
本文は CommonMark のテキストのうち空白・改行を除いた Unicode コードポイント数です。
見出しとリンクの表示文字は含め、YAML、コード、画像、リンク先、装飾記号は除きます。
見出しは指定レベルだけを数えます。辞書はタイトルと本文の各テキスト内を部分一致で調べます。
例えば `blogs/draft/demo/qiita.md:12: warning words: 正本` は12行目の語を示します。

[Zenn の記事設定](https://zenn.dev/zenn/articles/zenn-cli-guide) の title は、
公式 zenn-cli の title-length 判定と同じく UTF-16 で70単位までとしています。
[Qiita API v2](https://qiita.com/api/v2/docs) の title は空でない文字列として検査し、
確認できなかった数値上限は設定していません。
