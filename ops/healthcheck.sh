#!/usr/bin/env bash
# Check liveness (/healthz) and readiness (/readyz) of the app.
set -euo pipefail

usage() {
  cat << 'USAGE'
Usage: healthcheck.sh [-h] [BASE_URL]

  BASE_URL   default http://localhost:8000
  TIMEOUT    seconds per request (env, default 5)

Exit codes: 0 all checks returned 200, 1 at least one check failed.
USAGE
}

case "${1:-}" in
  -h | --help) usage; exit 0 ;;
esac

base="${1:-http://localhost:8000}"
timeout="${TIMEOUT:-5}"
failed=0

for path in /healthz /readyz; do
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time "$timeout" "${base%/}${path}" || true)"
  if [[ "$code" == "200" ]]; then
    echo "OK    ${path} (200)"
  else
    echo "FAIL  ${path} (http ${code:-000})" >&2
    failed=1
  fi
done

exit "$failed"
