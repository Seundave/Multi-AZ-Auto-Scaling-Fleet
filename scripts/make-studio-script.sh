#!/usr/bin/env bash
# k6 Studio cannot receive -e TARGET_URL like the Docker run, so it falls back to localhost and every
# request fails. This creates tests/k6/studio-baseline.js: the same workload with the real load balancer
# address filled in. The file is hidden from Git (.git/info/exclude), so git status stays clean.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib-common.sh"

preflight
SRC="$REPO_DIR/tests/k6/baseline-50rps.js"
OUT="$REPO_DIR/tests/k6/studio-baseline.js"
grep -q "'http://localhost:8080'" "$SRC" || die "baseline-50rps.js does not have the expected default address line"
sed "s#'http://localhost:8080'#'$ALB_URL'#" "$SRC" > "$OUT"
grep -q "$ALB_URL" "$OUT" || die "could not write the load balancer address into $OUT"

EXCL="$REPO_DIR/.git/info/exclude"
if [[ -d "$REPO_DIR/.git" ]] && ! grep -qx 'tests/k6/studio-baseline.js' "$EXCL" 2>/dev/null; then
  mkdir -p "$(dirname "$EXCL")"; echo 'tests/k6/studio-baseline.js' >> "$EXCL"
fi
echo "created tests/k6/studio-baseline.js with target $ALB_URL"
