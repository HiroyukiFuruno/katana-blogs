#!/usr/bin/env bash

# ローカルに HEAD が登録されていない場合だけ、リモートの宣言を取得する。
resolve_default_branch() {
  local ref status refs
  if [[ -n "${WEB_CONTENT_DEFAULT_BRANCH:-}" ]]; then
    git check-ref-format --branch "$WEB_CONTENT_DEFAULT_BRANCH"
    return
  fi
  if ref="$(git symbolic-ref -q refs/remotes/origin/HEAD)"; then
    [[ "$ref" == refs/remotes/origin/* ]] || return 1
    git check-ref-format --branch "${ref#refs/remotes/origin/}"
    return
  else
    status=$?
    [[ "$status" == 1 ]] || return "$status"
  fi
  refs="$(git ls-remote --symref origin HEAD)" || return 1
  ref="$(awk '$1 == "ref:" && $3 == "HEAD" { print $2 }' <<<"$refs")" || return 1
  [[ "$ref" == refs/heads/* ]] || { echo "origin HEAD is not a branch" >&2; return 1; }
  git check-ref-format --branch "${ref#refs/heads/}"
}
