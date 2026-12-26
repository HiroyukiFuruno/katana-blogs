#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# katana-blogs Upstream 同期スクリプト
#
# このスクリプトは本家リポジトリ (upstream) からの変更を
# ローカルおよび自分のフォーク (origin) に同期します。
# ============================================================

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/terminal.sh"

sync_upstream() {
  echo ""
  echo -e "${BOLD}🔄 Upstream からの変更を同期 (一括)${RESET}"
  echo ""

  if ! git remote get-url upstream >/dev/null; then
    error "upstream リモートが設定されていません。"
    echo -e "まず ${BOLD}bash scripts/setup.sh${RESET} を実行してリモート設定を行ってください。"
    exit 1
  fi

  info "upstream から最新情報を取得中..."
  git fetch upstream

  local current_branch
  current_branch=$(git symbolic-ref --short HEAD)

  echo -e "upstream/master を ${current_branch} にマージしますか?"
  select_option "Yes (実行)" "No (キャンセル)"

  if [[ $SELECTED -eq 0 ]]; then
    info "マージを実行します..."
    if git merge upstream/master; then
      ok "マージが完了しました。"

      echo ""
      echo -e "マージした内容を origin/${current_branch} にプッシュしますか?"
      select_option "Yes (プッシュ)" "No (ローカルのみ更新)"

      if [[ $SELECTED -eq 0 ]]; then
        info "プッシュを実行中..."
        git push origin "$current_branch"
        ok "プッシュが完了しました。"
      else
        info "プッシュをスキップしました。"
      fi
    else
      error "コンフリクトが発生しました。手動で解決してください。"
      exit 1
    fi
  else
    info "同期をキャンセルしました。"
  fi
}

# ------------------------------------------------------------
# メイン
# ------------------------------------------------------------

main() {
  echo ""
  echo -e "${BOLD}╔══════════════════════════════════════╗${RESET}"
  echo -e "${BOLD}║   katana-blogs Upstream 同期         ║${RESET}"
  echo -e "${BOLD}╚══════════════════════════════════════╝${RESET}"

  sync_upstream

  echo ""
  ok "同期プロセスが完了しました。"
  echo ""
}

main "$@"
