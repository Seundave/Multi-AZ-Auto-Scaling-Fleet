#!/usr/bin/env bash
# Usage: ALARM=<alarm name> CONFIRM=yes ./scripts/simulate-failure.sh alarm-notification
# Forces the alarm into ALARM, waits 90 s, prints the action history (account numbers masked).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib-probe.sh"

[[ "${1:-}" == "alarm-notification" ]] || die "usage: ALARM=name CONFIRM=yes simulate-failure.sh alarm-notification"
[[ "${CONFIRM:-}" == "yes" ]] || die "set CONFIRM=yes to run this test"
[[ -n "${ALARM:-}" ]] || die "set ALARM to the alarm name"
trap 'stop_probe; rm -f "${PROBE_FILE:-}"' EXIT

n=$(aws cloudwatch describe-alarms --alarm-names "$ALARM" --query 'MetricAlarms | length(@)' --output text)
[[ "$n" == "1" ]] || die "alarm $ALARM does not exist"

preflight
start_probe "$ALB_URL"
aws cloudwatch set-alarm-state --alarm-name "$ALARM" --state-value ALARM --state-reason "scripted-notification-test"
echo "alarm forced into ALARM; waiting 90 seconds for the SNS action"
sleep 90
aws cloudwatch describe-alarm-history --alarm-name "$ALARM" --history-item-type Action --max-records 3 \
  --query 'AlarmHistoryItems[].{Time:Timestamp,HistorySummary:HistorySummary}' --output json | mask
aws cloudwatch set-alarm-state --alarm-name "$ALARM" --state-value OK --state-reason "scripted-test-finished"
stop_probe
probe_stats
echo "requests=$PS_REQ availability=$PS_AVAIL non200=$PS_BAD"
