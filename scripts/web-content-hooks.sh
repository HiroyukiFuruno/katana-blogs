#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

REPO_IDENTIFIER="${WEB_CONTENT_REPO:-HiroyukiFuruno/katana-blogs}"
SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"
CURRENT_BRANCH="${WEB_CONTENT_CURRENT_BRANCH:-$(git rev-parse --abbrev-ref HEAD)}"

resolve_default_branch() {
  local branch
  branch="$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  if [[ -n "$branch" ]]; then
    printf "%s\n" "${branch#origin/}"
    return
  fi

  branch="$(git remote show origin 2>/dev/null | awk '/HEAD branch/ {print $NF}' | tail -n 1 || true)"
  if [[ -n "$branch" ]]; then
    printf "%s\n" "$branch"
    return
  fi

  printf "main\n"
}

DEFAULT_BRANCH="${WEB_CONTENT_DEFAULT_BRANCH:-$(resolve_default_branch)}"
  run_legacy_hooks() {
  local hook_name="$1"
  shift || true

  local hooks_dir existing_hook
  hooks_dir="$(git rev-parse --git-path hooks)"
  existing_hook="${hooks_dir}/${hook_name}"
  if [[ -x "$existing_hook" ]]; then
    "$existing_hook" "$@"
  fi

  local delegate_dir="${REPO_ROOT}/.githooks/repository-hooks/${hook_name}.d"
  if [[ -d "$delegate_dir" ]]; then
    while IFS= read -r hook; do
      [[ -x "$hook" ]] || continue
      "$hook" "$@"
    done < <(find "$delegate_dir" -maxdepth 1 -type f -print | sort)
  fi
}

collect_issue_numbers() {
  local text="$1"
  local matches
  matches="$(printf "%s\n" "$text" | grep -oE '#[0-9]+' || true)"
  if [[ -z "$matches" ]]; then
    return
  fi
  printf "%s\n" "$matches" | sed 's/#//' | awk '!seen[$0]++'
}

issue_body() {
  local issue_number="$1"
  local body_from_fixture=""

  if [[ -n "${WEB_CONTENT_HOOK_ISSUE_FIXTURE:-}" && -f "$WEB_CONTENT_HOOK_ISSUE_FIXTURE" ]]; then
    body_from_fixture="$(cat "$WEB_CONTENT_HOOK_ISSUE_FIXTURE")"
    if [[ -n "$body_from_fixture" ]]; then
      printf "%s" "$body_from_fixture"
      return
    fi
  fi

  if ! command -v gh >/dev/null 2>&1; then
    echo "failed: gh command is required for pre-push issue validation. Install GitHub CLI or set WEB_CONTENT_HOOK_ISSUE_FIXTURE." >&2
    exit 1
  fi

  gh api "repos/${REPO_IDENTIFIER}/issues/${issue_number}" --jq '.body // ""'
}

