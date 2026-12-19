#!/usr/bin/env bash
# Recover the existing CSS4003 Terraform state only. No AWS mutation, apply or destroy.
set +x
set -euo pipefail
umask 077
export AWS_PAGER="" AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 TF_IN_AUTOMATION=1 TF_WORKSPACE=default
unset TF_CLI_ARGS TF_CLI_ARGS_init TF_CLI_ARGS_import TF_CLI_ARGS_plan TF_CLI_ARGS_show TF_CLI_ARGS_state TF_LOG TF_LOG_PATH
die() { echo "STOP: $*" >&2; exit 1; }
[[ $# == 1 && "$1" == --import-existing ]] || die "Usage: bash ops/recover-terraform-state.sh --import-existing"
prefix=dv-takahindangen-rick-8477
account=851725525180
vpc=vpc-0a467631cc617b497
server=i-0f8da37e1915d27f0
agent=i-0792c0b047c342a8f
public=subnet-03a947a0bef3ea429
private=subnet-0d364ad42bbf1a017
web=sg-003eb9a63c5b6bb2c
cluster=sg-0745cd900cea05120
default_sg=sg-0b116a0f95dbf24c2
igw=igw-017ac140c6aa277ce
nat=nat-0219111d5bac652aa
public_rt=rtb-00b514f8c225fe705
private_rt=rtb-0f774b3e609ad94ea
server_eip=eipalloc-0219e54d1e9aceca5
nat_eip=eipalloc-0067ffa38ec9f7609

root="$(cd "$(dirname "$0")/.." && pwd -P)"
# Dedicated persistent checkout only; never import in Movie Nights.
[[ "$root" == "$HOME/css4003-recovery" ]] || die "Clone into $HOME/css4003-recovery first"
[[ "$(git -C "$root" remote get-url origin)" == "https://github.com/rickyrichard26/dv-takahindangen-rick-8477-campus-platform.git" ]] || die "Unexpected repository"
cd "$root/terraform"
export TF_DATA_DIR="/tmp/css4003-recovery-tfdata-$(id -u)"
mkdir -p -m 700 "$TF_DATA_DIR" .recovery
chmod 700 .recovery
[[ ! -L terraform.tfstate && ! -L .recovery ]] || die "Unexpected symlink"
if [[ -f terraform.tfstate ]]; then
  [[ -f .recovery/approved-account && "$(cat .recovery/approved-account)" == "$account/$vpc" ]] || die "Existing state not created by this recovery script"
fi
[[ "$(aws sts get-caller-identity --query Account --output text)" == "$account" ]] || die "Wrong AWS account"
aws ec2 describe-vpcs --vpc-ids "$vpc" --output json |
  jq -e --arg n "$prefix-vpc" '.Vpcs|length==1 and .[0].CidrBlock=="10.40.0.0/16" and any(.[0].Tags[]; .Key=="Name" and .Value==$n)' >/dev/null || die "VPC mismatch"
aws ec2 describe-instances --instance-ids "$server" "$agent" --output json |
  jq -e --arg v "$vpc" --arg server "$server" --arg agent "$agent" --arg public "$public" --arg private "$private" --arg prefix "$prefix" '
    [.Reservations[].Instances[]] as $i | ($i|length)==2
    and any($i[]; .InstanceId==$server and .VpcId==$v and .SubnetId==$public and .InstanceType=="t3.medium" and any(.Tags[]; .Key=="Name" and .Value==($prefix+"-k3s-server")))
    and any($i[]; .InstanceId==$agent and .VpcId==$v and .SubnetId==$private and .InstanceType=="t3.medium" and any(.Tags[]; .Key=="Name" and .Value==($prefix+"-k3s-agent")))
  ' >/dev/null || die "Instance mismatch"
aws ec2 describe-subnets --subnet-ids "$public" "$private" --output json |
  jq -e --arg v "$vpc" --arg pub "$public" --arg priv "$private" '
    .Subnets as $s | ($s|length)==2 and any($s[]; .SubnetId==$pub and .VpcId==$v and .CidrBlock=="10.40.1.0/24") and any($s[]; .SubnetId==$priv and .VpcId==$v and .CidrBlock=="10.40.2.0/24")
  ' >/dev/null || die "Subnet mismatch"
groups="$(aws ec2 describe-security-groups --group-ids "$web" "$cluster" "$default_sg" --output json)"
jq -e --arg v "$vpc" --arg web "$web" --arg cluster "$cluster" --arg default "$default_sg" --arg prefix "$prefix" '
  .SecurityGroups as $s | ($s|length)==3 and all($s[]; .VpcId==$v)
  and any($s[]; .GroupId==$web and .GroupName==($prefix+"-web-sg"))
  and any($s[]; .GroupId==$cluster and .GroupName==($prefix+"-cluster-sg"))
  and any($s[]; .GroupId==$default and .GroupName=="default")
' <<<"$groups" >/dev/null || die "Security group mismatch"
cidr="$(jq -er --arg web "$web" '[.SecurityGroups[]|select(.GroupId==$web)|.IpPermissions[]|select(.IpProtocol=="tcp" and .FromPort==22 and .ToPort==22)|.IpRanges[].CidrIp] | select(length==1) | .[0]' <<<"$groups")" || die "Expected exactly one existing SSH CIDR"
[[ "$cidr" =~ ^[0-9]+(\.[0-9]+){3}/32$ ]] || die "Unexpected SSH CIDR"
aws ec2 describe-route-tables --route-table-ids "$public_rt" "$private_rt" --output json |
  jq -e --arg v "$vpc" --arg pub "$public" --arg priv "$private" --arg pubrt "$public_rt" --arg privrt "$private_rt" --arg igw "$igw" --arg nat "$nat" '
    .RouteTables as $r | ($r|length)==2 and all($r[]; .VpcId==$v)
    and any($r[]; .RouteTableId==$pubrt and any(.Associations[]; .SubnetId==$pub) and any(.Routes[]; .DestinationCidrBlock=="0.0.0.0/0" and .GatewayId==$igw))
    and any($r[]; .RouteTableId==$privrt and any(.Associations[]; .SubnetId==$priv) and any(.Routes[]; .DestinationCidrBlock=="0.0.0.0/0" and .NatGatewayId==$nat))
  ' >/dev/null || die "Route table mismatch"
aws ec2 describe-addresses --allocation-ids "$server_eip" "$nat_eip" --output json |
  jq -e --arg prefix "$prefix" --arg s "$server_eip" --arg n "$nat_eip" '
    .Addresses as $a | ($a|length)==2 and any($a[]; .AllocationId==$s and any(.Tags[]; .Key=="Name" and .Value==($prefix+"-server-eip"))) and any($a[]; .AllocationId==$n and any(.Tags[]; .Key=="Name" and .Value==($prefix+"-nat-eip")))
  ' >/dev/null || die "Elastic IP mismatch"
aws ec2 describe-internet-gateways --internet-gateway-ids "$igw" --output json |
  jq -e --arg v "$vpc" '.InternetGateways|length==1 and any(.[0].Attachments[]; .VpcId==$v)' >/dev/null || die "IGW mismatch"
aws ec2 describe-nat-gateways --nat-gateway-ids "$nat" --output json |
  jq -e --arg v "$vpc" --arg s "$public" '.NatGateways|length==1 and .[0].VpcId==$v and .[0].SubnetId==$s and .[0].State=="available"' >/dev/null || die "NAT mismatch"
for bucket in "$prefix-backups-$account" "$prefix-files-$account"; do
  aws s3api head-bucket --bucket "$bucket" --expected-bucket-owner "$account" >/dev/null || die "Expected bucket not accessible"
done
aws ecr describe-repositories --repository-names "$prefix-app" >/dev/null || die "Expected repository missing"
aws ecr get-lifecycle-policy --repository-name "$prefix-app" >/dev/null || die "Expected ECR lifecycle missing"
# Recover the existing public key without printing it; never use a private key as an import ID.
pubkey="$(aws ec2 describe-key-pairs --key-names "$prefix-key" --include-public-key --query 'KeyPairs[0].PublicKey' --output text 2>.recovery/key-read.log || true)"
if [[ ! "$pubkey" =~ ^(ssh-rsa|ssh-ed25519|ecdsa-sha2-) ]]; then
  if [[ -f "$HOME/.ssh/$prefix.pub" ]]; then pubkey="$(cat "$HOME/.ssh/$prefix.pub")"; fi
fi
[[ "$pubkey" =~ ^(ssh-rsa|ssh-ed25519|ecdsa-sha2-) ]] || die "Original public SSH key could not be read; locate the project .pub file"
jq -n --arg prefix "$prefix" --arg key "$pubkey" --arg cidr "$cidr" \
  '{prefix:$prefix,region:"us-east-1",vpc_cidr:"10.40.0.0/16",instance_type:"t3.medium",instance_profile:"LabInstanceProfile",backup_retention_days:7,ssh_public_key:$key,my_ip_cidr:$cidr}' > recovery.auto.tfvars.json
unset pubkey cidr
echo "$account/$vpc" > .recovery/approved-account
echo "Verified project account, VPC, EC2, route tables, EIPs, groups, buckets and ECR."
# Keep providers in /tmp; local state stays in the persistent, dedicated home checkout.
if ! terraform init -input=false -lockfile=readonly >.recovery/init.log 2>&1; then
  die "Terraform init failed; private log .recovery/init.log (do not paste unredacted logs)"
fi
[[ "$(terraform workspace show)" == default ]] || die "Unexpected workspace"
if [[ -f terraform.tfstate ]]; then cp -p terraform.tfstate ".recovery/pre-import-$(date -u +%Y%m%dT%H%M%S).tfstate"; fi
imports=0
skipped=0
import_one() {
  local address="$1" id="$2"
  if [[ -f terraform.tfstate ]] && terraform state list | grep -Fxq "$address"; then
    echo "Already in recovery state: $address"
    ((skipped+=1))
    return
  fi
  # Import logs sometimes contain secret values (including the random_password import ID).
  # Save them privately, never display them or use set -x.
  if terraform import -input=false -lock-timeout=30s "$address" "$id" >".recovery/import-$((imports+skipped+1)).log" 2>&1; then
    echo "Imported: $address"
    ((imports+=1))
  else
    die "Import failed for $address. Prior imports are preserved; do not apply. Private diagnostic log is in .recovery/"
  fi
}
import_one aws_vpc.main "$vpc"
import_one aws_default_security_group.default "$default_sg"
import_one aws_internet_gateway.main "$igw"
import_one aws_subnet.public "$public"
import_one aws_subnet.private "$private"
import_one aws_eip.nat "$nat_eip"
import_one aws_nat_gateway.main "$nat"
import_one aws_route_table.public "$public_rt"
import_one aws_route_table.private "$private_rt"
import_one aws_route_table_association.public "$public/$public_rt"
import_one aws_route_table_association.private "$private/$private_rt"
import_one aws_security_group.web "$web"
import_one aws_security_group.cluster "$cluster"
import_one aws_key_pair.main "$prefix-key"
import_one aws_instance.server "$server"
import_one aws_instance.agent "$agent"
import_one aws_eip.server "$server_eip"
import_one aws_ecr_repository.app "$prefix-app"
import_one aws_ecr_lifecycle_policy.app "$prefix-app"
for name in db/root_password db/admin_password db/app_rw_password db/app_ro_password db/backup_password app/secret_key; do
  import_one "aws_ssm_parameter.secret[\"$name\"]" "/$prefix/$name"
done

# Attempt to reconstruct the exact existing k3s bootstrap token locally from both EC2 user-data documents.
# Do NOT print decoded user data, token, state, plan JSON, or private import logs.
read_token() {
  aws ec2 describe-instance-attribute --instance-id "$1" --attribute userData --query 'UserData.Value' --output text 2>/dev/null |
    base64 -d 2>/dev/null |
    sed -n "s/.*K3S_TOKEN='\([^']*\)'.*/\1/p"
}
token1="$(read_token "$server" || true)"
token2="$(read_token "$agent" || true)"
if [[ "$token1" =~ ^[A-Za-z0-9]{48}$ && "$token1" == "$token2" ]]; then
  import_one random_password.k3s_token "$token1"
else
  echo "NOTICE: bootstrap token could not be reconstructed safely; no replacement allowed. Token state pending."
fi
unset token1 token2

echo "Imported this run: $imports; previously imported: $skipped"
echo "=== State addresses (no values) ==="
terraform state list
echo "=== Review-only Terraform plan ==="
echo "Existing buckets are represented by Terraform-only terraform_data entries; they remain pending until separately reviewed."
set +e
terraform plan -input=false -lock-timeout=30s -detailed-exitcode -out=.recovery/review.tfplan >.recovery/plan.log 2>&1
result=$?
set -e
if [[ "$result" != 0 && "$result" != 2 ]]; then
  die "Plan failed. Private log .recovery/plan.log; do not apply."
fi
terraform show -json .recovery/review.tfplan |
  jq '{changes:[.resource_changes[]? | select(.change.actions!=["no-op"] and .mode=="managed") | {address,actions:.change.actions,replace_paths:(.change.replace_paths//[])}],counts:{create:[.resource_changes[]?|select(.mode=="managed" and (.change.actions|index("create")))]|length,update:[.resource_changes[]?|select(.mode=="managed" and (.change.actions|index("update")))]|length,delete:[.resource_changes[]?|select(.mode=="managed" and (.change.actions|index("delete")))]|length}}'
echo "READ-ONLY RECOVERY PLAN COMPLETE. No AWS resources created, modified, or deleted. Do not apply this plan."
