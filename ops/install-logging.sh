#!/usr/bin/env bash
# Install project-only centralized logging in the existing observability namespace.
set -euo pipefail
if [[ $# != 1 || "$1" != --apply ]]; then
  echo "Usage: install-logging.sh --apply" >&2
  exit 2
fi
K=(k3s kubectl)
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PREFIX=dv-takahindangen-rick-8477
NS=observability
"${K[@]}" get node "$PREFIX-server" >/dev/null
"${K[@]}" get node "$PREFIX-agent" >/dev/null
"${K[@]}" -n "$NS" get deployment/grafana >/dev/null
"${K[@]}" -n "$NS" get deployment/prometheus >/dev/null
"${K[@]}" top nodes || true
"${K[@]}" apply -f "$ROOT/k8s/logging/alloy-rbac.yaml"
"${K[@]}" apply -k "$ROOT/k8s/logging"
"${K[@]}" -n "$NS" rollout status deploy/loki --timeout=240s
"${K[@]}" -n "$NS" rollout status deploy/alloy --timeout=180s
# Only the modified Grafana datasource ConfigMap and Grafana pod template roll.
"${K[@]}" apply -k "$ROOT/k8s/monitoring"
"${K[@]}" -n "$NS" rollout status deploy/grafana --timeout=180s
"${K[@]}" -n "$NS" get deploy,pods,svc,pvc
echo "Loki and Alloy installed; Grafana Loki datasource provisioned."