assert_issue_contract() {
  local issue_number="$1"
  local need_dependency_fields="$2"
  local body="$3"

  local missing=()
  if ! grep -Eiq "上流.*公開版|上流.*公開|上流公開|release published|published release" <<< "$body"; then
    missing+=("上流公開版")
  fi
  if ! grep -Eq "API migration note|API migration" <<< "$body"; then
    missing+=("API migration note")
  fi
  if [[ "$need_dependency_fields" == "1" ]]; then
    if ! grep -Eiq "依存.*manifest|依存 manifest|manifest" <<< "$body"; then
      missing+=("依存manifest")
    fi
      if ! grep -Eiq "lockfile|package-lock\\.(json|yaml|yml)|bun\\.lock(b|\\.md)?|yarn\\.lock|pnpm-lock\\.(yaml|yml)|Cargo\\.lock|poetry\\.lock|uv\\.lock|Pipfile\\.lock|requirements\\.lock" <<< "$body"; then
      missing+=("lockfile")
    fi
    if ! grep -Eiq "検証証跡|検証 .* 証跡|verification evidence|validation evidence" <<< "$body"; then
      missing+=("検証証跡")
    fi
  fi

  if (( ${#missing[@]} > 0 )); then
    echo "failed: issue #${issue_number} lacks required contract fields: ${missing[*]}" >&2
    return 1
  fi
}

commit_msg_hook() {
  local message_file="$1"
  run_legacy_hooks commit-msg "$message_file"

  if [[ "$CURRENT_BRANCH" == "$DEFAULT_BRANCH" ]] || [[ "$CURRENT_BRANCH" == "HEAD" && "${WEB_CONTENT_TREAT_DETACHED_AS_DEFAULT:-1}" == "1" ]]; then
    return 0
  fi

  local message
  message="$(cat "$message_file" | tr -d '\r')"
  if [[ -z "$message" ]]; then
    echo "failed: commit message file is empty." >&2
    return 1
  fi

  if ! collect_issue_numbers "$message" | grep -Eq '^[0-9]+$' ; then
    echo "failed: non-default branch commits require issue reference (例: #123)." >&2
    return 1
  fi
}

pre_push_hook() {
  run_legacy_hooks pre-push "$@"

  declare -A issues_seen=()
  declare -A changed_files=()
  local has_non_default_push=0
  local need_dependency_checks=0
  local commit_range base_sha
  local zero_sha="0000000000000000000000000000000000000000"

  while IFS=' ' read -r local_ref local_sha _remote_ref remote_sha; do
    [[ -z "$local_ref" ]] && continue
    [[ "$local_ref" != refs/heads/* ]] && continue
    local branch_name="${local_ref#refs/heads/}"

    if [[ "$branch_name" == "$DEFAULT_BRANCH" || -z "${local_sha}" ]]; then
      continue
    fi

    if [[ "$branch_name" == "HEAD" ]]; then
      continue
    fi

    has_non_default_push=1
    base_sha="$remote_sha"
    if [[ "$base_sha" == "$zero_sha" ]]; then
      base_sha="$(git merge-base "origin/$DEFAULT_BRANCH" "$branch_name" 2>/dev/null || true)"
      if [[ -z "$base_sha" ]]; then
        base_sha="origin/$DEFAULT_BRANCH"
      fi
    fi
    if ! git cat-file -e "${base_sha}^{commit}" 2>/dev/null; then
      base_sha="origin/$DEFAULT_BRANCH"
    fi

    local commit_range="${base_sha}..${local_sha}"
    while IFS= read -r commit; do
      [[ -z "$commit" ]] && continue
      local message
      message="$(git log --format=%B -n 1 "$commit" | sed '/^$/q')"
      while IFS= read -r issue; do
        [[ -z "$issue" ]] && continue
        issues_seen["$issue"]=1
      done < <(collect_issue_numbers "$message")
    done < <(git rev-list "$commit_range" 2>/dev/null || true)

    while IFS= read -r file; do
      [[ -z "$file" ]] && continue
      changed_files["$file"]=1
    done < <(git diff --name-only "$commit_range" 2>/dev/null || true)
  done

  if (( has_non_default_push == 0 )); then
    return 0
  fi

  if (( ${#issues_seen[@]} == 0 )); then
    echo "failed: downstream push requires at least one issue reference (例: #123) on non-default branch." >&2
    return 1
  fi

  for file in "${!changed_files[@]}"; do
    case "$file" in
      package.json|requirements.txt|requirements.in|requirements-dev.txt|pyproject.toml|Cargo.toml|go.mod|go.sum|Pipfile|requirements.*.txt)
        need_dependency_checks=1
        ;;
      bun.lock|bun.lockb|package-lock.json|package-lock.yml|pnpm-lock.yaml|yarn.lock|Cargo.lock|poetry.lock|uv.lock|Pipfile.lock|requirements.lock)
        need_dependency_checks=1
        ;;
    esac
  done

  for issue in "${!issues_seen[@]}"; do
    local body
    body="$(issue_body "$issue")"
    assert_issue_contract "$issue" "$need_dependency_checks" "$body"
  done
}

main() {
  local mode="${1:-}"
  if [[ -z "$mode" ]]; then
    echo "failed: hook mode is missing in ${SCRIPT_NAME}." >&2
    exit 1
  fi

  case "$mode" in
    commit-msg)
      shift
      commit_msg_hook "$@"
      ;;
    pre-push)
      shift || true
      pre_push_hook "$@"
      ;;
    *)
      echo "failed: unsupported mode '${mode}' in ${SCRIPT_NAME}." >&2
      exit 1
      ;;
  esac
}

main "$@"
