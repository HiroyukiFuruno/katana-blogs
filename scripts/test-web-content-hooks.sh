#!/usr/bin/env bash
set -euo pipefail

# 検証先は作り捨てのローカルリポジトリだけに限定する。
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
unset WEB_CONTENT_RELEASE_PUBLISHED WEB_CONTENT_RELEASE_ALLOW_REMOTE_DELETE
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
SOURCE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/web-content-hooks.XXXXXX")"
trap 'rm -rf "$TMP_ROOT"' EXIT

pass() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
run_git() { git -C "$1" "${@:2}"; }

make_repo() {
  local repo="$TMP_ROOT/repo" remote="$TMP_ROOT/remote.git"
  mkdir -p "$repo"
  git init --bare -q -b main "$remote"
  git init -q -b main "$repo"
  run_git "$repo" config user.name contract-test
  run_git "$repo" config user.email contract-test@example.invalid
  run_git "$repo" config commit.gpgsign false
  run_git "$repo" remote add origin "$remote"
  run_git "$repo" config core.hooksPath .githooks
  printf '# contract test\n' >"$repo/README.md"
  run_git "$repo" add README.md
  run_git "$repo" commit -qm 'Initial contract test commit'
  run_git "$repo" push -q -u origin main
  run_git "$repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  mkdir "$repo/scripts"
  cp "$SOURCE_ROOT/scripts/repository.sh" "$repo/scripts/"
  run_git "$repo" add scripts/repository.sh
  cp "$SOURCE_ROOT/scripts/web-content-hooks.sh" "$repo/scripts-web-content-hooks.sh"
  cp "$SOURCE_ROOT/scripts/release-cleanup.sh" "$repo/release-cleanup.sh"
  chmod +x "$repo/scripts-web-content-hooks.sh" "$repo/release-cleanup.sh"
  run_git "$repo" add scripts-web-content-hooks.sh release-cleanup.sh
  run_git "$repo" commit -qm 'Add contract scripts'
  run_git "$repo" push -q origin main
  printf '%s\n' "$repo"
}

commit_msg_checks() {
  local repo="$1" msg="$TMP_ROOT/message"
  printf 'change without issue\n' >"$msg"
  if (cd "$repo" && WEB_CONTENT_DEFAULT_BRANCH=main WEB_CONTENT_CURRENT_BRANCH=feature \
    bash "$repo/scripts-web-content-hooks.sh" commit-msg "$msg") >/dev/null 2>&1; then
    fail 'commit-msg rejected no-issue commit'
  fi
  printf 'change #1\n' >"$msg"
  (cd "$repo" && WEB_CONTENT_DEFAULT_BRANCH=main WEB_CONTENT_CURRENT_BRANCH=feature \
    bash "$repo/scripts-web-content-hooks.sh" commit-msg "$msg") >/dev/null
  pass 'commit-msg requires issue on feature branch'
}

pre_push_checks() {
  local repo="$1" base commit fixture
  mkdir -p "$repo/.githooks/repository-hooks/pre-push.d"
  export DELEGATED="$TMP_ROOT/delegated"
  cat > "$repo/.githooks/repository-hooks/pre-push.d/first" <<'DELEGATE'
#!/usr/bin/env bash
cat > "$DELEGATED"
DELEGATE
  chmod +x "$repo/.githooks/repository-hooks/pre-push.d/first"
  printf '.githooks/\n' >> "$repo/.git/info/exclude"
  base="$(run_git "$repo" rev-parse HEAD)"
  run_git "$repo" switch -q -c feature
  printf 'content\n' >"$repo/content.md"
  run_git "$repo" add content.md
  run_git "$repo" commit -qm 'content update #1'
  commit="$(run_git "$repo" rev-parse HEAD)"
  fixture="$TMP_ROOT/issue-body"
  printf '上流公開版: v1\nAPI migration note: none\n' >"$fixture"
  printf 'refs/heads/feature %s refs/heads/main %s\n' "$commit" "$base" |
    (cd "$repo" && WEB_CONTENT_HOOK_ISSUE_FIXTURE="$fixture" WEB_CONTENT_DEFAULT_BRANCH=main \
      bash "$repo/scripts-web-content-hooks.sh" pre-push) >/dev/null
  grep -Fq "refs/heads/feature $commit refs/heads/main $base" "$DELEGATED" || fail 'delegate missed pre-push input'
  pass 'pre-push validates issue contract with fixture'

  run_git "$repo" switch -q -c no-issue "$base"
  printf 'content\n' >"$repo/no-issue.md"
  run_git "$repo" add no-issue.md
  run_git "$repo" commit -qm 'content without issue'
  commit="$(run_git "$repo" rev-parse HEAD)"
  if printf 'refs/heads/no-issue %s refs/heads/main %s\n' "$commit" "$base" |
    (cd "$repo" && WEB_CONTENT_HOOK_ISSUE_FIXTURE="$fixture" WEB_CONTENT_DEFAULT_BRANCH=main \
      bash "$repo/scripts-web-content-hooks.sh" pre-push) >/dev/null 2>&1; then
    fail 'pre-push accepted a branch without an issue reference'
  fi
  pass 'pre-push requires issue reference'

  run_git "$repo" switch -q -c dependency "$base"
  printf 'pytest>=8\n' >"$repo/requirements.txt"
  run_git "$repo" add requirements.txt
  run_git "$repo" commit -qm 'dependency update #2'
  commit="$(run_git "$repo" rev-parse HEAD)"
  if printf 'refs/heads/dependency %s refs/heads/main %s\n' "$commit" "$base" |
    (cd "$repo" && WEB_CONTENT_HOOK_ISSUE_FIXTURE="$fixture" WEB_CONTENT_DEFAULT_BRANCH=main \
      bash "$repo/scripts-web-content-hooks.sh" pre-push) >/dev/null 2>&1; then
    fail 'pre-push accepted dependency issue without manifest evidence'
  fi
  printf '依存manifest: requirements.txt\nlockfile: package-lock.json\n検証証跡: pytest\n' >> "$fixture"
  printf 'refs/heads/dependency %s refs/heads/main %s\n' "$commit" "$base" |
    (cd "$repo" && WEB_CONTENT_HOOK_ISSUE_FIXTURE="$fixture" WEB_CONTENT_DEFAULT_BRANCH=main \
      bash "$repo/scripts-web-content-hooks.sh" pre-push)
  pass 'pre-push requires dependency evidence'
}

