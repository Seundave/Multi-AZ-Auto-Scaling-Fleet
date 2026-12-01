#!/usr/bin/env bash
# Appends the Green alarm to cloudwatch_alarms.tf (exact metric and dimension names), then formats and validates.
# Afterwards YOU run: terraform apply
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"
cd "$REPO_DIR"

grep -q 'app_tg_green' alb.tf || die "add the blue-green code first: ./scripts/add-blue-green.sh"
grep -q 'unhealthy_targets_green' cloudwatch_alarms.tf && die "the Green alarm is already added"
cat >> cloudwatch_alarms.tf <<'TF'

resource "aws_cloudwatch_metric_alarm" "unhealthy_targets_green" {
  alarm_name        = "multi-az-fleet-unhealthy-targets-green"
  alarm_description = "Alert when the Green target group has unhealthy instances."

  namespace   = "AWS/ApplicationELB"
  metric_name = "UnHealthyHostCount"
  statistic   = "Maximum"
  period      = 60

  dimensions = {
    TargetGroup  = aws_lb_target_group.app_tg_green.arn_suffix
    LoadBalancer = aws_lb.app_alb.arn_suffix
  }

  evaluation_periods  = 1
  datapoints_to_alarm = 1
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"

  alarm_actions = [aws_sns_topic.fleet_alerts.arn]
}
TF
tf fmt
tf validate
echo "added: unhealthy_targets_green at the end of cloudwatch_alarms.tf"
echo "next: terraform apply"
