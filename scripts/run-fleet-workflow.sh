#!/usr/bin/env bash
# All-in-one release: register Green, shift to Green, hold, roll back to Blue, remove Green.
set -euo pipefail
D="$(dirname "${BASH_SOURCE[0]}")"
"$D/register-green.sh"
"$D/traffic-shift.sh" green
sleep 20
DEREGISTER_GREEN=1 "$D/traffic-shift.sh" blue
