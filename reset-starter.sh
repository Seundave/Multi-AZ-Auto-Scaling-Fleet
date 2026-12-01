#!/usr/bin/env bash
# Usage (from the starter folder):
#   bash reset-starter.sh init    one time only: commit the helper files to main (CI does not run on main)
#   bash reset-starter.sh check   read-only check that everything matches the starting point
#   bash reset-starter.sh         full reset: code, GitHub branch and AWS back to the starting point
# Set YES=1 to skip the questions.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
REPO_DIR="$(pwd)"
BRANCH="blue-green-deployment"
export AWS_DEFAULT_REGION="eu-north-1" AWS_PAGER=""
MODE="${1:-reset}"
ALB_NAME="multi-az-app-alb"; TG_BLUE="multi-az-app-tg"; TG_GREEN="multi-az-app-tg-green"
GREEN_ALARM="multi-az-fleet-unhealthy-targets-green"
FAILS=0

say()  { printf '\n== %s\n' "$*"; }
pass() { printf '  ok    %s\n' "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; FAILS=$((FAILS + 1)); }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
ask()  { [[ "${YES:-0}" == "1" ]] && return 0; local a; read -r -p "$1 [y/N] " a; [[ "$a" == y* || "$a" == Y* ]]; }
tfm()  { ( set -o pipefail; terraform "$@" 2>&1 | python3 "$REPO_DIR/scripts/mask.py" ); }
q()    { aws "$@" 2>/dev/null; }
# qe: like aws but never hides a real error (AccessDenied, wrong region...). Returns 99 on error.
qe()   { local o; o=$(aws "$@" 2>&1) || { printf 'AWS error: %s\n' "$o" >&2; return 99; }; printf '%s\n' "$o"; }
# tg_find NAME: prints the ARN and returns 0 if it exists, returns 1 if it truly does not exist,
# returns 2 (and prints the AWS message) for any other error, so errors can never look like "absent".
tg_find() {
  local o
  o=$(aws elbv2 describe-target-groups --names "$1" --query 'TargetGroups[0].TargetGroupArn' --output text 2>&1)
  if [[ "$o" == arn:* ]]; then echo "$o"; return 0
  elif [[ "$o" == *TargetGroupNotFound* ]]; then return 1
  else printf 'AWS error while looking up %s: %s\n' "$1" "$o" >&2; return 2; fi
}

need_tools() {
  local t
  for t in git aws terraform python3 curl docker; do
    command -v "$t" >/dev/null 2>&1 || die "$t is not installed or not on PATH"
  done
}

helper_files_on_main() { git cat-file -e origin/main:scripts/traffic-shift.sh 2>/dev/null; }

# ------------------------------------------------------------------ init
do_init() {
  say "init: put the helper files on main"
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "this folder is not a Git repository"
  git fetch origin --prune || die "cannot reach GitHub"
  [[ "$(git branch --show-current)" == "main" ]] || die "switch to main first: git checkout main"
  git merge --ff-only origin/main >/dev/null 2>&1 || die "local main is not in line with origin/main"
  chmod +x scripts/*.sh scripts/mask.py tests/validate.sh reset-starter.sh
  if grep -nE '^[[:space:]]*-?[[:space:]]*(branches:.*main|-[[:space:]]*main|-[[:space:]]*"main")' .github/workflows/*.yml; then
    die "a workflow would run on main: fix it before pushing"
  fi
  grep -q 'blue-green-deployment' .github/workflows/terraform-validate.yml || die "terraform-validate.yml must name the work branch"
  email="$(git config user.email || true)"
  [[ "$email" == *@users.noreply.github.com ]] || die "git user.email is '$email'. Use your GitHub no-reply address: git config user.email <id>+<name>@users.noreply.github.com"
  git add reset-starter.sh scripts tests .github
  git update-index --chmod=+x scripts/*.sh scripts/mask.py tests/validate.sh reset-starter.sh 2>/dev/null || true
  if git diff --cached --quiet; then pass "helper files already committed"; else
    git commit -q -m "Add recording helper scripts and branch-only workflows" && pass "committed on main"
  fi
  if ask "Push main to GitHub now? (no workflow runs: workflows only fire on $BRANCH)"; then
    git push origin main && pass "pushed" || fail "push rejected: refresh your GitHub token with the 'workflow' permission (or use SSH), then run: git push origin main"
  fi
}

# ------------------------------------------------------------------ git reset
reset_git() {
  say "Step 1: Git back to main"
  git fetch origin --prune || die "cannot reach GitHub"
  helper_files_on_main || die "helper files are not on origin/main yet: run 'bash reset-starter.sh init' first"
  if [[ -n "$(git rev-list origin/main..main 2>/dev/null)" ]]; then
    ask "Local main has commits that are not on GitHub. Discard them?" || die "stopped"
  fi
  ask "Discard every local change and return to the exact state of origin/main?" || die "stopped"
  git checkout -q -f main && git reset -q --hard origin/main && pass "on main, identical to origin/main"
  if git show-ref --verify --quiet "refs/heads/$BRANCH"; then git branch -q -D "$BRANCH" && pass "local branch $BRANCH deleted"; fi
  if git ls-remote --exit-code --heads origin "$BRANCH" >/dev/null 2>&1; then
    if ask "Delete the remote branch $BRANCH on GitHub (this also closes its pull request)?"; then
      git push -q origin --delete "$BRANCH" && pass "remote branch deleted" || fail "could not delete the remote branch"
    fi
  fi
  rm -f variables.tf; rm -rf results
  git remote prune origin >/dev/null 2>&1 || true
  if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    ids=$(gh run list --branch "$BRANCH" --limit 50 --json databaseId --jq '.[].databaseId' 2>/dev/null || true)
    if [[ -n "$ids" ]] && ask "Delete old workflow runs of $BRANCH from the Actions tab?"; then
      for id in $ids; do gh run delete "$id" >/dev/null 2>&1 || true; done
      pass "old workflow runs deleted"
    fi
  fi
}

# ------------------------------------------------------------------ AWS reset
reset_aws() {
  say "Step 2: AWS back to the starting point (only the project additions are removed)"
  q sts get-caller-identity >/dev/null || die "AWS credentials do not work in this terminal"
  [[ -f lambda-deployment.zip ]] || die "lambda-deployment.zip is missing from this folder (it is not in Git); copy it back first"
  local blue lb listener current rules rule green rc
  blue=$(q elbv2 describe-target-groups --names "$TG_BLUE" --query 'TargetGroups[0].TargetGroupArn' --output text) || die "Blue target group $TG_BLUE not found: the base fleet is missing"
  lb=$(q elbv2 describe-load-balancers --names "$ALB_NAME" --query 'LoadBalancers[0].LoadBalancerArn' --output text) || die "load balancer not found"
  listener=$(q elbv2 describe-listeners --load-balancer-arn "$lb" --query 'Listeners[?Port==`80`].ListenerArn | [0]' --output text)
  [[ "$listener" == arn:* ]] || die "port 80 listener not found"

  current=$(q elbv2 describe-listeners --listener-arns "$listener" --query 'Listeners[0].DefaultActions[0].TargetGroupArn' --output text)
  if [[ "$current" != "$blue" ]]; then
    q elbv2 modify-listener --listener-arn "$listener" --default-actions "Type=forward,TargetGroupArn=$blue" >/dev/null && pass "listener moved back to Blue" || fail "could not move the listener to Blue"
    sleep 15
  else pass "listener already points to Blue"; fi

  rules=$(qe elbv2 describe-rules --listener-arn "$listener" --query "Rules[?Priority=='10'].RuleArn" --output text) || die "cannot read listener rules"
  for rule in $rules; do
    qe elbv2 delete-rule --rule-arn "$rule" >/dev/null && pass "listener rule (priority 10) deleted" || fail "could not delete the listener rule"
  done

  green=$(tg_find "$TG_GREEN"); rc=$?
  if [[ $rc -eq 2 ]]; then die "cannot look up the Green target group (see the AWS error above). Fix the permission or region first"; fi
  if [[ $rc -eq 0 ]]; then
    ids=$(qe elbv2 describe-target-health --target-group-arn "$green" --query 'TargetHealthDescriptions[].Target.Id' --output text) || die "cannot read Green targets"
    if [[ -n "$ids" ]]; then
      targets=(); for id in $ids; do targets+=("Id=$id,Port=8080"); done
      qe elbv2 deregister-targets --target-group-arn "$green" --targets "${targets[@]}" >/dev/null && pass "Green targets deregistered" || fail "could not deregister Green targets"
    fi
    deleted=0
    for _ in 1 2 3 4 5 6; do
      if qe elbv2 delete-target-group --target-group-arn "$green" >/dev/null 2>&1; then deleted=1; break; fi
      sleep 10
    done
    if [[ $deleted == 1 ]]; then pass "Green target group deleted"; else fail "Green target group could not be deleted:"; aws elbv2 delete-target-group --target-group-arn "$green" 2>&1 | sed 's/^/          /'; fi
  else pass "no Green target group present"; fi

  q cloudwatch delete-alarms --alarm-names "$GREEN_ALARM" >/dev/null && pass "Green alarm absent/deleted"

  say "Step 3: Terraform state (forget the removed project resources)"
  tfm init -input=false -no-color >/dev/null || die "terraform init failed"
  listed=$(tfm state list) || die "cannot read Terraform state"
  for addr in aws_lb_target_group.app_tg_green aws_lb_listener_rule.green_validation aws_cloudwatch_metric_alarm.unhealthy_targets_green; do
    if grep -qx "$addr" <<<"$listed"; then
      tfm state rm -lock-timeout=120s "$addr" >/dev/null && pass "removed from state: $addr" || fail "state rm failed: $addr"
    fi
  done
}

# ------------------------------------------------------------------ verification
verify() {
  say "Verification (nothing is changed here)"
  git fetch -q origin --prune 2>/dev/null
  [[ "$(git branch --show-current)" == "main" ]] && pass "on main" || fail "not on main"
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main 2>/dev/null)" ]] && pass "HEAD equals origin/main" || fail "HEAD differs from origin/main"
  [[ -z "$(git status --porcelain)" ]] && pass "working tree clean" || { fail "uncommitted or untracked files:"; git status --short | sed 's/^/          /'; }
  [[ ! -e variables.tf && ! -d results ]] && pass "no variables.tf or results/" || fail "variables.tf or results/ still present"
  grep -qi green alb.tf cloudwatch_alarms.tf && fail "alb.tf or cloudwatch_alarms.tf mention green" || pass "alb.tf and cloudwatch_alarms.tf are baseline"
  if git show-ref --verify --quiet "refs/heads/$BRANCH" || git ls-remote --exit-code --heads origin "$BRANCH" >/dev/null 2>&1; then fail "branch $BRANCH still exists"; else pass "branch $BRANCH is gone (local and GitHub)"; fi
  email="$(git config user.email || true)"
  [[ "$email" == *@users.noreply.github.com ]] && pass "commit e-mail is a GitHub no-reply address" || fail "git user.email is not a GitHub no-reply address"
  [[ -f lambda-deployment.zip ]] && pass "lambda-deployment.zip present" || fail "lambda-deployment.zip missing"
  docker image inspect grafana/k6 >/dev/null 2>&1 && pass "docker image grafana/k6 present" || fail "run: docker pull grafana/k6"

  local blue lb listener current url code states azs rc r10
  blue=$(q elbv2 describe-target-groups --names "$TG_BLUE" --query 'TargetGroups[0].TargetGroupArn' --output text) || { fail "Blue target group missing"; return; }
  tg_find "$TG_GREEN" >/dev/null; rc=$?
  if [[ $rc -eq 0 ]]; then fail "Green target group multi-az-app-tg-green STILL EXISTS"
  elif [[ $rc -eq 1 ]]; then pass "no Green target group"
  else fail "could not check for the Green target group (AWS error shown above)"; fi
  lb=$(q elbv2 describe-load-balancers --names "$ALB_NAME" --query 'LoadBalancers[0].LoadBalancerArn' --output text)
  listener=$(q elbv2 describe-listeners --load-balancer-arn "$lb" --query 'Listeners[?Port==`80`].ListenerArn | [0]' --output text)
  current=$(q elbv2 describe-listeners --listener-arns "$listener" --query 'Listeners[0].DefaultActions[0].TargetGroupArn' --output text)
  [[ "$current" == "$blue" ]] && pass "listener forwards to Blue" || fail "listener does not forward to Blue"
  r10=$(qe elbv2 describe-rules --listener-arn "$listener" --query "Rules[?Priority=='10'].RuleArn" --output text) && { [[ -z "$r10" ]] && pass "no extra listener rule" || fail "listener rule priority 10 exists"; } || fail "could not read listener rules"
  n=$(q cloudwatch describe-alarms --alarm-names "$GREEN_ALARM" --query 'MetricAlarms | length(@)' --output text)
  [[ "$n" == "0" ]] && pass "no Green alarm" || fail "Green alarm exists"
  url="http://$(q elbv2 describe-load-balancers --names "$ALB_NAME" --query 'LoadBalancers[0].DNSName' --output text)"
  code=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "$url/health")
  [[ "$code" == "200" ]] && pass "load balancer /health answers 200" || fail "load balancer /health answered '$code'"
  states=$(q elbv2 describe-target-health --target-group-arn "$blue" --query 'TargetHealthDescriptions[].TargetHealth.State' --output text)
  [[ "$states" =~ ^healthy[[:space:]]+healthy$ ]] && pass "two healthy Blue targets" || fail "Blue targets are: $states"
  azs=$(q autoscaling describe-auto-scaling-groups --query 'AutoScalingGroups[].Instances[?LifecycleState==`InService` && HealthStatus==`Healthy`].AvailabilityZone[]' --output text | tr '\t' '\n' | sort -u | wc -l | tr -d ' ')
  [[ "$azs" == "2" ]] && pass "InService and Healthy instances in two Availability Zones" || fail "healthy instances span $azs Availability Zone(s)"
  st=$(q cloudwatch describe-alarms --alarm-names multi-az-fleet-unhealthy-targets --query 'MetricAlarms[0].StateValue' --output text)
  if [[ "$st" == "OK" ]]; then
    out=$(aws cloudwatch set-alarm-state --alarm-name multi-az-fleet-unhealthy-targets --state-value OK --state-reason permission-test 2>&1 | python3 "$REPO_DIR/scripts/mask.py")
    [[ -z "$out" ]] && pass "IAM permission test (SetAlarmState) printed nothing" || fail "SetAlarmState is not allowed: add cloudwatch:SetAlarmState in the IAM console first"
  else fail "alarm multi-az-fleet-unhealthy-targets is '$st', expected OK"; fi

  if [[ "${FAST:-0}" != "1" ]]; then
    tfm init -input=false -no-color >/dev/null
    tfm plan -detailed-exitcode -input=false -lock-timeout=120s >/tmp/reset-plan.log
    rc=$?
    if [[ $rc -eq 0 ]]; then pass "terraform plan: No changes"; else fail "terraform plan is not clean (exit $rc); last lines:"; tail -15 /tmp/reset-plan.log | sed 's/^/          /'; fi
  fi
}

finish() {
  echo
  if [[ $FAILS -eq 0 ]]; then echo "READY"; else echo "NOT READY: $FAILS problem(s) above"; exit 1; fi
}

case "$MODE" in
  init)  need_tools; do_init; finish ;;
  check) need_tools; verify; finish ;;
  reset) need_tools; reset_git; reset_aws; verify; finish ;;
  *) die "usage: bash reset-starter.sh [init|check|reset]" ;;
esac
