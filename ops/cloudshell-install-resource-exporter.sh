#!/usr/bin/env bash
# CloudShell runner: package only monitoring scripts/manifests and execute on the verified server.
set +x
set -euo pipefail
umask 077
export AWS_PAGER="" AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[[ $# == 1 && "$1" == --apply ]] || { echo "Usage: $0 --apply"; exit 2; }
[[ "$(aws sts get-caller-identity --query Account --output text)" == 851725525180 ]]
SERVER=i-0f8da37e1915d27f0
[[ "$(aws ec2 describe-instances --instance-ids "$SERVER" --query 'Reservations[0].Instances[0].Tags[?Key==`Name`]|[0].Value' --output text)" == dv-takahindangen-rick-8477-k3s-server ]]
cd "$ROOT"
payload=$(tar czf - ops/install-monitoring.sh ops/install-resource-exporter.sh ops/verify-monitoring.sh ops/verify-resource-alert.sh k8s/monitoring | base64 -w0)
cmd=$(aws ssm send-command --instance-ids "$SERVER" --document-name AWS-RunShellScript --comment "CSS4003 resource metrics and alert drill" \
 --parameters "$(jq -nc --arg p "$payload" '{executionTimeout:["600"],commands:["set -eu","umask 077","tmp=$(mktemp -d)","trap '\''rm -rf \"$tmp\"'\'' EXIT",("printf %s "+$p+" | base64 -d | tar xzf - -C \"$tmp\""),"bash \"$tmp/ops/install-resource-exporter.sh\" --apply","bash \"$tmp/ops/verify-resource-alert.sh\" --drill"]}')" \
 --query Command.CommandId --output text)
[[ "$cmd" =~ ^[0-9a-f-]{36}$ ]]
echo "SSM command: $cmd"
for _ in $(seq 1 105); do
 result=$(aws ssm get-command-invocation --command-id "$cmd" --instance-id "$SERVER" --output json 2>/dev/null || true)
 if [[ -n "$result" ]]; then
  status=$(jq -r '.Status' <<< "$result")
  case "$status" in
   Success|Failed|Cancelled|TimedOut) jq -r '.Status,.StandardOutputContent,.StandardErrorContent' <<< "$result"; [[ "$status" == Success ]]; exit ;;
  esac
 fi
 sleep 6
done
echo "SSM still running: $cmd"; exit 1
