#!/usr/bin/env bash
# Sends 200 requests, 20 at a time, and counts the status codes (quick sanity check).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"
preflight
seq 1 200 | xargs -P 20 -I{} curl -s -o /dev/null -m 5 -w '%{http_code}\n' "$ALB_URL/health" | sort | uniq -c
