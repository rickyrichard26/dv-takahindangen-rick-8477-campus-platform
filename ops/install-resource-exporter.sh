#!/usr/bin/env bash
# Install a small read-only exporter on the existing k3s cluster; no new cloud resources.
set +x
set -euo pipefail
umask 077
export AWS_PAGER="" AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[[ "$#" == 1 && "$1" == --apply ]] || { echo "Usage: $0 --apply"; exit 2; }
[[ "$(aws sts get-caller-identity --query Account --output text)" == 851725525180 ]]
K=(k3s kubectl)
"${K[@]}" get node dv-takahindangen-rick-8477-server dv-takahindangen-rick-8477-agent >/dev/null
image=$("${K[@]}" -n printing-queue get deploy app -o jsonpath='{.spec.template.spec.containers[0].image}')
[[ "$image" =~ ^851725525180\.dkr\.ecr\.us-east-1\.amazonaws\.com/dv-takahindangen-rick-8477-app:[a-zA-Z0-9.-]+(@sha256:[0-9a-f]{64})?$ ]]
"${K[@]}" -n printing-queue create configmap css4003-resource-exporter \
  --from-file=exporter.py="$ROOT/k8s/monitoring/resource-exporter.py.txt" --dry-run=client -o yaml | "${K[@]}" apply -f -
sed "s|__APP_IMAGE__|$image|g" "$ROOT/k8s/monitoring/resource-exporter.yaml" | "${K[@]}" apply -f -
"${K[@]}" -n printing-queue rollout status deployment/css4003-resource-exporter --timeout=180s
# Reconcile only observability config, retain existing PVCs and app deployment.
bash "$ROOT/ops/install-monitoring.sh" --apply
bash "$ROOT/ops/verify-monitoring.sh"

