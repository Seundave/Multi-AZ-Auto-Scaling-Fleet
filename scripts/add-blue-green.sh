#!/usr/bin/env bash
# Adds the blue-green Terraform code for you (no typing in files):
#   - creates the work branch blue-green-deployment
#   - creates variables.tf
#   - alb.tf: Green target group, listener condition, header-based validation rule
# Then formats and validates. Afterwards YOU run: terraform apply
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"
cd "$REPO_DIR"
BRANCH="blue-green-deployment"

[[ -f alb.tf ]] || die "run this from the repository folder"
if grep -q 'app_tg_green' alb.tf || [[ -f variables.tf ]]; then die "blue-green code is already added; run ./reset-starter.sh to start again"; fi
if [[ "$(git branch --show-current)" != "$BRANCH" ]]; then
  git checkout -q -b "$BRANCH" && echo "created and switched to branch $BRANCH (main stays untouched)"
fi

cat > variables.tf <<'TF'
variable "active_target_group" {
  description = "Active target group for Blue-Green ALB traffic shifting (blue or green)"
  type        = string
  default     = "blue"

  validation {
    condition     = contains(["blue", "green"], var.active_target_group)
    error_message = "active_target_group must be either \"blue\" or \"green\"."
  }
}
TF

python3 - <<'PY'
import sys
p = "alb.tf"
t = open(p).read()
green = '''resource "aws_lb_target_group" "app_tg_green" {
  name        = "multi-az-app-tg-green"
  port        = 8080
  protocol    = "HTTP"
  vpc_id      = aws_vpc.main.id
  target_type = "instance"

  health_check {
    enabled             = true
    protocol            = "HTTP"
    port                = 8080
    path                = "/health"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Name = "multi-az-app-tg-green"
  }
}

'''
marker = "# 3. HTTP Listener"
old = "target_group_arn = aws_lb_target_group.app_tg.arn\n  }\n}"
if marker not in t or old not in t:
    sys.exit("alb.tf does not look like the starter version; run ./reset-starter.sh first")
t = t.replace(marker, green + marker, 1)
t = t.replace(old, 'target_group_arn = var.active_target_group == "green" ? aws_lb_target_group.app_tg_green.arn : aws_lb_target_group.app_tg.arn\n  }\n}', 1)
t = t.rstrip("\n") + '''

resource "aws_lb_listener_rule" "green_validation" {
  listener_arn = aws_lb_listener.http.arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app_tg_green.arn
  }

  condition {
    http_header {
      http_header_name = "X-Environment"
      values           = ["green"]
    }
  }
}
'''
open(p, "w").write(t)
PY

tf fmt
tf validate
echo "added: variables.tf (new file) and alb.tf (Green target group, listener condition, validation rule)"
echo "next: terraform apply"
