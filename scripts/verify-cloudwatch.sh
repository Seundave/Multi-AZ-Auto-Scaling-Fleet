#!/usr/bin/env bash
# Server-side latency and error counts for the last hour (no client network path involved).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"

LB=$(aws elbv2 describe-load-balancers --names "$ALB_NAME" --query 'LoadBalancers[0].LoadBalancerArn' --output text | sed 's#.*:loadbalancer/##')
START=$(python3 -c "import datetime as d;print((d.datetime.now(d.timezone.utc)-d.timedelta(minutes=60)).strftime('%Y-%m-%dT%H:%M:%SZ'))")
END=$(python3 -c "import datetime as d;print(d.datetime.now(d.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'))")

echo "== TargetResponseTime p95 (seconds)"
aws cloudwatch get-metric-statistics --namespace AWS/ApplicationELB --metric-name TargetResponseTime \
  --dimensions Name=LoadBalancer,Value="$LB" --start-time "$START" --end-time "$END" --period 300 \
  --extended-statistics p95 --query 'sort_by(Datapoints,&Timestamp)[].[Timestamp,ExtendedStatistics.p95]' --output table
for m in HTTPCode_Target_5XX_Count HTTPCode_ELB_5XX_Count RequestCount; do
  echo "== $m"
  aws cloudwatch get-metric-statistics --namespace AWS/ApplicationELB --metric-name "$m" \
    --dimensions Name=LoadBalancer,Value="$LB" --start-time "$START" --end-time "$END" --period 300 \
    --statistics Sum --query 'sort_by(Datapoints,&Timestamp)[].[Timestamp,Sum]' --output table
done
