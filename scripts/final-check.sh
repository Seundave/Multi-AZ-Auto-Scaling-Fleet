#!/usr/bin/env bash
# End-state check: terraform plan must be clean and both instances healthy, one per Availability Zone.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"
echo "== terraform plan"
tf plan -lock-timeout=120s
echo "== instances by Availability Zone"
aws autoscaling describe-auto-scaling-groups \
  --query 'AutoScalingGroups[].Instances[].[InstanceId,AvailabilityZone,LifecycleState,HealthStatus]' --output table
