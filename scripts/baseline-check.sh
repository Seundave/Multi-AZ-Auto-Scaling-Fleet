#!/usr/bin/env bash
# Phase 1 in one command: load balancer, terraform validate + plan, Blue health, instances per zone.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"
cd "$REPO_DIR"

echo "== load balancer address and health"
preflight
echo "$ALB_URL"
echo "== terraform validate"
tf validate
echo "== terraform plan (two-minute lock timeout)"
tf plan -lock-timeout=120s
BLUE=$(tg_arn "$TG_BLUE_NAME") || die "Blue target group not found"
echo "== Blue target health"
target_table "$BLUE"
echo "== instances by Availability Zone"
aws autoscaling describe-auto-scaling-groups \
  --query 'AutoScalingGroups[].Instances[].[InstanceId,AvailabilityZone,LifecycleState,HealthStatus]' --output table
