#!/usr/bin/env bash
# CSS4003 live acceptance checks: exact project only; never read or print credentials.
set +x
set -euo pipefail
umask 077
export AWS_PAGER="" AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1
PREFIX=dv-takahindangen-rick-8477
SERVER=i-0f8da37e1915d27f0
ACCOUNT=851725525180
NS=printing-queue
K=(k3s kubectl)
k() { "${K[@]}" -n "$NS" "$@"; }
die() { echo "STOP: $*" >&2; exit 1; }
auth() {
  [[ "$(aws sts get-caller-identity --query Account --output text)" == "$ACCOUNT" ]] || die "Wrong AWS account"
}
remote_auth() {
  auth
  "${K[@]}" get node "$PREFIX-server" "$PREFIX-agent" >/dev/null
  k rollout status deployment/app --timeout=90s
  k wait --for=condition=Ready pod/mysql-0 --timeout=60s
}
cloud_run() {
  auth
  [[ "$(aws ec2 describe-instances --instance-ids "$SERVER" --query 'Reservations[0].Instances[0].Tags[?Key==`Name`]|[0].Value' --output text)" == "$PREFIX-k3s-server" ]] || die "Wrong server"
  local_payload=$(base64 -w0 "$0")
  cmd=$(aws ssm send-command --instance-ids "$SERVER" --document-name AWS-RunShellScript \
    --comment "CSS4003 bounded acceptance check $1" \
    --parameters "$(jq -nc --arg b "$local_payload" --arg mode "$1" '{executionTimeout:["420"],commands:["set -eu","umask 077","tmp=$(mktemp -d)","trap '\''rm -rf \"$tmp\"'\'' EXIT",("printf %s "+$b+" | base64 -d > \"$tmp/check.sh\""),("bash \"$tmp/check.sh\" "+$mode)]}')" \
    --query Command.CommandId --output text)
  [[ "$cmd" =~ ^[0-9a-f-]{36}$ ]] || die "Invalid command ID"
  echo "SSM command: $cmd"
  for _ in $(seq 1 70); do
    result=$(aws ssm get-command-invocation --command-id "$cmd" --instance-id "$SERVER" --output json 2>/dev/null || true)
    if [[ -n "$result" ]]; then
      status=$(jq -r .Status <<<"$result")
      case "$status" in
        Success|Failed|Cancelled|TimedOut)
          jq -r '.Status, .StandardOutputContent, .StandardErrorContent' <<<"$result"
          [[ "$status" == Success ]]; return ;;
      esac
    fi
    sleep 6
  done
  die "SSM still running; inspect $cmd"
}
case "${1:-}" in
  --checks)
    auth
    echo "=== EC2 NETWORK AND IMAGE ==="
    aws ec2 describe-instances --instance-ids "$SERVER" i-0792c0b047c342a8f --query 'Reservations[].Instances[].{ID:InstanceId,PublicIPv4:PublicIpAddress,State:State.Name}' --output table
    aws ec2 describe-security-groups --group-ids sg-003eb9a63c5b6bb2c sg-0745cd900cea05120 --query 'SecurityGroups[].{Name:GroupName,Ingress:IpPermissions[].{Protocol:IpProtocol,From:FromPort,To:ToPort,IPv4:IpRanges[].CidrIp,Groups:UserIdGroupPairs[].GroupId}}' --output json
    aws ecr describe-images --repository-name "$PREFIX-app" --query 'imageDetails[].{Tags:imageTags,Digest:imageDigest,CompressedBytes:imageSizeInBytes}' --output table
    cloud_run --remote-checks
    ;;
  --load)
    cloud_run --remote-load
    ;;
  --remote-checks)
    remote_auth
    echo "=== ACTIVE APP ==="
    k get pods -l app.kubernetes.io/name=app -o wide
    k get svc mysql -o json | jq '{type:.spec.type,clusterIP:.spec.clusterIP,ports:[.spec.ports[].port]}'
    k get networkpolicy mysql-allow-clients -o json | jq '{policyTypes:.spec.policyTypes,ingress:.spec.ingress}'
    mapfile -t pods < <(k get pods -l app.kubernetes.io/name=app -o json | jq -r '.items[]|select(.metadata.deletionTimestamp==null and any(.status.conditions[]?;.type=="Ready" and .status=="True"))|.metadata.name')
    [[ "${#pods[@]}" -ge 2 ]] || die "Two ready replicas required"
    for pod in "${pods[@]}"; do
      k exec "$pod" -- id
      k exec "$pod" -- python -c 'import urllib.request,json; d=json.load(urllib.request.urlopen("http://127.0.0.1:8000/info",timeout=5)); print(json.dumps(d)); assert d["storage_backend"]=="s3" and d["db_engine"]=="mysql"'
      k exec "$pod" -- python -c 'import urllib.request,json; d=json.load(urllib.request.urlopen("http://127.0.0.1:8000/readyz",timeout=10)); print(json.dumps(d)); assert d["ready"]'
    done
    echo "=== DATABASE GRANT CHECKS (zero-row updates only) ==="
    k exec -i mysql-0 -- bash -s <<'MYSQL'
