#!/usr/bin/env bash
# 色定義
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[0;33m'
readonly CYAN='\033[0;36m'
readonly BOLD='\033[1m'
readonly DIM='\033[2m'
readonly RESET='\033[0m'

info()  { echo -e "${CYAN}ℹ${RESET}  $*"; }
ok()    { echo -e "${GREEN}✔${RESET}  $*"; }
warn()  { echo -e "${YELLOW}⚠${RESET}  $*"; }
error() { echo -e "${RED}✖${RESET}  $*" >&2; }

# ↑↓/jk キー選択UI
# 使い方: select_option "Agree" "No thank you"
# 戻り値: 選択されたインデックス (0-based) を $SELECTED に格納
select_option() {
  local options=("$@")
  local selected=0
  local count=${#options[@]}
  local i

  while true; do
    # 選択肢を描画
    for i in "${!options[@]}"; do
      if [[ $i -eq $selected ]]; then
        echo -e "  ${GREEN}▶ ${BOLD}${options[$i]}${RESET}"
      else
        echo -e "    ${DIM}${options[$i]}${RESET}"
      fi
    done

    echo -e "\n${DIM}(↑↓/jkで選択、Enterで確定)${RESET}"

    # キー入力を読み取り
    local key
    IFS= read -rsn1 key

    # 矢印キー等のエスケープシーケンス処理
    if [[ "$key" == $'\x1b' ]]; then
      local next_chars
      # macOS の bash (3.2) では小数点以下の timeout に対応していないため整数を使用
      IFS= read -rsn2 -t 1 next_chars || return 1
      [[ ${#next_chars} == 2 ]] || return 1
      key+="$next_chars"
    fi

    case "$key" in
      $'\x1b[A'|$'\x1bOA'|k) # Up
        if [[ $selected -gt 0 ]]; then
          selected=$((selected - 1))
        fi
        ;;
      $'\x1b[B'|$'\x1bOB'|j) # Down
        if [[ $selected -lt $((count - 1)) ]]; then
          selected=$((selected + 1))
        fi
        ;;
      "") # Enter
        SELECTED=$selected
        return 0
        ;;
    esac

    # 描画をクリアしてループ（選択肢行数 + \n + ヒント行）
    local lines_to_clear=$((count + 2))
    for ((i = 0; i < lines_to_clear; i++)); do
      printf '\033[1A\033[2K'
    done
  done
}
