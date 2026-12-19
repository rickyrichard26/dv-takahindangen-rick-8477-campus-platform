#!/usr/bin/env bash
# Back up the campus MySQL database to a compressed SQL dump.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: backup.sh [-h]
Environment: DB_HOST (mysql), DB_PORT (3306), DB_NAME (campus),
 DB_USER (backup), DB_PASSWORD or DB_PASSWORD_FILE,
 BACKUP_DIR (/tmp/backups), BACKUP_BUCKET (optional s3://bucket/prefix).
Exit: 0 success, 1 operation failed, 2 invalid configuration/arguments.
USAGE
}
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  "") ;;
  *) usage >&2; exit 2 ;;
esac
DB_HOST="${DB_HOST:-mysql}"
DB_PORT="${DB_PORT:-3306}"
DB_NAME="${DB_NAME:-campus}"
DB_USER="${DB_USER:-backup}"
BACKUP_DIR="${BACKUP_DIR:-/tmp/backups}"
BACKUP_BUCKET="${BACKUP_BUCKET:-}"
if [[ -z "${DB_PASSWORD:-}" && -n "${DB_PASSWORD_FILE:-}" ]]; then
  DB_PASSWORD="$(< "$DB_PASSWORD_FILE")"
fi
if [[ -z "${DB_PASSWORD:-}" ]]; then
  echo "error: DB_PASSWORD or DB_PASSWORD_FILE required" >&2
  exit 2
fi
# A restarted Learner Lab can schedule the CronJob before CoreDNS or MySQL is
# accepting connections. Verify DNS, TCP, authentication and database access
# before starting a dump. Never print the secret value.
ready=0
for attempt in {1..12}; do
  if MYSQL_PWD="$DB_PASSWORD" mysql --connect-timeout=5 -h "$DB_HOST" -P "$DB_PORT" \
    -u "$DB_USER" -D "$DB_NAME" --batch --skip-column-names -e 'SELECT 1' >/dev/null; then
    ready=1
    break
  fi
  echo "MySQL not ready (attempt ${attempt}/12)" >&2
  if (( attempt < 12 )); then sleep 10; fi
done
if (( ! ready )); then
  echo "error: MySQL did not become reachable" >&2
  exit 1
fi
mkdir -p "$BACKUP_DIR"
file="$BACKUP_DIR/${DB_NAME}-$(date -u +%Y%m%dT%H%M%SZ).sql.gz"
trap 'rc=$?; if [[ $rc -ne 0 ]]; then rm -f "$file"; fi' EXIT
echo "Backing up $DB_NAME on $DB_HOST"
MYSQL_PWD="$DB_PASSWORD" mysqldump --connect-timeout=5 -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" \
  --single-transaction --no-tablespaces --set-gtid-purged=OFF --skip-lock-tables "$DB_NAME" | gzip -9 > "$file"
gzip -t "$file"
[[ -s "$file" ]] || { echo "error: empty dump" >&2; exit 1; }
echo "Backup saved to $file"
if [[ -n "$BACKUP_BUCKET" ]]; then
  aws s3 cp "$file" "${BACKUP_BUCKET%/}/$(basename "$file")" --only-show-errors
  echo "Uploaded backup to S3"
fi