set -euo pipefail
db() {
  local user="$1"; shift
  MYSQL_PWD="$(cat "/run/secrets/db/${user}_password")" mysql --protocol=tcp -h127.0.0.1 -u"$user" --connect-timeout=5 -Nse "$1" campus
}
denied() {
  local user="$1" stmt="$2" output
  if output=$(db "$user" "$stmt" 2>&1); then
    echo "FAIL: $user unexpectedly authorized" >&2; exit 1
  elif grep -Eq 'ERROR (1142|1044|1143)' <<< "$output"; then
    echo "PASS: $user privilege denied"
  else
    echo "FAIL: $user test did not prove permission denial" >&2; exit 1
  fi
}
for user in app_ro app_rw backup; do
  db "$user" 'SELECT COUNT(*) FROM campus.print_jobs' >/dev/null
  echo "PASS: $user SELECT"
done
db app_rw 'START TRANSACTION; UPDATE campus.print_jobs SET id=id WHERE 1=0; ROLLBACK' >/dev/null
echo "PASS: app_rw UPDATE permission (zero rows changed)"
denied app_ro 'UPDATE campus.print_jobs SET id=id WHERE 1=0'
denied backup 'UPDATE campus.print_jobs SET id=id WHERE 1=0'
denied app_rw 'SELECT user FROM mysql.user LIMIT 0'
denied app_ro 'SELECT user FROM mysql.user LIMIT 0'
denied backup 'SELECT user FROM mysql.user LIMIT 0'
MYSQL
    echo "=== SECRET SYNC (values never printed) ==="
    for key in root_password admin_password app_rw_password app_ro_password backup_password; do
      expected=$(aws ssm get-parameter --name "/$PREFIX/db/$key" --with-decryption --query Parameter.Value --output text)
      actual=$(k get secret db-secrets -o json | jq -er --arg key "$key" '.data[$key]' | base64 -d)
      [[ "$expected" == "$actual" && "${#actual}" -ge 15 ]] || die "Mismatch or policy violation for $key"
      unset expected actual
      echo "PASS: $key matches SSM and policy"
    done
    expected=$(aws ssm get-parameter --name "/$PREFIX/app/secret_key" --with-decryption --query Parameter.Value --output text)
    actual=$(k get secret app-secrets -o jsonpath='{.data.secret_key}' | base64 -d)
    [[ "$expected" == "$actual" && "${#actual}" -ge 15 ]] || die "App secret mismatch"
    unset expected actual
    echo "PASS: application signing secret matches SSM"
    echo "=== NETWORKPOLICY ACTIVE DENIAL ==="
    k exec "${pods[0]}" -- python -c 'import socket; s=socket.create_connection(("mysql",3306),5); s.close(); print("PASS: allowed app pod connects to MySQL")'
    checkpod="css4003-net-test-$(date +%s)"
    trap 'k delete pod "$checkpod" --ignore-not-found --wait=false >/dev/null 2>&1 || true' EXIT
    image=$(k get deploy app -o jsonpath='{.spec.template.spec.containers[0].image}')
    jq -n --arg name "$checkpod" --arg image "$image" '{
      apiVersion:"v1",kind:"Pod",metadata:{name:$name,labels:{purpose:"css4003-net-test"}},
      spec:{restartPolicy:"Never",activeDeadlineSeconds:75,automountServiceAccountToken:false,imagePullSecrets:[{name:"ecr-pull"}],
      securityContext:{runAsNonRoot:true,runAsUser:10001,seccompProfile:{type:"RuntimeDefault"}},
      containers:[{name:"probe",image:$image,imagePullPolicy:"IfNotPresent",
      command:["python","-c"],args:["import socket,sys; addr=socket.gethostbyname(\"mysql\"); print(\"DNS resolved\",addr); s=socket.socket(); s.settimeout(5); rc=s.connect_ex((addr,3306)); print(\"connect_ex\",rc); sys.exit(0 if rc in (110,111,113) else 1)"],
      resources:{requests:{cpu:"10m",memory:"32Mi"},limits:{cpu:"100m",memory:"64Mi"}},securityContext:{allowPrivilegeEscalation:false,readOnlyRootFilesystem:true,capabilities:{drop:["ALL"]}}}]}}' | k create -f -
    for _ in $(seq 1 30); do
      phase=$(k get pod "$checkpod" -o jsonpath='{.status.phase}')
      [[ "$phase" == Succeeded || "$phase" == Failed ]] && break
      sleep 3
    done
    k logs "$checkpod"
    [[ "$phase" == Succeeded ]] || die "Network denial unverified"
    echo "PASS: unlabeled pod cannot connect to MySQL"
    k delete pod "$checkpod" --wait=false >/dev/null
    trap - EXIT
    echo "LIVE ACCEPTANCE CHECKS PASSED"
    ;;
  --remote-load)
    remote_auth
    ip=$(k get svc app -o jsonpath='{.spec.clusterIP}')
    [[ "$ip" =~ ^10\.43\.[0-9]+\.[0-9]+$ ]] || die "Unexpected service IP"
    baseline=$(k get deployment app -o jsonpath='{.status.readyReplicas}')
    [[ "$baseline" == 2 ]] || die "Wait for baseline of two ready replicas"
    echo "=== HPA BASELINE ==="
    k get hpa app
    k top pods -l app.kubernetes.io/name=app
    tmp=$(mktemp -d)
    pid=""
    trap '[[ -z "$pid" ]] || kill "$pid" 2>/dev/null || true; rm -rf "$tmp"' EXIT
    # Bounded /info-only read load inside the cluster. At most 200 requests/s, 100 s.
    python3 - "$ip" > "$tmp/requests.log" <<'PY' &
