#!/usr/bin/env bash
# Restore one CSS4003 S3 dump into a NEW, network-isolated, disposable MySQL pod.
# Never connect to mysql-0, and never reuse production credentials or volumes.
set -euo pipefail
umask 077

if [[ $# -ne 2 || "$1" != --run || ! "$2" =~ ^mysql/campus-[0-9]{8}T[0-9]{6}Z\.sql\.gz$ ]]; then
  echo "Usage: restore-drill.sh --run mysql/campus-YYYYMMDDTHHMMSSZ.sql.gz" >&2
  exit 2
fi
KEY="$2"
PREFIX=dv-takahindangen-rick-8477
REGION=us-east-1
NS=printing-queue
K=(k3s kubectl)

"${K[@]}" get node "${PREFIX}-server" >/dev/null
"${K[@]}" get namespace "$NS" >/dev/null
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
[[ "$ACCOUNT" =~ ^[0-9]{12}$ ]]
BUCKET="$PREFIX-backups-$ACCOUNT"
URI="s3://$BUCKET/$KEY"

tmp=$(mktemp -d)
name="restore-drill-$(date -u +%s)-$RANDOM"
pod_created=0
secret_created=0
policy_created=0
cleanup() {
  rc=$?
  trap - EXIT
  set +e
  if (( pod_created )); then
    "${K[@]}" -n "$NS" delete pod "$name" --wait=true --timeout=90s
    if [[ $? -ne 0 ]]; then
      echo "WARNING: temporary pod cleanup failed; leave its isolation and secret intact." >&2
      rm -rf "$tmp"
      exit 1
    fi
  fi
  if (( secret_created )); then
    "${K[@]}" -n "$NS" delete secret "$name" || rc=1
  fi
  if (( policy_created )); then
    "${K[@]}" -n "$NS" delete networkpolicy "$name" || rc=1
  fi
  rm -rf "$tmp"
  exit "$rc"
}
trap cleanup EXIT

aws s3 cp "$URI" "$tmp/backup.sql.gz" --region "$REGION" --only-show-errors
gzip -t "$tmp/backup.sql.gz"
echo "Validated gzip: $URI"
echo "Compressed bytes: $(wc -c < "$tmp/backup.sql.gz")"
sha256sum "$tmp/backup.sql.gz" | awk '{print "SHA256: " $1}'

# First create a deny-all NetworkPolicy selecting only this new test pod.
cat > "$tmp/policy.yaml" <<YAML
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: $name
  namespace: $NS
spec:
  podSelector:
    matchLabels:
      restore-drill: $name
  policyTypes: [Ingress, Egress]
  ingress: []
  egress: []
YAML
"${K[@]}" create -f "$tmp/policy.yaml"
policy_created=1

python3 -c 'import secrets,string; print("Aa1"+"".join(secrets.choice(string.ascii_letters+string.digits) for _ in range(29)),end="")' > "$tmp/password"
"${K[@]}" -n "$NS" create secret generic "$name" --from-file=password="$tmp/password"
secret_created=1
rm -f "$tmp/password"

# Match the already deployed MySQL version and allocate only emptyDir volumes.
# No Service, no production Secret, no production PVC, no service account token.
cat > "$tmp/pod.yaml" <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: $name
  namespace: $NS
  labels:
    restore-drill: $name
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  nodeSelector:
    kubernetes.io/hostname: $PREFIX-server
  securityContext:
    runAsNonRoot: true
    runAsUser: 999
    runAsGroup: 999
    fsGroup: 999
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: mysql
      image: mysql:8.4.6
      args: ["--innodb-buffer-pool-size=64M", "--skip-networking"]
      env:
        - name: MYSQL_ROOT_PASSWORD_FILE
          value: /run/drill-secret/password
        - name: MYSQL_DATABASE
          value: campus
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop: ["ALL"]
      resources:
        requests:
          cpu: 200m
          memory: 384Mi
        limits:
          cpu: "1"
          memory: 1Gi
      readinessProbe:
        exec:
          command:
            - /bin/bash
            - -c
            - 'test "\$(cat /proc/1/comm)" = mysqld && MYSQL_PWD="\$(cat /run/drill-secret/password)" mysql -uroot --protocol=socket campus -Nse "SELECT 1"'
        initialDelaySeconds: 15
        timeoutSeconds: 5
        periodSeconds: 5
      volumeMounts:
        - name: data
          mountPath: /var/lib/mysql
        - name: run
          mountPath: /var/run/mysqld
        - name: tmp
          mountPath: /tmp
        - name: files
          mountPath: /var/lib/mysql-files
        - name: password
          mountPath: /run/drill-secret
          readOnly: true
  volumes:
    - name: data
      emptyDir:
        sizeLimit: 2Gi
    - name: run
      emptyDir: {}
    - name: tmp
      emptyDir: {}
    - name: files
      emptyDir: {}
    - name: password
      secret:
        secretName: $name
        defaultMode: 0440
YAML
"${K[@]}" create -f "$tmp/pod.yaml"
pod_created=1
"${K[@]}" -n "$NS" wait --for=condition=Ready pod/"$name" --timeout=180s

start=$(date +%s)
gzip -dc "$tmp/backup.sql.gz" | "${K[@]}" -n "$NS" exec -i "$name" -- /bin/bash -c '
  export MYSQL_PWD="$(cat /run/drill-secret/password)"
  exec mysql -uroot --protocol=socket campus
'
row_count=$("${K[@]}" -n "$NS" exec "$name" -- /bin/bash -c '
  export MYSQL_PWD="$(cat /run/drill-secret/password)"
  exec mysql -uroot --protocol=socket campus -Nse "SELECT COUNT(*) FROM print_jobs"
')
[[ "$row_count" =~ ^[0-9]+$ ]]
elapsed=$(( $(date +%s) - start ))
echo "RESTORE VERIFIED: isolated campus.print_jobs row count=$row_count"
echo "Import + count verification elapsed: ${elapsed}s (excludes pod startup)"
echo "Production database and volumes were not used."
