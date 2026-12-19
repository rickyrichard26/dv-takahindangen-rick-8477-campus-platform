#!/usr/bin/env bash
# Run via SSM on the existing project k3s server; no credentials in arguments.
set -euo pipefail
export AWS_PAGER=""
if [[ $# != 3 ]]; then
  echo "Usage: deploy-release.sh <ECR image@digest> <full git SHA> <version>" >&2
  exit 2
fi
image="$1"
sha="$2"
version="$3"
account="$(aws sts get-caller-identity --query Account --output text)"
registry="${account}.dkr.ecr.us-east-1.amazonaws.com"
repo="${registry}/dv-takahindangen-rick-8477-app"
[[ "$image" == "$repo:"* ]] && [[ "${image#*@}" =~ ^sha256:[0-9a-f]{64}$ ]]
[[ "$sha" =~ ^[0-9a-f]{40}$ ]]
[[ "$version" =~ ^(sha-[0-9a-f]{7}|v[0-9]+\.[0-9]+\.[0-9]+)$ ]]
[[ "${image%@*}" == "$repo:$sha" || "${image%@*}" == "$repo:$version" ]]
k() { k3s kubectl -n printing-queue "$@"; }
k rollout status deployment/app --timeout=120s
revision="$(k get deployment app -o json | jq -er '.metadata.annotations["deployment.kubernetes.io/revision"]')"
before="$(k get deployment app -o json | jq -c '.spec.template')"
# Refresh the short-lived registry credential on the node. No token appears in SSM output.
aws_token="$(aws ecr get-login-password --region us-east-1)"
k create secret docker-registry ecr-pull --docker-server="$registry" --docker-username=AWS \
  --docker-password="$aws_token" --dry-run=client -o yaml | k apply -f - >/dev/null
unset aws_token
service_ip="$(k get service app -o jsonpath='{.spec.clusterIP}')"
url="http://${service_ip}"
curl --fail --silent --show-error --max-time 5 "$url/readyz" >/dev/null
tmp="$(mktemp -d)"
probe_pid=""
: > "$tmp/probes"
cleanup() {
  if [[ -n "$probe_pid" ]]; then
    touch "$tmp/stop"
    wait "$probe_pid" || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
(
  while [[ ! -f "$tmp/stop" ]]; do
    code="$(curl -s -o /dev/null --max-time 3 -w '%{http_code}' "$url/readyz" || true)"
    printf '%s\n' "${code:-000}" >> "$tmp/probes"
    sleep 0.25
  done
) &
probe_pid=$!
patch="$(jq -nc --arg image "$image" --arg sha "$sha" --arg version "$version" \
  '{spec:{template:{spec:{containers:[{name:"app",image:$image,env:[{name:"GIT_SHA",value:$sha},{name:"APP_VERSION",value:$version}]}]}}}}')"
verify() {
  k rollout status deployment/app --timeout=300s || return 1
  local pods count ip info
  pods="$(k get pods -l app.kubernetes.io/name=app -o json)" || return 1
  count="$(jq '[.items[] | select(.metadata.deletionTimestamp == null) | select(any(.status.conditions[]?; .type=="Ready" and .status=="True"))] | length' <<< "$pods")" || return 1
  [[ "$count" -ge 2 ]] || return 1
  while read -r ip; do
    info="$(curl -fsS --max-time 5 "http://$ip:8000/info")" || return 1
    jq -e --arg sha "$sha" --arg version "$version" '.git_sha==$sha and .version==$version and .storage_backend=="s3" and .db_engine=="mysql"' <<< "$info" >/dev/null || return 1
    jq '{hostname,version,git_sha,storage_backend,db_engine}' <<< "$info"
  done < <(jq -r '.items[] | select(.metadata.deletionTimestamp == null) | select(any(.status.conditions[]?; .type=="Ready" and .status=="True")) | .status.podIP' <<< "$pods")
}
ok=0
if k patch deployment app --type strategic -p "$patch" && verify; then
  ok=1
fi
touch "$tmp/stop"
wait "$probe_pid" || true
probe_pid=""
total="$(awk 'END {print NR+0}' "$tmp/probes")"
failed="$(awk '$0!="200" {n++} END {print n+0}' "$tmp/probes")"
echo "Rollout readiness probes: total=$total failed=$failed"
if [[ "$ok" != 1 || "$total" -lt 1 || "$failed" != 0 ]]; then
  after="$(k get deployment app -o json | jq -c '.spec.template')"
  if [[ "$before" != "$after" ]]; then
    echo "Deployment verification failed; restoring prior revision $revision" >&2
    k rollout undo deployment/app --to-revision="$revision"
    k rollout status deployment/app --timeout=300s
  fi
  exit 1
fi
echo "DEPLOYMENT VERIFIED: $image"
