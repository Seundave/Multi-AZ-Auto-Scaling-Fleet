#!/usr/bin/env bash
# Static repository checks for the finished work. Usage: REPO_DIR=. bash tests/validate.sh | tail -6
REPO_DIR="${REPO_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
cd "$REPO_DIR" || exit 1
PASSED=0; FAILED=0
ok()   { PASSED=$((PASSED + 1)); echo "PASS  $1"; }
bad()  { FAILED=$((FAILED + 1)); echo "FAIL  $1"; }
check() { if eval "$2" >/dev/null 2>&1; then ok "$1"; else bad "$1"; fi; }

for f in alb.tf autoscaling.tf cloudwatch_alarms.tf variables.tf tests/k6/baseline-50rps.js \
         scripts/traffic-shift.sh scripts/register-green.sh scripts/rollback.sh scripts/benchmark-deployment.sh \
         scripts/simulate-failure.sh scripts/lib-common.sh scripts/lib-probe.sh \
         .github/workflows/terraform-validate.yml .github/workflows/traffic-shift.yml .github/workflows/blue-green-exercise.yml; do
  check "file exists: $f" "[ -f '$f' ]"
done
for f in scripts/*.sh tests/validate.sh; do check "bash syntax: $f" "bash -n '$f'"; done

check "variables.tf: default blue and blue/green validation" \
  "grep -q 'default *= *\"blue\"' variables.tf && grep -q 'contains(\[\"blue\", \"green\"\]' variables.tf"
check "alb.tf: Green target group (name, port 8080, /health)" \
  "grep -q 'aws_lb_target_group\" \"app_tg_green\"' alb.tf && grep -q 'multi-az-app-tg-green' alb.tf && grep -c 'path *= *\"/health\"' alb.tf | grep -q 2"
check "alb.tf: listener chooses target group from the variable" \
  "grep -q 'var.active_target_group == \"green\"' alb.tf"
check "alb.tf: header rule X-Environment=green at priority 10" \
  "grep -q 'aws_lb_listener_rule\" \"green_validation\"' alb.tf && grep -q 'priority *= *10' alb.tf && grep -q 'X-Environment' alb.tf"

check "cloudwatch_alarms.tf: Green alarm matches Blue alarm (metric, dimension names)" "python3 - <<'PY'
import re, sys
t = open('cloudwatch_alarms.tf').read()
def block(name):
    m = re.search(r'resource \"aws_cloudwatch_metric_alarm\" \"%s\" \{(.*?)\n\}' % name, t, re.S)
    return m.group(1) if m else None
b, g = block('unhealthy_targets'), block('unhealthy_targets_green')
if b is None or g is None: sys.exit(1)
def metric(x): return re.search(r'metric_name\s*=\s*\"([^\"]+)\"', x).group(1)
def dims(x): return sorted(re.findall(r'^\s*(\w+)\s*=\s*(?:aws_)', x.split('dimensions')[1].split('}')[0], re.M))
if metric(b) != 'UnHealthyHostCount' or metric(g) != 'UnHealthyHostCount': sys.exit(1)
if dims(b) != ['LoadBalancer', 'TargetGroup'] or dims(g) != ['LoadBalancer', 'TargetGroup']: sys.exit(1)
if 'app_tg_green.arn_suffix' not in g: sys.exit(1)
PY"

check "workflows: nothing triggers on the main branch" \
  "! grep -nE '^[[:space:]]*-?[[:space:]]*(branches:.*main|-[[:space:]]*main|-[[:space:]]*\"main\")' .github/workflows/*.yml"
check "workflows: terraform-validate runs only on blue-green-deployment" \
  "grep -q 'blue-green-deployment' .github/workflows/terraform-validate.yml"
check "k6 script: 50 rps, p95<300, failures<0.1 percent" \
  "grep -q 'rate: 50' tests/k6/baseline-50rps.js && grep -q 'p(95)<300' tests/k6/baseline-50rps.js && grep -q 'rate<0.001' tests/k6/baseline-50rps.js"

if command -v terraform >/dev/null 2>&1; then
  check "terraform fmt -check" "terraform fmt -check -recursive"
  if [ -d .terraform ]; then check "terraform validate" "terraform validate"; fi
fi

echo "----"
echo "---- passed=$PASSED failed=$FAILED"
[ "$FAILED" -eq 0 ]
