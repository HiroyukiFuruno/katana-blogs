#!/usr/bin/env bash
phase2_configure_token() {
  echo ""
  echo -e "${BOLD}🔑 Qiita Access Token の設定${RESET}"
  echo ""

  if [[ -f "${INFRA_DIR}/terraform.tfvars" ]]; then
    warn "terraform.tfvars は既に存在します。"
    echo ""
    echo -e "上書きしますか?"

    if [[ "$AUTO_YES" == "true" ]]; then
      info "terraform.tfvars が既に存在するため、上書きをスキップします。(--yes)"
      return 0
    fi

    select_option "上書きする" "スキップ"

    if [[ $SELECTED -eq 1 ]]; then
      info "トークン設定をスキップします。"
      return 0
    fi
  fi

  echo -e "${DIM}Qiita の設定 > アプリケーション > 個人用アクセストークンから発行してください。${RESET}"
  echo -e "${DIM}必要なスコープ: write_qiita${RESET}"
  echo -e "${DIM}https://qiita.com/settings/tokens/new${RESET}"
  echo ""

  local token
  while true; do
    echo -ne "${CYAN}?${RESET}  Qiita Access Token を入力 (非表示): "
    IFS= read -rs token
    echo ""

    if [[ -z "$token" ]]; then
      warn "トークンが空です。もう一度入力してください。"
    else
      break
    fi
  done

  # terraform.tfvars を生成
  (
    umask 077
    printf 'qiita_access_token = "%s"\n' "$token" > "${INFRA_DIR}/terraform.tfvars"
  )

  ok "terraform.tfvars を生成しました: ${INFRA_DIR}/terraform.tfvars"
}

# ------------------------------------------------------------
# Phase 3: Terraform 適用
# ------------------------------------------------------------

phase3_apply_terraform() {
  echo ""
  echo -e "${BOLD}🚀 Terraform で GitHub Secrets を登録${RESET}"
  echo ""

  # gh auth 認証確認
  info "GitHub CLI の認証状態を確認中..."

  if ! gh auth status &>/dev/null; then
    echo ""
    error "GitHub CLI が認証されていません。"
    echo ""
    echo -e "  以下のコマンドを実行してログインしてください:"
    echo ""
    echo -e "    ${BOLD}gh auth login${RESET}"
    echo ""
    echo -e "  ログイン後、再度このスクリプトを実行してください。"
    exit 1
  fi

  ok "GitHub CLI: 認証済"

  local gh_token
  gh_token=$(gh auth token)
  [[ -n "$gh_token" ]] || { error "GitHub CLI の認証情報が空です。"; return 1; }

  # リポジトリアクセス確認
  info "リモートリポジトリへのアクセスを確認中..."

  if ! GITHUB_TOKEN="$gh_token" gh repo view &>/dev/null; then
    echo ""
    error "リモートリポジトリにアクセスできません。"
    echo -e "  gh auth login で正しいアカウントにログインしているか確認してください。"
    exit 1
  fi

  ok "リモートリポジトリ: アクセス可能"
  echo ""

  # terraform init
  info "terraform init を実行中..."
  (cd "${INFRA_DIR}" && GITHUB_TOKEN="$gh_token" terraform init)
  echo ""

  # terraform apply の確認
  echo -e "GitHub Secrets に Qiita アクセストークンを登録するため、"
  echo -e "Terraform を実行してリポジトリの設定を更新します。"
  echo ""

  if [[ "$AUTO_YES" == "true" ]]; then
    SELECTED=0
  else
    select_option "Agree (実行)" "Cancel (中止)"
  fi

  if [[ $SELECTED -eq 1 ]]; then
    warn "Terraform の実行をキャンセルしました。"
    return 0
  fi

  # terraform apply
  info "terraform apply を実行します..."
  (cd "${INFRA_DIR}" && GITHUB_TOKEN="$gh_token" terraform apply -auto-approve)

  echo ""
  ok "Phase 3 完了: GitHub Secrets の登録が完了しました"
}
