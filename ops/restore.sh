#!/usr/bin/env bash
# Restore the MySQL database from a dump (local file, S3 object, or the newest object in the bucket).
set -euo pipefail

usage() {
  cat << 'USAGE'
Usage: restore.sh [-y] <backup.sql.gz | s3://bucket/key | latest>

  -y       do not ask for confirmation (needed in non-interactive runs)
  latest   restore the newest *.sql.gz under BACKUP_BUCKET

Environment:
  DB_HOST, DB_PORT, DB_NAME  as in backup.sh (defaults: mysql, 3306, campus)
  DB_USER          user with DDL rights                  (default: admin)
  DB_PASSWORD      password, or DB_PASSWORD_FILE = path of a file holding it
  DB_EXEC          command prefix that runs mysql inside the database pod, e.g.
                   "kubectl -n printing-queue exec -i mysql-0 --" (DB_HOST and DB_PORT are then ignored)
  BACKUP_BUCKET    S3 URI such as s3://bucket/backups (required for "latest")

WARNING: existing tables in the database are dropped and replaced.
Exit codes: 0 ok, 1 restore failed, 2 bad usage or missing config.
USAGE
}

log() { printf '%s restore: %s\n' "$(date -u +%FT%TZ)" "$*"; }

assume_yes=0
if [[ "${1:-}" == "-y" ]]; then assume_yes=1; shift; fi
case "${1:-}" in
  -h | --help) usage; exit 0 ;;
  "") usage >&2; exit 2 ;;
esac
source_arg="$1"

DB_HOST="${DB_HOST:-mysql}"
DB_PORT="${DB_PORT:-3306}"
DB_NAME="${DB_NAME:-campus}"
DB_USER="${DB_USER:-admin}"
BACKUP_BUCKET="${BACKUP_BUCKET:-}"

if [[ -z "${DB_PASSWORD:-}" && -n "${DB_PASSWORD_FILE:-}" ]]; then
  DB_PASSWORD="$(< "$DB_PASSWORD_FILE")"
fi
if [[ -z "${DB_PASSWORD:-}" ]]; then
  echo "error: DB_PASSWORD or DB_PASSWORD_FILE is required" >&2
  usage >&2
  exit 2
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

if [[ "$source_arg" == "latest" ]]; then
  [[ -n "$BACKUP_BUCKET" ]] || { echo "error: BACKUP_BUCKET is required for 'latest'" >&2; exit 2; }
  key="$(aws s3 ls "${BACKUP_BUCKET%/}/" | awk '{print $4}' | grep '\.sql\.gz$' | sort | tail -n 1 || true)"
  [[ -n "$key" ]] || { echo "error: no backups found in $BACKUP_BUCKET" >&2; exit 1; }
  source_arg="${BACKUP_BUCKET%/}/$key"
fi

if [[ "$source_arg" == s3://* ]]; then
  log "downloading $source_arg"
  aws s3 cp "$source_arg" "$tmp/backup.sql.gz" --only-show-errors
  file="$tmp/backup.sql.gz"
else
  file="$source_arg"
fi
[[ -f "$file" ]] || { echo "error: file not found: $file" >&2; exit 2; }
gzip -t "$file"

if [[ $assume_yes -ne 1 ]]; then
  read -r -p "Restore $source_arg into ${DB_NAME} (tables are replaced)? [y/N] " answer
  [[ "$answer" == [yY] ]] || { echo "aborted"; exit 1; }
fi

log "restoring $source_arg into ${DB_NAME}"
if [[ -n "${DB_EXEC:-}" ]]; then
  # run the client inside the database pod; the dump is streamed through stdin
  # shellcheck disable=SC2086
  gunzip -c "$file" | $DB_EXEC env MYSQL_PWD="$DB_PASSWORD" mysql -u "$DB_USER" "$DB_NAME"
else
  gunzip -c "$file" | MYSQL_PWD="$DB_PASSWORD" mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" "$DB_NAME"
fi
log "done"
