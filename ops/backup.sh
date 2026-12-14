#!/usr/bin/env bash
# Dump the MySQL database to a compressed file and optionally upload it to S3.
set -euo pipefail

usage() {
  cat << 'USAGE'
Usage: backup.sh [-h]

Environment:
  DB_HOST          database host                         (default: mysql)
  DB_PORT          database port                         (default: 3306)
  DB_NAME          database name                         (default: campus)
  DB_USER          user with SELECT on the database      (default: app_ro)
  DB_PASSWORD      password, or DB_PASSWORD_FILE = path of a file holding it
  BACKUP_DIR       local directory for dumps             (default: /tmp/backups)
  BACKUP_BUCKET    S3 URI such as s3://bucket/backups    (optional; upload skipped if empty)

Exit codes: 0 ok, 1 backup or upload failed, 2 bad usage or missing config.
USAGE
}

log() { printf '%s backup: %s\n' "$(date -u +%FT%TZ)" "$*"; }

case "${1:-}" in
  -h | --help) usage; exit 0 ;;
  "") ;;
  *) usage >&2; exit 2 ;;
esac

DB_HOST="${DB_HOST:-mysql}"
DB_PORT="${DB_PORT:-3306}"
DB_NAME="${DB_NAME:-campus}"
DB_USER="${DB_USER:-app_ro}"
BACKUP_DIR="${BACKUP_DIR:-/tmp/backups}"
BACKUP_BUCKET="${BACKUP_BUCKET:-}"

if [[ -z "${DB_PASSWORD:-}" && -n "${DB_PASSWORD_FILE:-}" ]]; then
  DB_PASSWORD="$(< "$DB_PASSWORD_FILE")"
fi
if [[ -z "${DB_PASSWORD:-}" ]]; then
  echo "error: DB_PASSWORD or DB_PASSWORD_FILE is required" >&2
  usage >&2
  exit 2
fi

mkdir -p "$BACKUP_DIR"
file="$BACKUP_DIR/${DB_NAME}-$(date -u +%Y%m%dT%H%M%SZ).sql.gz"
trap 'rc=$?; if [[ $rc -ne 0 ]]; then rm -f "$file"; log "failed (exit $rc), partial file removed"; fi' EXIT

log "dumping ${DB_NAME}@${DB_HOST}:${DB_PORT} as ${DB_USER}"
MYSQL_PWD="$DB_PASSWORD" mysqldump -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" \
  --single-transaction --no-tablespaces "$DB_NAME" | gzip -9 > "$file"

gzip -t "$file"
[[ -s "$file" ]] || { echo "error: empty dump" >&2; exit 1; }
log "created $file ($(du -h "$file" | cut -f1))"

if [[ -n "$BACKUP_BUCKET" ]]; then
  aws s3 cp "$file" "${BACKUP_BUCKET%/}/$(basename "$file")" --only-show-errors
  log "uploaded to ${BACKUP_BUCKET%/}/$(basename "$file")"
else
  log "BACKUP_BUCKET not set, upload skipped"
fi
