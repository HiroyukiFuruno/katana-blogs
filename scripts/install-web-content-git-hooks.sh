#!/usr/bin/env bash
set -euo pipefail

git config core.hooksPath .githooks
chmod +x .githooks/commit-msg .githooks/pre-push

if [[ -d ".githooks/repository-hooks" ]]; then
  find .githooks/repository-hooks -type f -exec chmod +x {} \;
fi

echo "web-content hook path configured: core.hooksPath=.githooks"
