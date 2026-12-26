#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# katana-blogs 初期セットアップスクリプト
#
# Phase 0: Git リモート設定 (origin, upstream)
# Phase 1: ツール確認 & インストール (Homebrew, tfenv, gh, Terraform)
# Phase 2: Qiita トークン設定 → terraform.tfvars 生成
# Phase 3: Terraform 適用 (GitHub Secrets 登録)
# ============================================================

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
INFRA_DIR="${PROJECT_ROOT}/infra/github"

source "$SCRIPT_DIR/terminal.sh"
source "$SCRIPT_DIR/setup-tools.sh"
source "$SCRIPT_DIR/setup-publication.sh"

phase0_setup_remotes() {
  echo ""
  echo -e "${BOLD}🌐 Git リモートの設定 (origin / upstream)${RESET}"
  echo ""

  local current_origin_url remotes
  current_origin_url=$(git remote get-url origin)
  remotes=$(git remote)

  # upstream の確認
  if ! grep -qx upstream <<< "$remotes"; then
    info "upstream リモートが見つかりません。本家リポジトリを登録します..."
    git remote add upstream https://github.com/yukiyukiyukihiro/katana-blogs.git
    ok "upstream を登録しました: https://github.com/yukiyukiyukihiro/katana-blogs.git"
  else
    git remote get-url upstream >/dev/null
    ok "upstream は設定済みです"
  fi

  # origin が本家を指している場合の処理
  if [[ "$current_origin_url" =~ github\.com[:/](HiroyukiFuruno|yukiyukiyukihiro)/katana-blogs(\.git)?$ ]]; then
    warn "現在の origin が本家リポジトリを指しています。"
    echo -e "自分のフォーク用リポジトリを origin として設定し、本家を upstream とすることを推奨します。"
    echo ""
    echo -e "フォーク済みの自分のリポジトリ URL (https://github.com/YOUR_NAME/katana-blogs.git) を入力してください:"
    echo -e "${DIM}(空のまま Enter で現在の設定を維持します)${RESET}"
    echo ""

    local fork_url
    echo -ne "${CYAN}?${RESET}  Fork URL: "
    read -r fork_url

    if [[ -n "$fork_url" ]]; then
      git remote set-url origin "$fork_url"
      ok "origin を変更しました"
    else
      info "設定を維持します。"
    fi
  else
    ok "origin は設定済みです"
  fi
}

main() {
  local AUTO_YES="false"
  # 引数処理
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -y|--yes)
        AUTO_YES="true"
        shift
        ;;
      *)
        shift
        ;;
    esac
  done

  echo ""
  echo -e "${BOLD}╔══════════════════════════════════════╗${RESET}"
  echo -e "${BOLD}║   katana-blogs 初期セットアップ      ║${RESET}"
  echo -e "${BOLD}╚══════════════════════════════════════╝${RESET}"

  phase0_setup_remotes
  phase1_check_tools
  phase2_configure_token
  phase3_apply_terraform

  echo ""
  echo -e "${GREEN}${BOLD}🎉 セットアップが完了しました!${RESET}"
  echo ""
  echo -e "  次のステップ:"
  echo -e "    1. ${DIM}blogs/draft/<article>/qiita.md を執筆${RESET}"
  echo -e "    2. ${DIM}公開時に blogs/publish/ へ移動して master に push${RESET}"
  echo ""
}

main "$@"
