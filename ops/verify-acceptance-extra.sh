#!/usr/bin/env bash
# CSS4003 acceptance drills. Only the named lab account, existing cluster and app.
# Never output credentials, never destroy infrastructure, never modify production rows.
set +x
set -euo pipefail
umask 077
export AWS_PAGER="" AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1
PREFIX=dv-takahindangen-rick-8477
SERVER=i-0f8da37e1915d27f0
NS=printing-queue
K=(k3s kubectl)
k() { "${K[@]}" -n "$NS" "$@"; }
die() { echo "STOP: $*" >&2; exit 1; }
auth() { [[ "$(aws sts get-caller-identity --query Account --output text)" == 851725525180 ]] || die "Wrong AWS account"; }
remote_auth() {
  auth
  "${K[@]}" get node "$PREFIX-server" "$PREFIX-agent" >/dev/null
  k rollout status deployment/app --timeout=90s
  k wait --for=condition=Ready pod/mysql-0 --timeout=60s
}
remote() {
  auth
  [[ "$(aws ec2 describe-instances --instance-ids "$SERVER" --query 'Reservations[0].Instances[0].Tags[?Key==`Name`]|[0].Value' --output text)" == "$PREFIX-k3s-server" ]] || die "Wrong server"
  b=$(base64 -w0 "$0")
  cmd=$(aws ssm send-command --instance-ids "$SERVER" --document-name AWS-RunShellScript --comment "CSS4003 authorized acceptance drill $1" \
    --parameters "$(jq -nc --arg b "$b" --arg m "$1" '{executionTimeout:["600"],commands:["set -eu","umask 077","tmp=$(mktemp -d)","trap '\''rm -rf \"$tmp\"'\'' EXIT",("printf %s "+$b+" | base64 -d > \"$tmp/check.sh\""),("bash \"$tmp/check.sh\" "+$m)]}')" \
    --query Command.CommandId --output text)
  [[ "$cmd" =~ ^[0-9a-f-]{36}$ ]] || die "Invalid command id"
  echo "SSM command: $cmd"
  for _ in $(seq 1 105); do
    result=$(aws ssm get-command-invocation --command-id "$cmd" --instance-id "$SERVER" --output json 2>/dev/null || true)
    if [[ -n "$result" ]]; then
      status=$(jq -r '.Status' <<< "$result")
      case "$status" in
        Success|Failed|Cancelled|TimedOut)
          jq -r '.Status,.StandardOutputContent,.StandardErrorContent' <<< "$result"
          [[ "$status" == Success ]]; return ;;
      esac
    fi
    sleep 6
  done
  die "SSM still running: $cmd"
}
case "${1:-}" in
  --db) remote --remote-db ;;
  --rotate) remote --remote-rotate ;;
  --node-drill) remote --remote-node-drill ;;
  --remote-db)
    remote_auth
    echo "=== EXACT LEAST PRIVILEGE AND PASSWORD POLICY ==="
    k exec -i mysql-0 -- bash -s <<'MYSQL'
set -euo pipefail
root() { MYSQL_PWD="$(cat /run/secrets/db/root_password)" mysql -uroot --protocol=socket -Nse "$1"; }
db() {
  local user="$1" file="$2" stmt="$3"
  MYSQL_PWD="$(cat "/run/secrets/db/$file")" mysql --protocol=tcp -h127.0.0.1 -u"$user" --connect-timeout=5 -Nse "$stmt" campus
}
admin="$(root "SELECT user FROM mysql.user WHERE user IN ('admin','db_admin') LIMIT 1")"
[[ "$admin" == admin || "$admin" == db_admin ]] || { echo "Admin account name not detected"; exit 1; }
table="css4003_test_$(date +%s)_$RANDOM"
policy_user="css4003_policy_$RANDOM"
root_cleanup() { root "DROP TABLE IF EXISTS campus.$table; DROP USER IF EXISTS '$policy_user'@'localhost'" >/dev/null 2>&1 || true; }
trap root_cleanup EXIT
db "$admin" admin_password "CREATE TABLE campus.$table (id INT PRIMARY KEY)" >/dev/null
echo "PASS: admin can create isolated scratch table"
if output=$(db app_ro app_ro_password "INSERT INTO campus.$table VALUES (1)" 2>&1); then
  echo "FAIL: app_ro INSERT allowed on scratch table"; exit 1
elif grep -Eq 'ERROR (1142|1044|1143)' <<< "$output"; then
  echo "PASS: app_ro INSERT denied"
else
  echo "FAIL: app_ro INSERT denial not established"; exit 1
fi
db app_rw app_rw_password "INSERT INTO campus.$table VALUES (2); UPDATE campus.$table SET id=3 WHERE id=2; DELETE FROM campus.$table WHERE id=3" >/dev/null
echo "PASS: app_rw scratch INSERT/UPDATE/DELETE"
if output=$(db app_rw app_rw_password "DROP TABLE campus.$table" 2>&1); then
  echo "FAIL: app_rw DROP allowed on scratch table"; exit 1
