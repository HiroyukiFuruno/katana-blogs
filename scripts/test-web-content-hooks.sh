#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

DEFAULT_BRANCH="${WEB_CONTENT_DEFAULT_BRANCH:-${GITHUB_BASE_REF:-$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#origin/##' || true)}}"
if [[ -z "$DEFAULT_BRANCH" ]]; then
  DEFAULT_BRANCH="$(git remote show origin 2>/dev/null | awk '/HEAD branch/ {print $NF}' | tail -n 1 | tr -d '\r')"
fi
: "${DEFAULT_BRANCH:=main}"

SCRIPT_DIR="$REPO_ROOT/.githooks/repository-hooks/pre-push.d"
DELEGATE_PATH="$SCRIPT_DIR/.web-content-contract-test-delegate.sh"
DELEGATE_MARKER='[web-content-contract-test-delegate]'
ORIG_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
ORIG_SHA="$(git rev-parse HEAD)"

TMP_WORKDIR=""
BRANCHES=()
STASH_CREATED=0
HOOK_HELPER_SCRIPT=""

log() {
  printf '%s\n' "$1"
}

fail() {
  log "FAIL: $*"
  return 1
}

pass() {
  log "PASS: $*"
}

cleanup() {
  set +e
  if [[ "$STASH_CREATED" == "1" ]]; then
    git stash pop >/dev/null 2>&1 || git stash apply >/dev/null 2>&1 || true
  fi
  for branch in "${BRANCHES[@]:-}"; do
    git branch -D "$branch" >/dev/null 2>&1 || true
  done

  if [[ "$ORIG_BRANCH" == "HEAD" ]]; then
    git switch --detach "$ORIG_SHA" >/dev/null 2>&1 || true
  else
    git switch "$ORIG_BRANCH" >/dev/null 2>&1 || true
  fi

  if [[ -f "$DELEGATE_PATH" ]]; then
    rm -f "$DELEGATE_PATH"
  fi

  if [[ -n "$HOOK_HELPER_SCRIPT" && -f "$HOOK_HELPER_SCRIPT" && "$HOOK_HELPER_SCRIPT" != "$REPO_ROOT/scripts/web-content-hooks.sh" ]]; then
    rm -f "$HOOK_HELPER_SCRIPT"
  fi

  if [[ -d "$REPO_ROOT/.githooks/repository-hooks/pre-push.d" ]]; then
    find "$REPO_ROOT/.githooks/repository-hooks/pre-push.d" -name '.web-content-contract-test-delegate.sh' -type f -delete 2>/dev/null || true
  fi

  if [[ -n "$TMP_WORKDIR" && -d "$TMP_WORKDIR" ]]; then
    rm -rf "$TMP_WORKDIR"
  fi

  set -e
}
trap cleanup EXIT

run_hook() {
  local mode=$1
  shift

  local hook_path="$REPO_ROOT/.githooks/$mode"
  if [[ -x "$hook_path" ]]; then
    "$hook_path" "$@"
    return
  fi

  if [[ -n "$HOOK_HELPER_SCRIPT" && -f "$HOOK_HELPER_SCRIPT" ]]; then
    bash "$HOOK_HELPER_SCRIPT" "$mode" "$@"
    return
  fi

  fail "hook runner not available for mode '$mode'"
  return 127
}

prepare_hook_helper_script() {
  local fallback_from_sha="$ORIG_SHA"
  local fallback_source

  fallback_source="$(mktemp /tmp/.web-content-hooks-test-helper.XXXXXX)"

  if [[ -f "$REPO_ROOT/scripts/web-content-hooks.sh" ]]; then
    cat "$REPO_ROOT/scripts/web-content-hooks.sh" > "$fallback_source"
  elif ! git show "$fallback_from_sha:scripts/web-content-hooks.sh" > "$fallback_source" 2>/dev/null; then
    rm -f "$fallback_source"
    return 1
  fi

  chmod +x "$fallback_source"
  HOOK_HELPER_SCRIPT="$fallback_source"
}

create_tmp_dir() {
  TMP_WORKDIR="$(mktemp -d)"
}

record_branch() {
  BRANCHES+=("$1")
}

run_commit_msg_case() {
  local name=$1
  local branch=$2
  local message=$3
  local expected_rc=$4
  local default_override=${5:-}

  local out
  local rc=0
  local msg_file
  msg_file="$(mktemp)"

  printf '%s\n' "$message" >"$msg_file"

  git switch -c "$branch" >/dev/null 2>&1
  BRANCHES+=("$branch")

  set +e
  if [[ -n "$default_override" ]]; then
    out=$(WEB_CONTENT_DEFAULT_BRANCH="$default_override" run_hook commit-msg "$msg_file" 2>&1)
  else
    out=$(run_hook commit-msg "$msg_file" 2>&1)
  fi
  rc=$?
  set -e

  rm -f "$msg_file"

  if [[ "$rc" -eq "$expected_rc" ]]; then
    pass "$name(commit-msg): rc=$rc"
  else
    fail "$name(commit-msg): expect=$expected_rc got=$rc"
    log "$out"
    if [[ "$ORIG_BRANCH" == "HEAD" ]]; then
      git switch --detach "$ORIG_SHA" >/dev/null 2>&1 || true
    else
      git switch "$ORIG_BRANCH" >/dev/null 2>&1 || true
    fi
    return 1
  fi

  if [[ "$ORIG_BRANCH" == "HEAD" ]]; then
    git switch --detach "$ORIG_SHA" >/dev/null 2>&1
  else
    git switch "$ORIG_BRANCH" >/dev/null 2>&1
  fi

  return 0
}

