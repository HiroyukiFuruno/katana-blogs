#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"
DRY_RUN="${WEB_CONTENT_RELEASE_CLEANUP_DRY_RUN:-0}"
[[ "${1:-}" == --dry-run ]] && DRY_RUN=1

source "$REPO_ROOT/scripts/repository.sh"
DEFAULT_BRANCH="$(resolve_default_branch)"
is_true() { [[ "${1:-0}" == 1 || "${1:-0}" == true ]]; }

branch_in_use() {
  local branch="$1" line
  [[ "$branch" == "$current_branch" ]] && return 0
  while IFS= read -r line; do
    [[ "$line" == "branch refs/heads/$branch" ]] && return 0
  done <<< "$worktrees"
  return 1
}

merged_local() { git merge-base --is-ancestor "refs/heads/$1" "refs/remotes/origin/$2"; }

cleanup_local_branches() {
  local branch failed=0
  while read -r branch; do
    [[ -z "$branch" || "$branch" == "$DEFAULT_BRANCH" ]] && continue
    if branch_in_use "$branch"; then
      echo "retain branch in use: $branch"; failed=1
    elif merged_local "$branch" "$DEFAULT_BRANCH"; then
      echo "delete merged local branch: $branch"
      [[ "$DRY_RUN" == 1 ]] || git branch -d "$branch" || failed=1
    else
      [[ "$?" == 1 ]] || return 2
      echo "retain unmerged local branch: $branch"; failed=1
    fi
  done <<< "$local_branches"
  return "$failed"
}

cleanup_remote_branches() {
  local branch tip failed=0
  if ! is_true "${WEB_CONTENT_RELEASE_PUBLISHED:-0}" || ! is_true "${WEB_CONTENT_RELEASE_ALLOW_REMOTE_DELETE:-0}"; then
    echo 'remote cleanup disabled: release publication and explicit remote-delete permission are required'
    return 0
  fi
  while read -r branch; do
    [[ -z "$branch" || "$branch" == HEAD || "$branch" == "$DEFAULT_BRANCH" ]] && continue
    if branch_in_use "$branch"; then
      echo "retain remote branch in use: origin/$branch"; failed=1
      continue
    fi
    tip=$(git rev-parse --verify "refs/remotes/origin/$branch") || return 1
    if git merge-base --is-ancestor "$tip" "refs/remotes/origin/$DEFAULT_BRANCH"; then
      echo "delete merged remote branch: origin/$branch"
      [[ "$DRY_RUN" == 1 ]] || git push --force-with-lease="refs/heads/$branch:$tip" origin ":refs/heads/$branch" || failed=1
    else
      [[ "$?" == 1 ]] || return 2
      echo "retain unmerged remote branch: origin/$branch"; failed=1
    fi
  done <<< "$remote_branches"
  return "$failed"
}

status=$(git status --porcelain=v1)
[[ -z "$status" ]] || { git status --short; echo 'failed: working directory must be clean before release cleanup.' >&2; exit 1; }
git config --get remote.origin.url >/dev/null || { echo 'failed: origin remote is required.' >&2; exit 1; }
echo "release cleanup target default branch: $DEFAULT_BRANCH"
if [[ "$DRY_RUN" != 1 ]]; then
  is_true "${WEB_CONTENT_RELEASE_PUBLISHED:-0}" || { echo 'failed: release publication required' >&2; exit 1; }
  git fetch origin --prune
  git switch "$DEFAULT_BRANCH"
  git pull --ff-only origin "$DEFAULT_BRANCH"
  local_head=$(git rev-parse --verify HEAD)
  origin_head=$(git rev-parse --verify "refs/remotes/origin/$DEFAULT_BRANCH")
  [[ "$local_head" == "$origin_head" ]] ||
    { echo 'failed: default branch differs from origin' >&2; exit 1; }
fi
current_branch=$(git branch --show-current)
worktrees=$(git worktree list --porcelain)
git rev-parse --verify "refs/remotes/origin/$DEFAULT_BRANCH^{commit}" >/dev/null
local_branches=$(git for-each-ref --format='%(refname:lstrip=2)' refs/heads/)
remote_branches=$(git for-each-ref --format='%(refname:lstrip=3)' refs/remotes/origin/)

cleanup_exit=0
cleanup_local_branches || cleanup_exit=$?
cleanup_remote_branches || cleanup_exit=$?
[[ "$DRY_RUN" == 1 ]] || git worktree prune
exit "$cleanup_exit"
