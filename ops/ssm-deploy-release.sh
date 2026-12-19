#!/usr/bin/env bash
# Runner-side wrapper: select only this project server and pass no AWS keys in Run Command.
set -euo pipefail
export AWS_PAGER=""
export AWS_REGION=us-east-1
if [[ $# != 3 ]]; then
  echo "Usage: ssm-deploy-release.sh <ECR image@digest> <full git SHA> <version>" >&2
  exit 2
fi
image="$1"; sha="$2"; version="$3"
account="$(aws sts get-caller-identity --query Account --output text)"
[[ "$image" == "${account}.dkr.ecr.us-east-1.amazonaws.com/dv-takahindangen-rick-8477-app:"* ]]
[[ "$sha" =~ ^[0-9a-f]{40}$ ]]
[[ "$version" =~ ^(sha-[0-9a-f]{7}|v[0-9]+\.[0-9]+\.[0-9]+)$ ]]
[[ "$image" =~ ^[a-z0-9./:@-]+$ ]]
server="$(aws ec2 describe-instances --region us-east-1 \
  --filters 'Name=tag:Name,Values=dv-takahindangen-rick-8477-k3s-server' 'Name=instance-state-name,Values=running' \
  --query 'Reservations[].Instances[].InstanceId' --output text)"
[[ "$server" =~ ^i-[0-9a-f]+$ ]] || { echo "Expected exactly one running project server" >&2; exit 1; }
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
payload="$(base64 -w0 "$dir/deploy-release.sh")"
params="$(jq -nc --arg payload "$payload" --arg image "$image" --arg sha "$sha" --arg version "$version" \
  '{executionTimeout:["900"],commands:["set -euo pipefail","umask 077","tmp=$(mktemp -d)","trap '\''rm -rf \"$tmp\"'\'' EXIT",("printf %s "+$payload+" | base64 -d > \"$tmp/deploy-release.sh\""),("bash \"$tmp/deploy-release.sh\" "+$image+" "+$sha+" "+$version)]}')"
cmd="$(aws ssm send-command --region us-east-1 --instance-ids "$server" --document-name AWS-RunShellScript \
  --comment "CSS4003 verified release deployment" --parameters "$params" --query Command.CommandId --output text)"
[[ "$cmd" =~ ^[0-9a-f-]{36}$ ]]
echo "SSM command ID: $cmd"
for _ in $(seq 1 95); do
  result="$(aws ssm get-command-invocation --region us-east-1 --command-id "$cmd" --instance-id "$server" --output json 2>/dev/null || true)"
  if [[ -n "$result" ]]; then
    status="$(jq -r '.Status' <<< "$result")"
    case "$status" in
      Success|Failed|Cancelled|TimedOut|Cancelling)
        jq '{Status,StandardOutputContent,StandardErrorContent}' <<< "$result"
        [[ "$status" == Success ]]
        exit ;;
    esac
  fi
  sleep 10
done
echo "Timed out waiting for SSM; inspect command $cmd before rerunning." >&2
exit 1
