#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"
CURRENT_BRANCH="${WEB_CONTENT_CURRENT_BRANCH:-$(git rev-parse --abbrev-ref HEAD)}"

issue_repository() {
  local repository="${WEB_CONTENT_REPO:-}" url
  if [[ -z "$repository" ]]; then
    url="$(git remote get-url --push origin)"
    case "$url" in
      https://github.com/*) repository="${url#https://github.com/}" ;;
      git@github.com:*) repository="${url#git@github.com:}" ;;
      ssh://git@github.com/*) repository="${url#ssh://git@github.com/}" ;;
    esac
    repository="${repository%.git}"
  fi
  if [[ ! "$repository" =~ ^[[:alnum:]_-]+/[[:alnum:]_.-]+$ || "$repository" =~ /\.\.?$ ]]; then
    echo 'Cannot identify GitHub repository. Set WEB_CONTENT_REPO=owner/repo.' >&2
    return 1
  fi
  printf '%s\n' "$repository"
}

resolve_default_branch() {
  local branch
  branch="$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  [[ -n "$branch" ]] && { printf '%s\n' "${branch#origin/}"; return; }
  branch="$(git remote show origin 2>/dev/null | awk '/HEAD branch/ {print $NF}' | tail -n 1 || true)"
  printf '%s\n' "${branch:-main}"
}

DEFAULT_BRANCH="${WEB_CONTENT_DEFAULT_BRANCH:-$(resolve_default_branch)}"

run_legacy_hooks() {
  local hook_name="$1" hooks_dir hook
  shift || true
  hooks_dir="$(git rev-parse --git-common-dir)/hooks"
  hook="$hooks_dir/$hook_name"
  if [[ -x "$hook" && ! "$hook" -ef "$REPO_ROOT/.githooks/$hook_name" ]]; then
    "$hook" "$@" < "$hook_input"
  fi
  local delegate_dir="$REPO_ROOT/.githooks/repository-hooks/$hook_name.d"
  [[ -d "$delegate_dir" ]] || return 0
  while IFS= read -r hook; do
    [[ -x "$hook" ]] || continue
    "$hook" "$@" < "$hook_input"
  done \
    < <(find "$delegate_dir" -maxdepth 1 -type f -print | sort)
}

collect_issue_numbers() {
  printf '%s\n' "$1" | grep -oE '#[0-9]+' | sed 's/#//' | awk '!seen[$0]++' || true
}

issue_body() {
  local issue="$1"
  if [[ -n "${WEB_CONTENT_HOOK_ISSUE_FIXTURE:-}" && -s "$WEB_CONTENT_HOOK_ISSUE_FIXTURE" ]]; then
    cat "$WEB_CONTENT_HOOK_ISSUE_FIXTURE"
    return
  fi
  command -v gh >/dev/null || {
    echo 'failed: gh command is required for pre-push issue validation. Set WEB_CONTENT_HOOK_ISSUE_FIXTURE for offline checks.' >&2
    return 1
  }
  local repository
  repository="$(issue_repository)" || return 1
  gh api "repos/${repository}/issues/${issue}" --jq '.body // ""'
}

assert_issue_contract() {
  local issue="$1" dependency="$2" body="$3" missing=()
  grep -Eiq '上流.*公開版|上流.*公開|上流公開|release published|published release' <<<"$body" || missing+=('上流公開版')
  grep -Eq 'API migration note|API migration' <<<"$body" || missing+=('API migration note')
  if [[ "$dependency" == 1 ]]; then
    grep -Eiq '依存.*manifest|依存 manifest|manifest' <<<"$body" || missing+=('依存manifest')
    grep -Eiq 'lockfile|package-lock\.(json|yaml|yml)|bun\.lock(b|\.md)?|yarn\.lock|pnpm-lock\.(yaml|yml)|Cargo\.lock|poetry\.lock|uv\.lock|Pipfile\.lock|requirements\.lock' <<<"$body" || missing+=('lockfile')
    grep -Eiq '検証証跡|検証 .* 証跡|verification evidence|validation evidence' <<<"$body" || missing+=('検証証跡')
  fi
  if (( ${#missing[@]} )); then
    echo "failed: issue #${issue} lacks required contract fields: ${missing[*]}" >&2
    return 1
  fi
}

commit_msg_hook() {
  local message_file="$1" message
  local hook_input=/dev/null
  run_legacy_hooks commit-msg "$message_file"
  [[ "$CURRENT_BRANCH" == "$DEFAULT_BRANCH" || ( "$CURRENT_BRANCH" == HEAD && "${WEB_CONTENT_TREAT_DETACHED_AS_DEFAULT:-1}" == 1 ) ]] && return
  message="$(tr -d '\r' <"$message_file")"
  [[ -n "$message" ]] || { echo 'failed: commit message file is empty.' >&2; return 1; }
  grep -Eq '^[0-9]+$' <<<"$(collect_issue_numbers "$message")" || {
    echo 'failed: non-default branch commits require issue reference (例: #123).' >&2
    return 1
  }
}

pre_push_hook() {
  hook_input="$(mktemp)"
  trap 'rm -f "$hook_input"' EXIT
  cat > "$hook_input"
  run_legacy_hooks pre-push "$@"
  local local_ref local_sha remote_ref remote_sha base commits commit message ids file issue body files dependency
  while read -r local_ref local_sha remote_ref remote_sha; do
    [[ "$remote_ref" == refs/heads/* && "$local_ref" != "(delete)" ]] || continue
    [[ "$remote_ref" != "refs/heads/$DEFAULT_BRANCH" || "$local_ref" != "refs/heads/$DEFAULT_BRANCH" ]] || continue
    base="$remote_sha"
    if [[ "$base" =~ ^0+$ ]]; then
      base="$(git merge-base "origin/$DEFAULT_BRANCH" "$local_sha")"
    fi
    commits="$(git rev-list "$base..$local_sha")"
    [[ -n "$commits" ]] || continue
    files="$(git diff --name-only --no-renames "$base..$local_sha")"
    dependency=0
    while IFS= read -r file; do
      case "${file##*/}" in
      package.json|requirements.txt|requirements.in|requirements-dev.txt|pyproject.toml|Cargo.toml|go.mod|go.sum|Pipfile|requirements.*.txt|bun.lock|bun.lockb|package-lock.json|package-lock.yml|pnpm-lock.yaml|yarn.lock|Cargo.lock|poetry.lock|uv.lock|Pipfile.lock|requirements.lock) dependency=1;;
      esac
    done <<< "$files"
    while read -r commit; do
      message="$(git log --format=%B -n 1 "$commit")"
      ids="$(collect_issue_numbers "$message")"
      [[ -n "$ids" ]] || { echo "failed: $commit requires an issue reference" >&2; return 1; }
      while read -r issue; do
        body="$(issue_body "$issue")"
        assert_issue_contract "$issue" "$dependency" "$body"
      done <<< "$ids"
    done <<< "$commits"
  done < "$hook_input"
}

case "${1:-}" in
  issue-repository) issue_repository;;
  commit-msg) shift; commit_msg_hook "$@";;
  pre-push) shift || true; pre_push_hook "$@";;
  *) echo "failed: unsupported or missing hook mode in $(basename "${BASH_SOURCE[0]}")." >&2; exit 1;;
esac
