#!/usr/bin/env bash
# Shared helpers, sourced by the other scripts. Not run directly.
REGION="${AWS_REGION:-eu-north-1}"
export AWS_DEFAULT_REGION="$REGION"
export AWS_PAGER=""
ALB_NAME="multi-az-app-alb"
TG_BLUE_NAME="multi-az-app-tg"
TG_GREEN_NAME="multi-az-app-tg-green"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
MASK="$SCRIPT_DIR/mask.py"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
mask() { python3 "$MASK"; }

# Run terraform inside the repo; output has account numbers masked.
tf() { ( set -o pipefail; cd "$REPO_DIR" && terraform "$@" 2>&1 | mask ); }

lookup_alb_url() {
  local dns
  dns=$(aws elbv2 describe-load-balancers --names "$ALB_NAME" \
    --query 'LoadBalancers[0].DNSName' --output text 2>/dev/null) || return 1
  [[ -n "$dns" && "$dns" != "None" ]] || return 1
  echo "http://$dns"
}

tg_arn() {
  local out
  out=$(aws elbv2 describe-target-groups --names "$1" \
    --query 'TargetGroups[0].TargetGroupArn' --output text 2>/dev/null) || return 1
  [[ "$out" == arn:* ]] || return 1
  echo "$out"
}

# Prints AWS's real error if a target group lookup failed for a reason other than "not found"
# (for example a missing IAM permission), so the cause is never hidden.
tg_diag() {
  local e
  e=$(aws elbv2 describe-target-groups --names "$1" 2>&1 >/dev/null) || true
  if [[ -n "$e" && "$e" != *TargetGroupNotFound* ]]; then printf 'AWS said: %s\n' "$e" >&2; fi
}

http_code() { curl -s -o /dev/null -m 5 -w '%{http_code}' "$@" 2>/dev/null || true; }

# Sets ALB_URL (looked up, never typed) and checks the load balancer answers 200.
preflight() {
  ALB_URL="${ALB_URL:-$(lookup_alb_url)}" || die "cannot look up the load balancer $ALB_NAME"
  [[ "$ALB_URL" == http://multi-az-app-alb-* ]] || die "ALB_URL is '$ALB_URL' but must start with http://multi-az-app-alb-"
  local code
  code=$(http_code "$ALB_URL/health")
  [[ "$code" == "200" ]] || die "load balancer /health returned '$code', expected 200"
  export ALB_URL
  echo "preflight ok: load balancer answers 200"
}

# require_stable URL COUNT [HEADER] -> succeeds after COUNT consecutive 200 answers
require_stable() {
  local url="$1" need="$2" header="${3:-}" ok=0 tries=0 code
  while (( ok < need && tries < 90 )); do
    tries=$((tries + 1))
    if [[ -n "$header" ]]; then code=$(http_code -H "$header" "$url"); else code=$(http_code "$url"); fi
    if [[ "$code" == "200" ]]; then ok=$((ok + 1)); else ok=0; fi
    sleep 1
  done
  (( ok >= need )) || return 1
}

blue_healthy_ids() {
  aws elbv2 describe-target-health --target-group-arn "$1" \
    --query "TargetHealthDescriptions[?TargetHealth.State=='healthy'].Target.Id" --output text
}

registered_ids() {
  aws elbv2 describe-target-health --target-group-arn "$1" \
    --query 'TargetHealthDescriptions[].Target.Id' --output text
}

green_attached() {
  local n
  n=$(aws elbv2 describe-target-groups --target-group-arns "$1" \
    --query 'TargetGroups[0].LoadBalancerArns | length(@)' --output text 2>/dev/null) || return 1
  [[ "$n" =~ ^[0-9]+$ && "$n" -gt 0 ]]
}

register_ids() {  # register_ids TG_ARN id...
  local arn="$1"; shift
  local targets=() id
  for id in "$@"; do targets+=("Id=$id,Port=8080"); done
  aws elbv2 register-targets --target-group-arn "$arn" --targets "${targets[@]}"
}

target_table() {
  aws elbv2 describe-target-health --target-group-arn "$1" \
    --query 'TargetHealthDescriptions[].{Id:Target.Id,Port:Target.Port,State:TargetHealth.State}' --output table
}

# Polls every 10 s for up to 4 minutes. Stops at once if targets are 'unused'.
wait_green_healthy() {
  local arn="$1" waited=0 states
  while (( waited <= 240 )); do
    states=$(aws elbv2 describe-target-health --target-group-arn "$arn" \
      --query 'TargetHealthDescriptions[].TargetHealth.State' --output text)
    if [[ -z "$states" ]]; then die "no targets registered in Green"; fi
    if [[ "$states" == *unused* ]]; then
      die "Green targets are unused: Green is not attached to the load balancer. Apply the green_validation listener rule, then run ./scripts/register-green.sh"
    fi
    if [[ "$states" != *initial* && "$states" != *unhealthy* && "$states" != *draining* && "$states" != *unavailable* ]]; then
      echo "Green targets healthy: $states"; return 0
    fi
    echo "waiting for Green health (${waited}s): $states"
    sleep 10; waited=$((waited + 10))
  done
  die "Green did not become healthy within 4 minutes"
}
