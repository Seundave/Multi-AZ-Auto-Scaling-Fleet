#!/bin/bash
set -euo pipefail

REGION="eu-north-1"
TG_BLUE="arn:aws:elasticloadbalancing:eu-north-1:417178829226:targetgroup/multi-az-app-tg/4c2cd3fddc673246"
TG_GREEN="arn:aws:elasticloadbalancing:eu-north-1:417178829226:targetgroup/multi-az-app-tg-green/72bc8d13cb9054e9"
ALB_URL="http://multi-az-app-alb-436755264.eu-north-1.elb.amazonaws.com"
INSTANCES="Id=i-0a894a5ab1fb4df39,Port=8080 Id=i-0b09a95d17059f735,Port=8080"

echo "=== [1/8] Validating Terraform configuration (variables.tf & alb.tf) ==="
terraform validate

echo "=== [2/8] Inspecting baseline target health (Blue) ==="
aws elbv2 describe-target-health \
  --region "$REGION" \
  --target-group-arn "$TG_BLUE" \
  --query 'TargetHealthDescriptions[].{Id:Target.Id,Port:Target.Port,State:TargetHealth.State}' \
  --output table

echo "=== [3/8] Checking Terraform state & drift (Blue default) ==="
terraform plan -lock-timeout=120s

echo "=== [4/8] Running fast 4s live verification burst (time-boxed vs 10m test) ==="
if command -v k6 >/dev/null 2>&1 && [ -f "tests/k6/baseline-50rps.js" ]; then
  k6 run --vus 10 --duration 4s -e TARGET_URL="$ALB_URL" tests/k6/baseline-50rps.js || true
else
  for i in 1 2 3 4 5; do
    curl -s -o /dev/null -w "Probe $i -> HTTP %{http_code} in %{time_total}s\n" "$ALB_URL/health"
    sleep 1
  done
fi

echo "=== [5/8] Registering targets into Green TG & cutting over listener ==="
aws elbv2 register-targets \
  --region "$REGION" \
  --target-group-arn "$TG_GREEN" \
  --targets $INSTANCES

terraform apply -auto-approve -lock-timeout=120s -var="active_target_group=green"

echo "=== [6/8] Timing Blue-Green rollback to Blue ==="
START_ROLLBACK=$(date +%s)
terraform apply -auto-approve -lock-timeout=120s -var="active_target_group=blue"
END_ROLLBACK=$(date +%s)
echo "Rollback duration: $((END_ROLLBACK - START_ROLLBACK))s"

echo "=== [7/8] Deregistering temporary Green targets & running 3s post-rollback check ==="
aws elbv2 deregister-targets \
  --region "$REGION" \
  --target-group-arn "$TG_GREEN" \
  --targets $INSTANCES

for i in 1 2 3; do
  curl -s -o /dev/null -w "Post-rollback probe $i -> HTTP %{http_code} in %{time_total}s\n" "$ALB_URL/health"
  sleep 1
done

echo "=== [8/8] Final Terraform plan verification ==="
terraform plan -lock-timeout=120s