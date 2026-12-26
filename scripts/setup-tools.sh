#!/usr/bin/env bash
phase1_check_tools() {
  echo ""
  echo -e "${BOLD}📦 以下のツールをインストール / 確認します:${RESET}"
  echo ""

  local items=()

  if ! command -v brew &>/dev/null; then
    items+=("  • Homebrew (パッケージマネージャー) — ${YELLOW}新規インストール${RESET}")
  else
    items+=("  • Homebrew (パッケージマネージャー) — ${GREEN}確認済${RESET}")
  fi

  if ! command -v tfenv &>/dev/null; then
    items+=("  • tfenv (Terraform バージョン管理) — ${YELLOW}新規インストール${RESET}")
  else
    items+=("  • tfenv (Terraform バージョン管理) — ${GREEN}確認済${RESET}")
  fi

  if ! command -v terraform &>/dev/null; then
    items+=("  • Terraform (最新版) — ${YELLOW}新規インストール${RESET}")
  else
    items+=("  • Terraform (最新版) — ${GREEN}確認済${RESET}")
  fi

  if ! command -v gh &>/dev/null; then
    items+=("  • GitHub CLI (gh) — ${YELLOW}新規インストール${RESET}")
  else
    items+=("  • GitHub CLI (gh) — ${GREEN}確認済${RESET}")
  fi

  for item in "${items[@]}"; do
    echo -e "$item"
  done

  echo ""
  echo -e "${BOLD}選択してください:${RESET}"

  if [[ "$AUTO_YES" == "true" ]]; then
    ok "--yes のためインストール確認を省略します。"
    SELECTED=0
  else
    select_option "Agree" "No thank you"
  fi

  if [[ $SELECTED -eq 1 ]]; then
    info "セットアップを中断します。"
    exit 0
  fi

  echo ""
  info "ツールのインストールを開始します..."
  echo ""

  # Homebrew
  if ! command -v brew &>/dev/null; then
    info "Homebrew をインストール中..."
    local installer
    installer=$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)
    /bin/bash -c "$installer"
    ok "Homebrew インストール完了"
  else
    ok "Homebrew: 既にインストール済"
  fi

  # tfenv
  if ! command -v tfenv &>/dev/null; then
    info "tfenv をインストール中..."
    brew install tfenv
    ok "tfenv インストール完了"
  else
    ok "tfenv: 既にインストール済"
  fi

  # Terraform (tfenv 経由)
  if ! command -v terraform &>/dev/null; then
    info "Terraform (最新版) をインストール中..."
    tfenv install latest
    tfenv use latest
    ok "Terraform インストール完了"
  else
    terraform version
  fi

  # GitHub CLI
  if ! command -v gh &>/dev/null; then
    info "GitHub CLI をインストール中..."
    brew install gh
    ok "GitHub CLI インストール完了"
  else
    ok "GitHub CLI: 既にインストール済"
  fi

  echo ""
  ok "Phase 1 完了: すべてのツールが利用可能です"
}
