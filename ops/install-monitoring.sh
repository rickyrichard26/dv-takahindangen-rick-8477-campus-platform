#!/usr/bin/env bash
# Install monitoring into the existing CSS4003 cluster; no AWS resource creation.
set -euo pipefail
umask 077
if [[ $# != 1 || "$1" != --apply ]]; then
  echo "Usage: install-monitoring.sh --apply" >&2
  exit 2
fi
K=(k3s kubectl)
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PREFIX=dv-takahindangen-rick-8477
MON="$ROOT/k8s/monitoring"
NS=observability
"${K[@]}" get node "$PREFIX-server" >/dev/null
"${K[@]}" get node "$PREFIX-agent" >/dev/null
"${K[@]}" -n printing-queue get deployment/app >/dev/null
echo "Existing cluster capacity:"
"${K[@]}" top nodes || true
df -h /
available_kb=$(df -Pk / | awk 'NR==2 {print $4}')
if (( available_kb < 4 * 1024 * 1024 )); then
  echo "Refusing to provision monitoring: less than 4GiB available" >&2
  exit 1
fi

"${K[@]}" apply -f "$MON/namespace.yaml"
if ! "${K[@]}" -n "$NS" get secret grafana-admin >/dev/null 2>&1; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  python3 -c 'import secrets; print(secrets.token_hex(24),end="")' > "$tmp/password"
  "${K[@]}" -n "$NS" create secret generic grafana-admin --from-file=password="$tmp/password"
fi
"${K[@]}" apply -f "$MON/app-metrics-service.yaml"
"${K[@]}" apply -k "$MON"
"${K[@]}" -n "$NS" rollout status deploy/prometheus --timeout=180s
"${K[@]}" -n "$NS" rollout status deploy/grafana --timeout=180s
"${K[@]}" -n "$NS" get deploy,pods,svc,pvc
echo "Monitoring installed. Prometheus and Grafana use internal ClusterIP services."