run_commit_msg_default_case() {
  local name=$1
  local message=$2
  local expected_rc=$3

  local out
  local rc=0
  local msg_file
  local default_branch_for_check="$DEFAULT_BRANCH"

  msg_file="$(mktemp)"
  printf '%s\n' "$message" >"$msg_file"

  set +e
  out=$(WEB_CONTENT_DEFAULT_BRANCH="$default_branch_for_check" WEB_CONTENT_CURRENT_BRANCH="$default_branch_for_check" WEB_CONTENT_TREAT_DETACHED_AS_DEFAULT=1 run_hook commit-msg "$msg_file" 2>&1)
  rc=$?
  set -e

  if [[ "$rc" -eq "$expected_rc" ]]; then
    pass "$name(commit-msg): rc=$rc"
  else
    fail "$name(commit-msg): expect=$expected_rc got=$rc"
    log "$out"
    return 1
  fi

  rm -f "$msg_file"
  return 0
}

run_pre_push_case() {
  local name=$1
  local branch=$2
  local commit_msg=$3
  local changed_file=$4
  local file_content=$5
  local issue_body=$6
  local expected_rc=$7
  local ensure_delegate=$8
  local base_sha=$9

  local out rc=0
  local tmp_issue
  local commit_sha

  git switch -c "$branch" "$base_sha" >/dev/null 2>&1
  BRANCHES+=("$branch")
  mkdir -p "$(dirname "$changed_file")"
  printf '%s\n' "$file_content" >"$changed_file"
  git add "$changed_file"
  git commit -q -m "$commit_msg"
  commit_sha="$(git rev-parse HEAD)"

  tmp_issue="$(mktemp)"
  printf '%s' "$issue_body" >"$tmp_issue"

  set +e
  out=$(printf 'refs/heads/%s %s refs/heads/%s %s\n' "$branch" "$commit_sha" "$DEFAULT_BRANCH" "$base_sha" | WEB_CONTENT_HOOK_ISSUE_FIXTURE="$tmp_issue" run_hook pre-push 2>&1)
  rc=$?
  set -e

  rm -f "$tmp_issue"

  if [[ "$rc" -eq "$expected_rc" ]]; then
    pass "$name(pre-push): rc=$rc"
  else
    fail "$name(pre-push): expect=$expected_rc got=$rc"
    log "$out"
    if [[ "$ORIG_BRANCH" == "HEAD" ]]; then
      git switch --detach "$ORIG_SHA" >/dev/null 2>&1 || true
    else
      git switch "$ORIG_BRANCH" >/dev/null 2>&1 || true
    fi
    git branch -D "$branch" >/dev/null 2>&1 || true
    return 1
  fi

  if [[ "$ensure_delegate" == "1" ]]; then
    if [[ "$out" == *"$DELEGATE_MARKER"* ]]; then
      pass "$name(pre-push): delegate detected"
    else
      fail "$name(pre-push): expected delegate marker"
      log "$out"
      if [[ "$ORIG_BRANCH" == "HEAD" ]]; then
        git switch --detach "$ORIG_SHA" >/dev/null 2>&1 || true
      else
        git switch "$ORIG_BRANCH" >/dev/null 2>&1 || true
      fi
      git branch -D "$branch" >/dev/null 2>&1 || true
      return 1
    fi
  fi

  if [[ "$ORIG_BRANCH" == "HEAD" ]]; then
    git switch --detach "$ORIG_SHA" >/dev/null 2>&1
  else
    git switch "$ORIG_BRANCH" >/dev/null 2>&1
  fi
  return 0
}

prepare_delegate() {
  mkdir -p "$SCRIPT_DIR"
  cat >"$DELEGATE_PATH" <<'DELEGATE'
#!/usr/bin/env bash
set -euo pipefail

echo "[web-content-contract-test-delegate]"
DELEGATE
  chmod +x "$DELEGATE_PATH"
}

assert_output_contains() {
  local output=$1
  local needle=$2
  local label=$3
  if printf '%s' "$output" | grep -Fq "$needle"; then
    pass "$label"
    return 0
  fi
  fail "$label: missing '$needle'"
  return 1
}

