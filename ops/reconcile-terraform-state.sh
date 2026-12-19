#!/usr/bin/env bash
# Adopt only Terraform's synthetic S3 entries and produce a review-only full plan.
set +x
set -euo pipefail
umask 077
export AWS_PAGER="" AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 TF_IN_AUTOMATION=1 TF_WORKSPACE=default
unset TF_CLI_ARGS TF_CLI_ARGS_init TF_CLI_ARGS_plan TF_CLI_ARGS_apply TF_CLI_ARGS_show TF_LOG TF_LOG_PATH
die() { echo "STOP: $*" >&2; exit 1; }
[[ $# == 1 && "$1" == --adopt-state-only ]] || die "Usage: bash ops/reconcile-terraform-state.sh --adopt-state-only"
root="$(cd "$(dirname "$0")/.." && pwd -P)"
[[ "$root" == "$HOME/css4003-recovery" ]] || die "Use the dedicated recovery checkout"
[[ "$(git -C "$root" remote get-url origin)" == "https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform.git" ]] || die "Unexpected repository"
cd "$root/terraform"
export TF_DATA_DIR="/tmp/css4003-recovery-tfdata-$(id -u)"
[[ -f terraform.tfstate && -f recovery.auto.tfvars.json && -f .recovery/approved-account ]] || die "Recovery state or variables missing"
[[ ! -L terraform.tfstate && ! -L .recovery ]] || die "Unexpected symlink"
[[ "$(cat .recovery/approved-account)" == 851725525180/vpc-0a467631cc617b497 ]] || die "Recovery state identity mismatch"
[[ "$(aws sts get-caller-identity --query Account --output text)" == 851725525180 ]] || die "Wrong AWS account"
terraform init -input=false -lockfile=readonly >.recovery/reconcile-init.log 2>&1 || die "Terraform init failed; private log in .recovery/"
terraform show -json | jq -e '
  .values.root_module.resources as $r |
  any($r[]; .address=="aws_vpc.main" and .values.id=="vpc-0a467631cc617b497")
  and any($r[]; .address=="aws_instance.server" and .values.id=="i-0f8da37e1915d27f0")
  and any($r[]; .address=="aws_instance.agent" and .values.id=="i-0792c0b047c342a8f")
  and any($r[]; .address=="random_password.k3s_token" and (.values.result|type=="string" and test("^[A-Za-z0-9]{48}$")))
' >/dev/null || die "Expected state resources not found"
# Verify both existing real buckets before generating any state-adoption plan.
bash ../ops/verify-existing-buckets.sh backup
bash ../ops/verify-existing-buckets.sh files
cp -p terraform.tfstate ".recovery/before-bucket-adoption-$(date -u +%Y%m%dT%H%M%S).tfstate"
terraform plan -input=false -lock-timeout=30s -var=adopt_existing_buckets=true \
  -target=terraform_data.backup_bucket -target=terraform_data.files_bucket \
  -out=.recovery/adopt-buckets.tfplan >.recovery/adopt-plan.log 2>&1 || die "Adoption plan failed; private log in .recovery/"
# Fail closed unless every managed change is only a CREATE of one of the two
# Terraform-only entries with the exact existing bucket name. Never permit update/delete.
terraform show -json .recovery/adopt-buckets.tfplan |
  jq -e '((.variables.adopt_existing_buckets.value|tostring)=="true") and
    any(.planned_values.root_module.resources[]?; .address=="terraform_data.backup_bucket" and .values.input.bucket=="dv-takahindangen-rick-8477-backups-851725525180") and
    any(.planned_values.root_module.resources[]?; .address=="terraform_data.files_bucket" and .values.input.bucket=="dv-takahindangen-rick-8477-files-851725525180") and
    all(.resource_changes[]? | select(.mode=="managed" and .change.actions!=["no-op"]);
    .change.actions==["create"] and
      ((.address=="terraform_data.backup_bucket" and .change.after.input.bucket=="dv-takahindangen-rick-8477-backups-851725525180") or
       (.address=="terraform_data.files_bucket" and .change.after.input.bucket=="dv-takahindangen-rick-8477-files-851725525180")))' >/dev/null || die "Unexpected change in targeted plan; no apply"
echo "Verified targeted plan: only Terraform state entries for existing S3 buckets may be added."
# The explicit flag authorizes applying this validated saved plan only.
# Both local-exec provisioners are in read-only verification mode.
terraform apply -input=false .recovery/adopt-buckets.tfplan >.recovery/adopt-apply.log 2>&1 || die "State-only adoption failed; private log in .recovery/"
echo "STATE-ONLY BUCKET ADOPTION COMPLETE"
terraform state list | grep '^terraform_data\.' || die "Bucket state entries missing"
set +e
terraform plan -input=false -lock-timeout=30s -detailed-exitcode -out=.recovery/reconciled-review.tfplan >.recovery/reconciled-plan.log 2>&1
status=$?
set -e
[[ "$status" == 0 || "$status" == 2 ]] || die "Full review plan failed; private log in .recovery/"
echo "=== Full plan (metadata only) ==="
terraform show -json .recovery/reconciled-review.tfplan |
  jq '{
    changes:[.resource_changes[]? | select(.mode=="managed" and .change.actions!=["no-op"]) |
      . as $r | {address, actions:.change.actions, replace_paths:(.change.replace_paths//[]),
        changed_fields:([(($r.change.before//{})|keys[]), (($r.change.after//{})|keys[])]|unique|map(. as $k|select(($r.change.before//{})[$k]!=($r.change.after//{})[$k])))}
    ],
    counts:{create:[.resource_changes[]?|select(.mode=="managed" and (.change.actions|index("create")))]|length,
      update:[.resource_changes[]?|select(.mode=="managed" and (.change.actions|index("update")))]|length,
      delete:[.resource_changes[]?|select(.mode=="managed" and (.change.actions|index("delete")))]|length}
  }'
echo "FULL PLAN REVIEW COMPLETE. No full apply performed; do not apply until remaining changes are reviewed."
