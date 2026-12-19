#!/usr/bin/env bash
# Idempotently migrate the existing CSS4003 deployment to a dedicated backup user.
# Run on the existing k3s server as root (e.g. through SSM). No app or DB restart.
set -euo pipefail
umask 077

if [[ $# -ne 2 || "$1" != "--apply" || ! -f "$2" ]]; then
  echo "Usage: migrate-backup.sh --apply /path/to/backup.sh" >&2
  exit 2
fi
BACKUP_SCRIPT="$2"
PREFIX=dv-takahindangen-rick-8477
REGION=us-east-1
NAMESPACE=printing-queue
PARAM="/${PREFIX}/db/backup_password"
K=(k3s kubectl)

# Fail closed if this is not the intended existing cluster.
"${K[@]}" get node "${PREFIX}-server" >/dev/null
"${K[@]}" get node "${PREFIX}-agent" >/dev/null
"${K[@]}" -n "$NAMESPACE" get secret db-secrets >/dev/null
"${K[@]}" -n "$NAMESPACE" get cronjob mysql-backup >/dev/null
"${K[@]}" -n "$NAMESPACE" wait --for=condition=Ready pod/mysql-0 --timeout=60s
bash -n "$BACKUP_SCRIPT"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"; unset password' EXIT

# Do not reset existing credentials, unless the parameter is still the explicit
# Terraform placeholder. A failed permissions/network request is NOT "not found".
generate_password() {
  python3 -c 'import secrets,string; print("Aa1" + "".join(secrets.choice(string.ascii_letters+string.digits) for _ in range(29)))'
}
put_parameter() {
  aws ssm put-parameter --region "$REGION" --name "$PARAM" \
    --type SecureString --tier Standard --value "$password" "$@" >/dev/null
}
if password=$(aws ssm get-parameter --region "$REGION" --name "$PARAM" \
    --with-decryption --query Parameter.Value --output text 2>"$tmp/ssm.err"); then
  if [[ "$password" == CHANGE_ME_AFTER_APPLY ]]; then
    password=$(generate_password)
    put_parameter --overwrite
    echo "Filled existing SSM placeholder."
  else
    echo "Reusing existing SSM backup credential."
  fi
elif grep -q 'ParameterNotFound' "$tmp/ssm.err"; then
  password=$(generate_password)
  put_parameter
  echo "Created dedicated Standard SecureString."
else
  cat "$tmp/ssm.err" >&2
  exit 1
fi

# The generated alphabet is deliberately SQL-safe. Never interpolate arbitrary
# existing credentials. Do not expose the password in SSM commands or output.
if [[ ${#password} -lt 15 || ! "$password" =~ ^[a-zA-Z0-9]+$ ]]; then
  echo "Backup credential must be at least 15 alphanumeric characters." >&2
  exit 1
fi

"${K[@]}" -n "$NAMESPACE" exec -i mysql-0 -- /bin/bash -c '
  set -euo pipefail
  export MYSQL_PWD="$(cat /run/secrets/db/root_password)"
  exec mysql -uroot --protocol=socket
' <<SQL
CREATE USER IF NOT EXISTS 'backup'@'%' IDENTIFIED BY '${password}';
ALTER USER 'backup'@'%' IDENTIFIED BY '${password}' WITH MAX_USER_CONNECTIONS 2;
GRANT SELECT, SHOW VIEW, TRIGGER ON campus.* TO 'backup'@'%';
SQL
echo "Dedicated MySQL backup account configured."

# Merge one secret key. Never replace or print the other database credentials.
printf '{"data":{"backup_password":"%s"}}\n' \
  "$(printf '%s' "$password" | base64 -w0)" > "$tmp/secret.json"
"${K[@]}" -n "$NAMESPACE" patch secret db-secrets --type merge \
  --patch-file "$tmp/secret.json" >/dev/null
unset password

"${K[@]}" -n "$NAMESPACE" create configmap backup-script \
  --from-file=backup.sh="$BACKUP_SCRIPT" --dry-run=client -o yaml | \
  "${K[@]}" -n "$NAMESPACE" apply -f -

# Strategic merge keeps the existing image, schedule, namespace, labels,
# resource limits, other environment variables and S3 bucket unchanged.
cat > "$tmp/cronjob.yaml" <<'PATCH'
spec:
  jobTemplate:
    spec:
      template:
        spec:
          securityContext:
            fsGroup: 10001
          initContainers:
            - name: dump
              env:
                - name: DB_USER
                  value: backup
                - name: DB_PASSWORD_FILE
                  value: /run/secrets/db/backup_password
          volumes:
            - name: secrets
              secret:
                defaultMode: 0440
                items:
                  - key: backup_password
                    path: backup_password
PATCH
"${K[@]}" -n "$NAMESPACE" patch cronjob mysql-backup --type strategic \
  --patch-file "$tmp/cronjob.yaml"
echo "Backup migration complete. Create a fresh Job to verify dump and upload."
