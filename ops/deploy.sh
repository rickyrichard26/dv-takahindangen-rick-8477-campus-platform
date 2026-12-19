#!/usr/bin/env bash
# Deploy an image tag from ECR to the cluster and wait for the rollout.
set -euo pipefail

usage() {
  cat << 'USAGE'
Usage: deploy.sh <image-tag>

Renders k8s/ with kustomize, sets the image to <ecr-repository>:<image-tag>
and applies it. The tag is the git SHA (or a semver tag) of a pushed image.

Environment:
  PREFIX       resource prefix           (default: dv-takahindangen-rick-8477)
  NAMESPACE    Kubernetes namespace      (default: printing-queue)
  AWS_REGION   AWS region                (default: us-east-1)

Exit codes: 0 ok, 1 deploy or rollout failed, 2 bad usage.
USAGE
}

case "${1:-}" in
  -h | --help) usage; exit 0 ;;
  "") usage >&2; exit 2 ;;
esac

TAG="$1"
PREFIX="${PREFIX:-dv-takahindangen-rick-8477}"
NAMESPACE="${NAMESPACE:-printing-queue}"
REGION="${AWS_REGION:-us-east-1}"
ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
IMAGE="${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com/${PREFIX}-app:${TAG}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

aws ecr describe-images --region "$REGION" --repository-name "${PREFIX}-app" \
  --image-ids imageTag="$TAG" > /dev/null || { echo "error: image tag ${TAG} not found in ECR" >&2; exit 1; }

echo "deploying ${IMAGE}"
BUCKET="${PREFIX}-backups-${ACCOUNT}"
FILES_BUCKET="${PREFIX}-files-${ACCOUNT}"
aws s3api head-bucket --region "$REGION" --bucket "$FILES_BUCKET" --expected-bucket-owner "$ACCOUNT" \
  || { echo "error: attachment bucket must be provisioned before deployment" >&2; exit 1; }
CONFIG_HASH="$(sed -e "s|__FILES_BUCKET__|${FILES_BUCKET}|g" "$ROOT/k8s/app-config.yaml" | sha256sum | cut -d\  -f1)"
kubectl kustomize --load-restrictor LoadRestrictionsNone "$ROOT/k8s" \
  | sed -e "s|__APP_IMAGE__|${IMAGE}|g" -e "s|__BACKUP_BUCKET__|${BUCKET}|g" -e "s|__FILES_BUCKET__|${FILES_BUCKET}|g" -e "s|__APP_CONFIG_HASH__|${CONFIG_HASH}|g" \
  | kubectl apply -f -
kubectl -n "$NAMESPACE" rollout status deploy/app --timeout=300s
