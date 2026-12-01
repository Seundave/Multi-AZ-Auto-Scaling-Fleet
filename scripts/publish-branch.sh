#!/usr/bin/env bash
# Commits the three Terraform files on the work branch and pushes the branch (never main).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"
cd "$REPO_DIR"
BRANCH="blue-green-deployment"
[[ "$(git branch --show-current)" == "$BRANCH" ]] || die "you are not on $BRANCH"
echo "== changed files"; git status --short
git add variables.tf alb.tf cloudwatch_alarms.tf
if git diff --cached --quiet; then echo "nothing new to commit"; else
  git commit -q -m "Add blue-green traffic shifting with Green validation rule and Green alarm"
  echo "committed on $BRANCH"
fi
git push -u origin "$BRANCH"
