#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"
DRY_RUN="${WEB_CONTENT_RELEASE_CLEANUP_DRY_RUN:-0}"
[[ "${1:-}" == --dry-run ]] && DRY_RUN=1

resolve_default_branch() {
  local branch
  branch="$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  [[ -n "$branch" ]] && { printf '%s\n' "${branch#origin/}"; return; }
  branch="$(git remote show origin 2>/dev/null | awk '/HEAD branch/ {print $NF}' | tail -n 1 || true)"
  printf '%s\n' "${branch:-main}"
}

DEFAULT_BRANCH="${WEB_CONTENT_DEFAULT_BRANCH:-$(resolve_default_branch)}"
is_true() { [[ "${1:-0}" == 1 || "${1:-0}" == true ]]; }

branch_in_use() {
  local branch="$1" line
  [[ "$branch" == "$(git branch --show-current)" ]] && return 0
  while IFS= read -r line; do
    [[ "$line" == "branch refs/heads/$branch" ]] && return 0
  done <<< "$worktrees"
  return 1
}

merged_local() { git merge-base --is-ancestor "$1" "origin/$2"; }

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
      echo "retain unmerged local branch: $branch"; failed=1
    fi
  done < <(git branch --format='%(refname:short)')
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
      echo "retain unmerged remote branch: origin/$branch"; failed=1
    fi
  done < <(git for-each-ref --format='%(refname:short)' refs/remotes/origin | sed 's#^origin/##' | sort)
  return "$failed"
}

[[ -z "$(git status --porcelain=v1)" ]] || { git status --short; echo 'failed: working directory must be clean before release cleanup.' >&2; exit 1; }
git config --get remote.origin.url >/dev/null || { echo 'failed: origin remote is required.' >&2; exit 1; }
echo "release cleanup target default branch: $DEFAULT_BRANCH"
if [[ "$DRY_RUN" != 1 ]]; then
  is_true "${WEB_CONTENT_RELEASE_PUBLISHED:-0}" || { echo 'failed: release publication required' >&2; exit 1; }
  git fetch origin --prune
  git switch "$DEFAULT_BRANCH"
  git pull --ff-only origin "$DEFAULT_BRANCH"
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse "refs/remotes/origin/$DEFAULT_BRANCH")" ]] ||
    { echo 'failed: default branch differs from origin' >&2; exit 1; }
fi
worktrees=$(git worktree list --porcelain)

cleanup_exit=0
cleanup_local_branches || cleanup_exit=$?
cleanup_remote_branches || cleanup_exit=$?
[[ "$DRY_RUN" == 1 ]] || git worktree prune
exit "$cleanup_exit"