elif grep -Eq 'ERROR (1142|1044|1143)' <<< "$output"; then
  echo "PASS: app_rw DROP TABLE denied"
else
  echo "FAIL: app_rw DROP denial not established"; exit 1
fi
db "$admin" admin_password "DROP TABLE campus.$table" >/dev/null
echo "PASS: admin DDL; scratch table removed"
root "SHOW VARIABLES LIKE 'validate_password.%'"
if output=$(root "CREATE USER '$policy_user'@'localhost' IDENTIFIED BY 'weak'" 2>&1); then
  echo "FAIL: DB accepted weak scratch credential"; exit 1
elif grep -q 'ERROR 1819' <<<"$output"; then
  echo "PASS: MySQL rejected weak password with ERROR 1819"
else
  echo "FAIL: password rejection unverified"; exit 1
fi
MYSQL
    pod=$(k get pods -l app.kubernetes.io/name=app -o json | jq -r '[.items[]|select(.metadata.deletionTimestamp==null and any(.status.conditions[]?;.type=="Ready" and .status=="True"))][0].metadata.name')
    k exec "$pod" -- python -c '
import json,urllib.request
for label,pw in [("weak","weak"),("strong no symbol","Css4003DemoPass1234")]:
  req=urllib.request.Request("http://127.0.0.1:8000/api/admin/check-password",data=json.dumps({"password":pw}).encode(),headers={"Content-Type":"application/json"})
  with urllib.request.urlopen(req,timeout=5) as r:
    result=json.loads(r.read()); print(label,result); assert result["ok"] == (label=="strong no symbol")