cleanup_checks() {
  local repo="$1" remote="$TMP_ROOT/remote.git" output
  run_git "$repo" switch -q main
  run_git "$repo" branch merged
  run_git "$repo" switch -q -c unmerged
  printf 'unmerged\n' >"$repo/unmerged.md"
  run_git "$repo" add unmerged.md
  run_git "$repo" commit -qm 'unmerged contract branch'
  run_git "$repo" push -q origin unmerged
  run_git "$repo" switch -q main
  local status=0
  output="$(cd "$repo" && WEB_CONTENT_RELEASE_CLEANUP_DRY_RUN=1 \
    WEB_CONTENT_DEFAULT_BRANCH=main bash ./release-cleanup.sh --dry-run 2>&1)" || status=$?
  [[ "$status" == 1 ]] || fail "cleanup returned $status instead of reporting retained work"
  [[ "$output" == *'remote cleanup disabled'* ]] || fail 'cleanup did not retain remote branches by default'
  run_git "$repo" show-ref --verify --quiet refs/remotes/origin/unmerged || fail 'remote branch was not retained'
  [[ "$output" == *'retain unmerged local branch: unmerged'* ]] || fail 'unmerged local branch was not retained'
  [[ "$output" == *'delete merged local branch: merged'* ]] || fail 'merged local branch was not identified'
  pass 'release cleanup protects remote and unmerged branches'
  run_git "$repo" push -q origin merged
  run_git "$repo" switch -q unmerged
  if (cd "$repo" && bash ./release-cleanup.sh) >"$TMP_ROOT/unpublished" 2>&1; then
    fail 'cleanup accepted unpublished release'
  fi
  [[ "$(run_git "$repo" branch --show-current)" == unmerged ]] || fail 'unexpected switch'
  if (cd "$repo" && WEB_CONTENT_RELEASE_PUBLISHED=1 WEB_CONTENT_RELEASE_ALLOW_REMOTE_DELETE=1 \
       bash ./release-cleanup.sh) >"$TMP_ROOT/published" 2>&1; then
    fail 'cleanup did not signal retained branches'
  fi
  [[ "$(run_git "$repo" branch --show-current)" == main ]] || fail 'did not switch to main'
  if run_git "$repo" show-ref --verify --quiet refs/heads/merged; then fail 'merged local retained'; fi
  if run_git "$remote" show-ref --verify --quiet refs/heads/merged; then fail 'merged remote retained'; fi
  run_git "$remote" show-ref --verify --quiet refs/heads/unmerged || fail 'unmerged branch lost'
  pass 'unpublished refusal and published local bare remote cleanup'
  test -d "$remote" || fail 'local bare remote disappeared'
}

repository_checks() (
  cd "$1"
  export WEB_CONTENT_DEFAULT_BRANCH=main
  unset WEB_CONTENT_REPO
  local url
  for url in https://github.com/fork-owner/writing.git git@github.com:fork-owner/writing.git ssh://git@github.com/fork-owner/writing; do
    git remote set-url --push origin "$url"
    [[ "$(bash ./scripts-web-content-hooks.sh issue-repository)" == fork-owner/writing ]] || fail 'fork mismatch'
  done
  git config --unset-all remote.origin.pushurl
  if bash ./scripts-web-content-hooks.sh issue-repository >/dev/null 2>&1; then
    fail 'unknown remote accepted'
  fi
  [[ "$(WEB_CONTENT_REPO=team/editor bash ./scripts-web-content-hooks.sh issue-repository)" == team/editor ]] || fail 'override mismatch'
  pass 'fork origin and explicit repository selection'
)

main() {
  local repo
  repo="$(make_repo)"
  (
    cd "$repo"
    unset WEB_CONTENT_DEFAULT_BRANCH
    source scripts/repository.sh
    [[ "$(resolve_default_branch)" == main ]] || fail "local default branch"
    git symbolic-ref --delete refs/remotes/origin/HEAD
    [[ "$(resolve_default_branch)" == main ]] || fail "remote default branch"
    git remote set-url origin "$TMP_ROOT/missing"
    if resolve_default_branch >/dev/null 2>&1; then fail "unknown branch accepted"; fi
    git remote set-url origin "$TMP_ROOT/remote.git"
    git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  )
  repository_checks "$repo"
  commit_msg_checks "$repo"
  pre_push_checks "$repo"
  cleanup_checks "$repo"
  pass 'web-content hook contract checks passed in isolated repositories'
}

main "$@"
