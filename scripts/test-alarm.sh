#!/usr/bin/env bash
# Forces the Green alarm into ALARM and proves the SNS notification path (about one minute).
set -euo pipefail
export ALARM="${ALARM:-multi-az-fleet-unhealthy-targets-green}" CONFIRM=yes
exec "$(dirname "${BASH_SOURCE[0]}")/simulate-failure.sh" alarm-notification
