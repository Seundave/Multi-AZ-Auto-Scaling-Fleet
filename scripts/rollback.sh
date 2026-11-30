#!/usr/bin/env bash
# One-command rollback: listener back to Blue, verify, then remove Green's targets.
set -euo pipefail
DEREGISTER_GREEN="${DEREGISTER_GREEN:-1}" exec "$(dirname "${BASH_SOURCE[0]}")/traffic-shift.sh" blue
