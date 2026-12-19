#!/usr/bin/env bash
# Verify existing S3 configuration; never create, configure, or delete buckets/objects.
set -euo pipefail
umask 077
export AWS_PAGER=""
prefix="${PREFIX:-dv-takahindangen-rick-8477}"
region="${AWS_REGION:-us-east-1}"
retention="${BACKUP_RETENTION_DAYS:-7}"
[[ $# == 1 && ( "$1" == backup || "$1" == files ) ]] || { echo "Usage: verify-existing-buckets.sh backup|files" >&2; exit 2; }
[[ "$prefix" == dv-takahindangen-rick-8477 && "$region" == us-east-1 && "$retention" == 7 ]] || { echo "Unexpected variant" >&2; exit 2; }
account="$(aws sts get-caller-identity --region "$region" --query Account --output text)"
[[ "$account" =~ ^[0-9]{12}$ ]]
suffix="$1"
[[ "$suffix" != backup ]] || suffix=backups
bucket="$prefix-$suffix-$account"
args=(--region "$region" --bucket "$bucket" --expected-bucket-owner "$account")
aws s3api head-bucket "${args[@]}" >/dev/null
aws s3api get-public-access-block "${args[@]}" |
  jq -e '.PublicAccessBlockConfiguration | .BlockPublicAcls and .IgnorePublicAcls and .BlockPublicPolicy and .RestrictPublicBuckets' >/dev/null
aws s3api get-bucket-encryption "${args[@]}" |
  jq -e '.ServerSideEncryptionConfiguration.Rules | length>0 and all(.[]; .ApplyServerSideEncryptionByDefault.SSEAlgorithm=="AES256")' >/dev/null
if [[ "$1" == backup ]]; then
  aws s3api get-bucket-lifecycle-configuration "${args[@]}" |
    jq -e --argjson n "$retention" '.Rules | any(.[]; .ID=="expire-old-backups" and .Status=="Enabled" and (.Filter=={} or .Prefix=="") and .Expiration.Days==$n and .AbortIncompleteMultipartUpload.DaysAfterInitiation==1)' >/dev/null
else
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  if aws s3api get-bucket-lifecycle-configuration "${args[@]}" >"$tmp/lifecycle.json" 2>"$tmp/error"; then
    jq -e '[.Rules[] | select(.Status=="Enabled" and (has("Expiration") or has("NoncurrentVersionExpiration")))]|length==0' "$tmp/lifecycle.json" >/dev/null
  elif ! grep -q 'NoSuchLifecycleConfiguration' "$tmp/error"; then
    echo "Unable to verify attachment lifecycle safely" >&2
    exit 1
  fi
fi
echo "VERIFIED EXISTING BUCKET: $bucket (no mutation)"
