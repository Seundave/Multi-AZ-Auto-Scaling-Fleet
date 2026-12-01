#!/usr/bin/env bash
# LEFT window of the lock demo: starts an apply and waits at the prompt, holding the state lock.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"
echo "Holding the Terraform state lock. Do NOT answer yet. Type 'no' only when the right window has shown its error."
tf apply -lock-timeout=120s -var="active_target_group=green" -target=aws_lb_listener.http