import concurrent.futures, json, threading, time, urllib.request, sys
url="http://"+sys.argv[1]+"/info"
stop=time.monotonic()+100
def worker():
    ok=failed=0
    while time.monotonic()<stop:
        start=time.monotonic()
        try:
            with urllib.request.urlopen(url, timeout=2) as r:
                r.read()
                if r.status==200: ok+=1
                else: failed+=1
        except Exception: failed+=1
        time.sleep(max(0,0.04-(time.monotonic()-start)))
    return ok,failed
with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
    rows=list(pool.map(lambda _:worker(),range(8)))
print(json.dumps({"http_200":sum(r[0] for r in rows),"failed":sum(r[1] for r in rows),"duration_seconds":100}))
PY
    pid=$!
    max_desired=2
    max_ready=2
    while kill -0 "$pid" 2>/dev/null; do
      data=$(k get hpa app -o json)
      desired=$(jq -r '.status.desiredReplicas//0' <<<"$data")
      ready=$(k get deployment app -o jsonpath='{.status.readyReplicas}')
      jq -c '{current:.status.currentReplicas,desired:.status.desiredReplicas,cpu_percent:.status.currentMetrics[0].resource.current.averageUtilization}' <<<"$data"
      echo "ready=$ready"
      (( desired > max_desired )) && max_desired=$desired || true
      (( ready > max_ready )) && max_ready=$ready || true
      sleep 10
    done
    wait "$pid"
    pid=""
    cat "$tmp/requests.log"
    k get hpa app
    k get pods -l app.kubernetes.io/name=app -o wide
    echo "HPA peak desired=$max_desired peak_ready=$max_ready baseline=$baseline"
    if (( max_ready > baseline )); then echo "HPA SCALE-UP VERIFIED"; else echo "HPA SCALE-UP NOT OBSERVED"; fi
    echo "Load stopped; allow HPA stabilization to return to two replicas. No HPA settings changed."
    ;;
  *)
    die "Run on CloudShell with --checks or --load; do not run concurrent with CD."
    ;;
esac