'
    echo "DB ACCEPTANCE CHECKS COMPLETE"
    ;;
  --remote-rotate)
    remote_auth
    # No concurrent deploy or other password rotation. Two MySQL passwords coexist
    # while old pods terminate; old password discarded only after health check.
    [[ "$(k get deploy app -o jsonpath='{.status.readyReplicas}')" -ge 2 ]] || die "Need two ready replicas"
    old=$(aws ssm get-parameter --name "/$PREFIX/db/app_rw_password" --with-decryption --query Parameter.Value --output text)
    old_db=$(k get secret db-secrets -o jsonpath='{.data.app_rw_password}' | base64 -d)
    old_app=$(k get secret app-secrets -o jsonpath='{.data.db_password}' | base64 -d)
    [[ "$old" == "$old_db" && "$old" == "$old_app" ]] || die "Existing secret mismatch"
    unset old_db old_app
    new=$(python3 -c 'import secrets; print("Aa1"+secrets.token_hex(24))')
    sql() {
      k exec -i mysql-0 -- bash -c 'export MYSQL_PWD="$(cat /run/secrets/db/root_password)"; exec mysql -uroot --protocol=socket' 
    }
    write_k8s() {
      local value="$1" encoded
      encoded=$(printf %s "$value" | base64 -w0)
      jq -n --arg d "$encoded" '{data:{app_rw_password:$d}}' | k patch secret db-secrets --type merge --patch-file /dev/stdin >/dev/null
      jq -n --arg d "$encoded" '{data:{db_password:$d}}' | k patch secret app-secrets --type merge --patch-file /dev/stdin >/dev/null
    }
    write_ssm() { aws ssm put-parameter --name "/$PREFIX/db/app_rw_password" --type SecureString --value "$1" --overwrite --query Version --output text; }
    tmp=$(mktemp -d)
    pid=""
    switched=0
    committed=0
    cleanup() {
      rc=$?
      if [[ -n "$pid" ]]; then touch "$tmp/stop"; wait "$pid" || true; fi
      if (( switched && !committed )); then
        echo "Rotation did not finish; old MySQL password retained. Restoring old SSM and Kubernetes values."
        write_ssm "$old" >/dev/null || echo "SSM restoration requires manual check"
        write_k8s "$old" || echo "Kubernetes secret restoration requires manual check"
        k rollout restart deploy/app >/dev/null || true
        k rollout status deploy/app --timeout=180s || true
      fi
      unset old new
      rm -rf "$tmp"
      exit "$rc"
    }
    trap cleanup EXIT
    ip=$(k get svc app -o jsonpath='{.spec.clusterIP}')
    curl -fsS --max-time 8 "http://$ip/readyz" >/dev/null
    printf "ALTER USER 'app_rw'@'%%' IDENTIFIED BY '%s' RETAIN CURRENT PASSWORD;\n" "$new" | sql >/dev/null
    switched=1
    echo "MySQL dual-password transition established"
    version=$(write_ssm "$new")
    echo "SSM parameter new version=$version"
    write_k8s "$new"
    : > "$tmp/probes"
    (
      while [[ ! -e "$tmp/stop" ]]; do
        code=$(curl -s --max-time 4 -o /dev/null -w '%{http_code}' "http://$ip/readyz" || true)
        printf '%s\n' "${code:-000}" >> "$tmp/probes"
        sleep 1
      done
    ) &
    pid=$!
    k rollout restart deployment/app
    k rollout status deployment/app --timeout=240s
    mapfile -t pods < <(k get pods -l app.kubernetes.io/name=app -o json | jq -r '.items[]|select(.metadata.deletionTimestamp==null and any(.status.conditions[]?;.type=="Ready" and .status=="True"))|.metadata.name')
    (( ${#pods[@]} >= 2 )) || die "Need >=2 ready replicas"
    for pod in "${pods[@]}"; do
      value=$(k exec "$pod" -- cat /run/secrets/app/db_password)
      [[ "$value" == "$new" ]] || die "Pod did not receive updated secret"
      unset value
      k exec "$pod" -- python -c 'import json,urllib.request; d=json.load(urllib.request.urlopen("http://127.0.0.1:8000/readyz",timeout=10)); assert d["ready"]; print("PASS: rotated secret pod readiness",d)'
    done
    touch "$tmp/stop"; wait "$pid"; pid=""
    total=$(awk 'END{print NR+0}' "$tmp/probes")
    failed=$(awk '$0!="200"{x++}END{print x+0}' "$tmp/probes")
    echo "Rolling secret restart probes: total=$total failed=$failed"
    # All pods are confirmed using the new password; now retire the secondary.
    printf "ALTER USER 'app_rw'@'%%' DISCARD OLD PASSWORD;\n" | sql >/dev/null
    committed=1
    curl -fsS --max-time 8 "http://$ip/readyz"
    echo
    echo "APP PASSWORD ROTATION VERIFIED: both SSM and app pods use new password"
    [[ "$total" -ge 1 && "$failed" == 0 ]] && echo "ZERO FAILED READINESS PROBES" || echo "Zero-failure readiness not established"
    ;;
  --remote-node-drill)
    remote_auth
    # Only application pods on the server are drained. No database, node-local
    # observability PVC, control plane or VM is stopped; scope is reported.
    node="$PREFIX-server"
    [[ "$("${K[@]}" get node "$node" -o jsonpath='{.spec.unschedulable}')" != true ]] || die "Server already cordoned"
    [[ "$(k get deploy app -o jsonpath='{.status.readyReplicas}')" == 2 ]] || die "Wait for HPA baseline of two"
    ip=$(k get svc app -o jsonpath='{.spec.clusterIP}')
    curl -fsS --max-time 8 "http://$ip/readyz" >/dev/null
    tmp=$(mktemp -d)
    pid=""
    cleanup() {
      [[ -z "$pid" ]] || { touch "$tmp/stop"; wait "$pid" || true; }
      "${K[@]}" uncordon "$node" >/dev/null 2>&1 || true
      rm -rf "$tmp"
    }
    trap cleanup EXIT
    k get pods -l app.kubernetes.io/name=app -o wide
    : > "$tmp/probes"
    (
      while [[ ! -e "$tmp/stop" ]]; do
        code=$(curl -s --max-time 4 -o /dev/null -w '%{http_code}' "http://$ip/readyz" || true)
        printf '%s\n' "${code:-000}" >> "$tmp/probes"
        sleep 1
      done
    ) &
    pid=$!
    "${K[@]}" cordon "$node"
    "${K[@]}" drain "$node" --pod-selector=app.kubernetes.io/name=app --ignore-daemonsets --delete-emptydir-data --timeout=180s
    k rollout status deploy/app --timeout=180s
    k get pods -l app.kubernetes.io/name=app -o wide
    ready_on_agent=$(k get pods -l app.kubernetes.io/name=app -o json | jq --arg n "$PREFIX-agent" '[.items[]|select(.metadata.deletionTimestamp==null and .spec.nodeName==$n and any(.status.conditions[]?;.type=="Ready" and .status=="True"))]|length')
    touch "$tmp/stop"; wait "$pid"; pid=""
    total=$(awk 'END{print NR+0}' "$tmp/probes")
    failed=$(awk '$0!="200"{x++}END{print x+0}' "$tmp/probes")
    "${K[@]}" uncordon "$node"
    echo "Scoped drain: ready app pods on agent=$ready_on_agent probes=$total failed=$failed"
    (( ready_on_agent >= 2 && total>0 && failed==0 )) || die "Scoped failover not verified"
    echo "APP-SCOPED NODE DRAIN VERIFIED; server uncordoned. Not a VM outage or full DB HA test."
    ;;
  *) die "Run with --db, --rotate, or --node-drill from authenticated CloudShell; do not run concurrently with CD." ;;
esac
