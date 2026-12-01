#!/usr/bin/env bash
# Usage: [KEEP_GREEN=0 to remove Green afterwards] ./scripts/benchmark-deployment.sh blue-green
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib-probe.sh"

[[ "${1:-}" == "blue-green" ]] || die "usage: benchmark-deployment.sh blue-green (the rolling refresh is not run on camera)"
T1=""; T2=""
trap 'stop_probe; rm -f "${PROBE_FILE:-}" "$T1" "$T2"' EXIT

preflight
start_probe "$ALB_URL"
T1=$(mktemp /tmp/bench.XXXXXX); T2=$(mktemp /tmp/bench.XXXXXX)
sleep 5

"$SCRIPT_DIR/traffic-shift.sh" green 2>&1 | tee "$T1"
cut=$(sed -n 's/^Shift to green took \([0-9]*\)s.*/\1/p' "$T1")
echo "holding on Green for 20 seconds"; sleep 20

if [[ "${KEEP_GREEN:-1}" == "1" ]]; then dereg=0; else dereg=1; fi
DEREGISTER_GREEN=$dereg "$SCRIPT_DIR/traffic-shift.sh" blue 2>&1 | tee "$T2"
back=$(sed -n 's/^Shift to blue took \([0-9]*\)s.*/\1/p' "$T2")
echo "waiting 20 seconds after the rollback"; sleep 20

stop_probe
echo "cutover_to_green_s=$cut"
echo "rollback_to_blue_s=$back"
probe_summary
