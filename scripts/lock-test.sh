#!/usr/bin/env bash
# RIGHT window of the lock demo: a competing plan with a 10 second lock timeout (refresh skipped to save time).
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"
tf plan -lock-timeout=10s -refresh=false
