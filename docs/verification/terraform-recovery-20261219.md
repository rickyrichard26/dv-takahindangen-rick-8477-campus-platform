# Terraform state recovery — 2026-12-19

Status: 26 imported resources plus 2 Terraform-only S3 entries; reconciled full plan reviewed (0 creates, 3 updates, 0 deletes). No full apply performed.

The operator found only Movie Nights Terraform state/backup files in their CloudShell home and /tmp. CSS4003 live infrastructure was still running. Do not use the other project's state, destroy, or apply against an empty state. This is a recovery of existing infrastructure, not proof of a fresh deployment.

The reviewed snapshot is the CSS4003 account 851725525180, us-east-1, VPC vpc-0a467631cc617b497 (10.40.0.0/16), server i-0f8da37e1915d27f0 and agent i-0792c0b047c342a8f. Both subnets, active public/private route associations, NAT, IGW, EIPs, security groups, ECR and project-owned buckets were identified. The state-only import script checks the snapshot before reading the existing resources.

Run in CloudShell, not in the other project's working directory:

```bash
git clone --depth 1 --branch fix/css4003-readiness-20261219 https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform.git "$HOME/css4003-recovery"
cd "$HOME/css4003-recovery"
bash ops/recover-terraform-state.sh --import-existing
```

The script imports existing AWS resources and the bootstrap token only if both existing EC2 user-data documents yield the exact same 48-character token. It prints only state addresses and a sanitized plan showing change types and replacement attribute paths. The local state, imported SecureString values, user data, token, plan, and logs are confidential; do not commit or publish them. The dedicated checkout keeps state in CloudShell home; provider data is in /tmp to conserve persistent space. If interrupted, rerun the same script in that checkout to skip already-imported addresses. Do not delete the recovery state.

Terraform's local synthetic bucket resources are deliberately left pending rather than invoking their local-exec provisioners. Imported key pair metadata, the recovered random_password attributes and EC2 user_data may cause apparent replacement proposals. All differences must be reconciled, not applied blindly. This script never runs terraform apply or destroy. Record the actual operator output before claiming recovery or clean plan. 

## First plan (actual operator output)
- Imported 26 managed resources, including six SSM parameter entries and the existing k3s random password recovered from matching EC2 user data. State also lists three data sources.
- First plan: 6 create, 3 update, 4 delete. The deletes were proposed replacements of two EC2 instances (user_data), the imported key pair (public_key), and the imported random password (special provider metadata). This plan was **not applied**.
- Reconciliation preserves existing EC2 bootstrap and AMI inputs, the imported key, and the existing join token. New nodes still use the configured bootstrap scripts. Rotate or replace these explicitly only after backup and a reviewed plan. The ECR repository and both S3 buckets no longer permit forced deletion of contents by Terraform; export and explicit operator-approved cleanup are required at teardown.
- Adopt both Terraform-only S3 entries with the reviewed targeted plan. The script verifies ownership, public-access blocks, AES256, backup lifecycle, and absence of attachment expiration. The saved plan is accepted only if its managed changes are creates of the two expected Terraform-only resources. Its provisioners run in read-only mode. The full plan is subsequently generated but not applied.

```bash
cd "$HOME/css4003-recovery"
git pull --ff-only
bash ops/reconcile-terraform-state.sh --adopt-state-only
```

This is state recovery, not proof of destruction/recreation. The initial plan exposed unknown or different imported metadata, not evidence that the live EC2 nodes needed replacement. The reconciled plan and any remaining updates must be reviewed separately.

## Reconciled plan (actual operator output, 19 December 2026)

The initial adoption guard stopped safely because Terraform represented the adoption variable as a JSON string. After the guard was corrected in commit 434051d3a357ea2cb9fe3db32d16c43c1d2d183b (without relaxing the managed-resource or bucket-name checks), the operator reran the verified state-only adoption. Both S3 ownership/security checks passed; terraform_data.backup_bucket and terraform_data.files_bucket were added to state with read-only provisioners. No AWS S3 bucket or EC2 resource was created, updated, or deleted during the adoption.

```text
STATE-ONLY BUCKET ADOPTION COMPLETE
terraform_data.backup_bucket
terraform_data.files_bucket
Full review plan: create 0, update 3, delete 0
```

Remaining in-place changes: both EC2 nodes (root_block_device, user_data_replace_on_change), and the backup-password SSM parameter (description, tags, tags_all). All replace_paths lists were empty. Neither the first nor the reconciled full plan was applied. Final zero-destroy plan is verified; a zero-change plan and a fresh destroy/apply round trip are not claimed. Do not run a full apply without separately reviewing these in-place changes.
