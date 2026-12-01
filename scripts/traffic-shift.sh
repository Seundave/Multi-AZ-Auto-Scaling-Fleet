#!/usr/bin/env bash
# Usage: ./scripts/traffic-shift.sh green|blue
# green: register + validate Green, then move the listener. Rolls back to Blue if anything fails.
# blue:  move the listener back; with DEREGISTER_GREEN=1 remove Green's targets afterwards.
# Optional: TF_TARGET (default aws_lb_listener.http) limits Terraform to the listener.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"

TARGET="${1:-}"
[[ "$TARGET" == "green" || "$TARGET" == "blue" ]] || die "usage: traffic-shift.sh green|blue"
TF_TARGET="${TF_TARGET:-aws_lb_listener.http}"

preflight
BLUE=$(tg_arn "$TG_BLUE_NAME") || die "Blue target group not found"
GREEN=$(tg_arn "$TG_GREEN_NAME") || { tg_diag "$TG_GREEN_NAME"; die "Green target group not found: apply the Terraform change first (terraform apply creates it)"; }
LOG=$(mktemp /tmp/traffic-shift.XXXXXX)
SHIFTED=0

on_exit() {
  local rc=$?
  if (( rc != 0 && SHIFTED == 1 )); then
    echo "FAILED after the shift: rolling back to Blue automatically"
    tf apply -input=false -auto-approve -lock-timeout=120s -var "active_target_group=blue" -target="$TF_TARGET" >/dev/null || true
  fi
  rm -f "$LOG"
}
trap on_exit EXIT

shift_listener() {  # shift_listener green|blue
  local start=$SECONDS
  SHIFTED=1
  if ! tf apply -input=false -auto-approve -lock-timeout=120s -var "active_target_group=$1" -target="$TF_TARGET" > "$LOG"; then
    cat "$LOG"; die "terraform apply failed"
  fi
  grep -E 'Apply complete' "$LOG" || true
  echo "Shift to $1 took $((SECONDS - start))s"
}

if [[ "$TARGET" == "green" ]]; then
  green_attached "$GREEN" || die "Green targets are unused: Green is not attached to the load balancer. Apply the green_validation listener rule first"
  ids=$(blue_healthy_ids "$BLUE")
  [[ -n "$ids" ]] || die "no healthy Blue targets found"
  # shellcheck disable=SC2086
  register_ids "$GREEN" $ids
  wait_green_healthy "$GREEN"
  require_stable "$ALB_URL/health" 5 "X-Environment: green" || die "Green did not answer 200 five times in a row through the load balancer"
  echo "Green validated through the load balancer (header X-Environment: green)"
  shift_listener green
  require_stable "$ALB_URL/health" 5 || die "load balancer not stable after the shift"
  SHIFTED=0
  echo "[green-live] stable: five consecutive 200 answers"
else
  shift_listener blue
  require_stable "$ALB_URL/health" 5 || die "load balancer not stable after rollback"
  SHIFTED=0
  echo "[blue-live] stable: five consecutive 200 answers"
  if [[ "${DEREGISTER_GREEN:-0}" == "1" ]]; then
    sleep 20   # the load balancer needs a moment to apply the listener change
    ids=$(registered_ids "$GREEN")
    if [[ -n "$ids" ]]; then
      targets=(); for id in $ids; do targets+=("Id=$id,Port=8080"); done
      aws elbv2 deregister-targets --target-group-arn "$GREEN" --targets "${targets[@]}"
      echo "Green targets removed after Blue was verified"
    fi
  fi
fi
