#!/usr/bin/env bash
# Shows both unhealthy-target alarms as AWS stores them and checks that metric and dimension names match.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"
OUT=$(aws cloudwatch describe-alarms --alarm-name-prefix multi-az-fleet-unhealthy \
  --query 'MetricAlarms[].{alarm:AlarmName,metric:MetricName,dims:Dimensions[].Name}' --output json)
echo "$OUT"
printf '%s' "$OUT" | python3 -c '
import json, sys
a = json.load(sys.stdin)
ok = len(a) >= 2 and all(x["metric"] == "UnHealthyHostCount" and sorted(x["dims"]) == ["LoadBalancer", "TargetGroup"] for x in a)
print("RESULT: both alarms use UnHealthyHostCount with LoadBalancer and TargetGroup" if ok else "RESULT: MISMATCH - one alarm would stay silent")
sys.exit(0 if ok else 1)'
