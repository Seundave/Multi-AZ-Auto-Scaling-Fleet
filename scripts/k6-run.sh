#!/usr/bin/env bash
# Runs the k6 load test through Docker at 50 requests per second. DURATION defaults to 20s.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"
cd "$REPO_DIR"
preflight
docker run --rm -i -e DURATION="${DURATION:-20s}" -e TARGET_URL="$ALB_URL" grafana/k6 run - < tests/k6/baseline-50rps.js