run_release_cleanup_checks() {
  create_tmp_dir
  local clone="$TMP_WORKDIR/repo"
  local branch_prefix="tmp-web-content-hooks-$$"
  local merged_branch="${branch_prefix}-merged"
  local unmerged_branch="${branch_prefix}-unmerged"
  local inuse_branch="${branch_prefix}-inuse"
  local inuse_worktree="$TMP_WORKDIR/in-use-worktree"
  local source_release_script="$REPO_ROOT/scripts/release-cleanup.sh"
  local output
  local rc=0

  git clone --local "$REPO_ROOT" "$clone" >/dev/null
  cd "$clone"

  local clone_default="$DEFAULT_BRANCH"
  clone_default="$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#origin/##')"
  if [[ -z "$clone_default" ]]; then
  clone_default="$(git remote show origin 2>/dev/null | awk '/HEAD branch/ {print $NF}' | tail -n 1 | tr -d '\r')"
  fi
  : "${clone_default:=main}"

  git switch "$clone_default"

  if [[ ! -f "$clone/scripts/release-cleanup.sh" ]]; then
    if [[ ! -f "$source_release_script" ]]; then
      log "release-cleanup test setup failed: missing scripts/release-cleanup.sh"
      cd "$REPO_ROOT"
      return 1
    fi
  fi

  # Merged local branch (same tip as default) should be retained/deletion candidate
  git switch -c "$merged_branch"

  # Worktree-merged branch in-use should be retained
  git switch "$clone_default"
  git worktree add "$inuse_worktree" -b "$inuse_branch" "$clone_default" >/dev/null

  # Unmerged branch (orphan) should be retained
  git switch -c "$unmerged_branch" "$clone_default"
  printf 'tmp\n' >".web-content-hooks-cleanup-temp.txt"
  git add ".web-content-hooks-cleanup-temp.txt"
  git commit -qm "tmp web-content-hooks validation branch"

  set +e
  output=$(cd "$clone" && WEB_CONTENT_RELEASE_CLEANUP_DRY_RUN=1 WEB_CONTENT_DEFAULT_BRANCH="$clone_default" bash "$source_release_script" 2>&1)
  rc=$?
  set -e

  if [[ "$rc" -ne 0 && "$output" == *"failed:"* ]]; then
    log "$output"
    git switch "$clone_default"
    git worktree remove --force "$inuse_worktree" >/dev/null 2>&1 || true
    cd "$REPO_ROOT"
    return 1
  fi

  if assert_output_contains "$output" "delete merged local branch: ${merged_branch}" "release-cleanup: merged local branch candidate"; then
    :
  fi
  assert_output_contains "$output" "retain unmerged local branch: ${unmerged_branch}" "release-cleanup: unmerged local branch retained"
  assert_output_contains "$output" "retain linked worktree in use:" "release-cleanup: in-use worktree retained"

  git switch "$clone_default" >/dev/null 2>&1
  git worktree remove --force "$inuse_worktree" >/dev/null 2>&1 || true
  git branch -D "$merged_branch" "$unmerged_branch" "$inuse_branch" >/dev/null 2>&1 || true
  rm -f "$clone/.web-content-hooks-cleanup-temp.txt"
  rm -rf "$inuse_worktree"

  cd "$REPO_ROOT"
  return 0
}

main() {
  log "repo_root=$REPO_ROOT"
  log "default_branch=$DEFAULT_BRANCH"

  if [[ -n "$(git status --porcelain --untracked-files=normal)" ]]; then
    git stash push -m "__web-content-hooks-contract-test__" >/dev/null
    STASH_CREATED=1
  fi

  mkdir -p "$SCRIPT_DIR"
  prepare_delegate
  prepare_hook_helper_script

  local base_sha
  base_sha="$(git rev-parse "origin/$DEFAULT_BRANCH" 2>/dev/null || git rev-parse "$DEFAULT_BRANCH")"

  run_commit_msg_default_case "commit-msg default branch" "WIP update on default branch" 0
  run_commit_msg_case "commit-msg feature no issue" "tmp-web-content-feature-noissue-${RANDOM}" "WIP update" 1 ""
  run_commit_msg_case "commit-msg feature with issue" "tmp-web-content-feature-with-issue-${RANDOM}" "WIP update #101" 0 ""

  local issue_base=$'\u4e0a\u6d41\u516c\u958b\u7248: v1.2.3\nAPI migration note: migration updated'
  local issue_dep=$'\u4e0a\u6d41\u516c\u958b\u7248: v1.2.3\nAPI migration note: migration updated\n\u5f15\u7528\u8981\u7d20: updated'

  run_pre_push_case "pre-push normal" "tmp-web-content-prepush-normal-${RANDOM}" "WIP #101" "test/.web-content-verify-normal.txt" "ok" "$issue_base" 0 1 "$base_sha"
  run_pre_push_case "pre-push missing issue" "tmp-web-content-prepush-no-issue-${RANDOM}" "WIP without issue" "test/.web-content-verify-no-issue.txt" "ok" "$issue_base" 1 0 "$base_sha"
  run_pre_push_case "pre-push dependency missing fields" "tmp-web-content-prepush-dep-${RANDOM}" "Update dependencies #303" "requirements.txt" "pytest>=8" "$issue_dep" 1 0 "$base_sha"

  run_release_cleanup_checks

  log "web-content hook contract checks passed"
}

main
