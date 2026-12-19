#!/usr/bin/env bash
# Idempotently configure the existing project's private S3 attachment bucket.
# Does not delete objects or buckets, and never modifies the backup bucket.
set -euo pipefail

if [[ $# -ne 1 || "$1" != --apply ]]; then
  echo "Usage: ensure-files-bucket.sh --apply" >&2
  exit 2
fi
PREFIX="${PREFIX:-dv-takahindangen-rick-8477}"
REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-us-east-1}}"
[[ "$PREFIX" == dv-takahindangen-rick-8477 && "$REGION" == us-east-1 ]] || {
  echo "Refusing unexpected project prefix or region" >&2
  exit 2
}
ACCOUNT=$(aws sts get-caller-identity --region "$REGION" --query Account --output text)
[[ "$ACCOUNT" =~ ^[0-9]{12}$ ]]
BUCKET="$PREFIX-files-$ACCOUNT"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if aws s3api head-bucket --region "$REGION" --bucket "$BUCKET" \
    --expected-bucket-owner "$ACCOUNT" 2>"$tmp/head.err"; then
  echo "Using existing owned bucket: $BUCKET"
elif grep -q '(404)' "$tmp/head.err"; then
  aws s3api create-bucket --region "$REGION" --bucket "$BUCKET" >/dev/null
  echo "Created bucket: $BUCKET"
else
  cat "$tmp/head.err" >&2
  echo "Refusing to create or configure a bucket after an ambiguous access error" >&2
  exit 1
fi

# All mutations are restricted to the account-owned, project-named bucket.
owner_args=(--region "$REGION" --bucket "$BUCKET" --expected-bucket-owner "$ACCOUNT")
aws s3api put-public-access-block "${owner_args[@]}" \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-encryption "${owner_args[@]}" \
  --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
aws s3api put-bucket-tagging "${owner_args[@]}" \
  --tagging "TagSet=[{Key=Project,Value=css4003-printing-queue},{Key=Prefix,Value=$PREFIX},{Key=Name,Value=$BUCKET}]"

# No expiration policy: the seven-day retention only applies to SQL backups.
aws s3api get-public-access-block "${owner_args[@]}"
aws s3api get-bucket-encryption "${owner_args[@]}"
echo "Attachment bucket configured: $BUCKET"
