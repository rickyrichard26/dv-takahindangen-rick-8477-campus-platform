#!/usr/bin/env bash
# Create or refresh the image pull secret for ECR (the token lives for 12 hours).
set -euo pipefail

usage() {
  cat << 'USAGE'
Usage: refresh-ecr-secret.sh [-h]

Environment:
  NAMESPACE    Kubernetes namespace   (default: printing-queue)
  AWS_REGION   AWS region             (default: us-east-1)

Exit codes: 0 ok, 1 AWS or kubectl error, 2 bad usage.
USAGE
}

case "${1:-}" in
  -h | --help) usage; exit 0 ;;
  "") ;;
  *) usage >&2; exit 2 ;;
esac

NAMESPACE="${NAMESPACE:-printing-queue}"
REGION="${AWS_REGION:-us-east-1}"
ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
REGISTRY="${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com"

kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null
kubectl -n "$NAMESPACE" create secret docker-registry ecr-pull \
  --docker-server="$REGISTRY" \
  --docker-username=AWS \
  --docker-password="$(aws ecr get-login-password --region "$REGION")" \
  --dry-run=client -o yaml | kubectl apply -f -
echo "ecr-pull refreshed for ${REGISTRY}"
