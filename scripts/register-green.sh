#!/usr/bin/env bash
# Registers the fleet instances in the Green target group so health checks finish early.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"

preflight
BLUE=$(tg_arn "$TG_BLUE_NAME") || die "Blue target group $TG_BLUE_NAME not found"
GREEN=$(tg_arn "$TG_GREEN_NAME") || { tg_diag "$TG_GREEN_NAME"; die "Green target group $TG_GREEN_NAME not found: apply the Terraform change first (terraform apply creates it)"; }
green_attached "$GREEN" || die "Green is not attached to a load balancer yet: apply the green_validation listener rule first"

ids=$(blue_healthy_ids "$BLUE")
[[ -n "$ids" ]] || die "no healthy Blue targets to copy into Green"
# shellcheck disable=SC2086
register_ids "$GREEN" $ids
echo "registered in Green: $ids"
target_table "$GREEN"
