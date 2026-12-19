#!/usr/bin/env bash
# Copy the secrets from AWS SSM Parameter Store into Kubernetes Secrets.
set -euo pipefail

usage() {
  cat << 'USAGE'
Usage: sync-secrets.sh [-h]

Reads /<PREFIX>/db/* and /<PREFIX>/app/secret_key (SecureString) and creates or
updates the Secrets db-secrets and app-secrets in the namespace.

Environment:
  PREFIX       resource prefix           (default: dv-takahindangen-rick-8477)
  NAMESPACE    Kubernetes namespace      (default: printing-queue)
  AWS_REGION   AWS region                (default: us-east-1)

Exit codes: 0 ok, 1 AWS or kubectl error, 2 bad usage.
USAGE
}

case "${1:-}" in
  -h | --help) usage; exit 0 ;;
  "") ;;
  *) usage >&2; exit 2 ;;
esac

PREFIX="${PREFIX:-dv-takahindangen-rick-8477}"
NAMESPACE="${NAMESPACE:-printing-queue}"
REGION="${AWS_REGION:-us-east-1}"

tmp="$(mktemp -d)"
chmod 700 "$tmp"
trap 'rm -rf "$tmp"' EXIT

get() {
  aws ssm get-parameter --region "$REGION" --name "/${PREFIX}/$1" --with-decryption \
    --query Parameter.Value --output text
}

for name in root_password admin_password app_rw_password app_ro_password backup_password; do
  printf '%s' "$(get "db/${name}")" > "$tmp/$name"
done
printf '%s' "$(get app/secret_key)" > "$tmp/secret_key"
cp "$tmp/app_rw_password" "$tmp/db_password"

kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - > /dev/null

kubectl -n "$NAMESPACE" create secret generic db-secrets \
  --from-file=root_password="$tmp/root_password" \
  --from-file=admin_password="$tmp/admin_password" \
  --from-file=app_rw_password="$tmp/app_rw_password" \
  --from-file=app_ro_password="$tmp/app_ro_password" \
  --from-file=backup_password="$tmp/backup_password" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl -n "$NAMESPACE" create secret generic app-secrets \
  --from-file=secret_key="$tmp/secret_key" \
  --from-file=db_password="$tmp/db_password" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "secrets synced to namespace ${NAMESPACE}"
