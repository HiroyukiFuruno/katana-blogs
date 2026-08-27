#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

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

DRY_RUN="${WEB_CONTENT_RELEASE_CLEANUP_DRY_RUN:-0}"

if [[ "${1:-}" == "--dry-run" ]]; then
  DRY_RUN=1
fi

DEFAULT_BRANCH="${WEB_CONTENT_DEFAULT_BRANCH:-$(resolve_default_branch)}"

is_branch_in_use() {
  local branch_name="$1"
  [[ -z "$branch_name" ]] && return 1

  if [[ "$branch_name" == "$(git branch --show-current)" ]]; then
    return 0
  fi

  while IFS= read -r line; do
    if [[ "$line" == branch\ refs/heads/"$branch_name" ]]; then
      return 0
    fi
  done < <(git worktree list --porcelain)

  return 1
}

is_merged_to_default() {
  local branch_name="$1"
  local default_branch="$2"
  if ! git rev-parse --verify "origin/${default_branch}" >/dev/null 2>&1; then
    return 1
  fi
  git merge-base --is-ancestor "$branch_name" "origin/${default_branch}"
}

cleanup_local_branches() {
  local default_branch="$1"
  local cleanup_failed=0

  while IFS= read -r branch; do
    [[ -z "$branch" ]] && continue
    [[ "$branch" == "$default_branch" ]] && continue

    if is_branch_in_use "$branch"; then
      echo "retain branch in use: ${branch}"
      cleanup_failed=1
      continue
    fi

    if is_merged_to_default "$branch" "$default_branch"; then
      echo "delete merged local branch: ${branch}"
      if [[ "$DRY_RUN" == "1" ]]; then
        continue
      fi
      if ! git branch -d "$branch"; then
        cleanup_failed=1
      fi
    else
      echo "retain unmerged local branch: ${branch}"
      cleanup_failed=1
    fi
  done < <(git branch --format="%(refname:short)")

  return "$cleanup_failed"
}

is_remote_merged_to_default() {
  local branch_name="$1"
  local default_branch="$2"

  git branch -r --merged "origin/${default_branch}" |
    sed -e 's#^  origin/##' |
    while IFS= read -r merged_branch; do
      if [[ "$merged_branch" == "$branch_name" ]]; then
        return 0
      fi
    done

  return 1
}

cleanup_remote_branches() {
  local default_branch="$1"
  local cleanup_failed=0

  if ! git rev-parse --verify "origin/${default_branch}" >/dev/null 2>&1; then
    echo "skip remote cleanup: remote default branch not found: origin/${default_branch}" >&2
    return 0
  fi

  while IFS= read -r branch; do
    [[ -z "$branch" || "$branch" == "origin" ]] && continue
    [[ "$branch" == "HEAD" || "$branch" == "$default_branch" ]] && continue

    if is_remote_merged_to_default "$branch" "$default_branch"; then
      echo "delete merged remote branch: origin/${branch}"
      if [[ "$DRY_RUN" == "1" ]]; then
        continue
      fi
      if ! git push origin --delete "$branch"; then
        cleanup_failed=1
      fi
    else
      echo "retain unmerged remote branch: origin/${branch}"
      cleanup_failed=1
    fi
  done < <(git for-each-ref --format='%(refname:short)' refs/remotes/origin | sed 's#^origin/##' | sort)

  return "$cleanup_failed"
}

cleanup_worktrees() {
  local default_branch="$1"
  local cleanup_failed=0
  local path=""
  local branch=""

  while IFS= read -r line; do
    if [[ "$line" == worktree\ * ]]; then
      path="${line#worktree }"
    elif [[ "$line" == branch\ refs/heads/* ]]; then
      branch="${line#branch refs/heads/}"
      if [[ -z "$branch" || "$branch" == "$default_branch" ]]; then
        continue
      fi
      local should_remove=0
      if is_merged_to_default "$branch" "$default_branch"; then
        should_remove=1
      fi

      if [[ "$path" == "$REPO_ROOT" ]]; then
        continue
      fi

      if [[ "$should_remove" == "1" ]] && ! is_branch_in_use "$branch"; then
        echo "remove merged linked worktree: ${path}"
        if [[ "$DRY_RUN" != "1" ]]; then
          if ! git worktree remove --force "$path"; then
            cleanup_failed=1
          fi
        fi
      elif [[ "$should_remove" == "1" ]]; then
        echo "retain linked worktree in use: ${path}"
        cleanup_failed=1
      else
        echo "retain linked unmerged worktree: ${path}"
        cleanup_failed=1
      fi
    elif [[ "$line" == worktree\ * ]]; then
      :
    fi
  done < <(git worktree list --porcelain)

  return "$cleanup_failed"
}

if [[ -n "$(git status --porcelain=v1)" ]]; then
  git status --short
  echo "failed: working directory must be clean before release cleanup." >&2
  exit 1
fi

if ! git config --get remote.origin.url >/dev/null; then
  echo "failed: origin remote is required." >&2
  exit 1
fi

default_branch="${DEFAULT_BRANCH}"
echo "release cleanup target default branch: ${default_branch}"

git fetch --all --prune
git switch "$default_branch"
git pull --ff-only "origin" "$default_branch"

cleanup_exit=0
cleanup_worktrees "$default_branch" || cleanup_exit=$?
cleanup_local_branches "$default_branch" || cleanup_exit=$?
cleanup_remote_branches "$default_branch" || cleanup_exit=$?

if [[ "$DRY_RUN" == "0" ]]; then
  git worktree prune
fi

exit "$cleanup_exit"
