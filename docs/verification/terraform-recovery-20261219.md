# Terraform state recovery — 2026-12-19

Status: inventory confirmed by operator; state import and reviewed plan pending.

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
