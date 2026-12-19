# Initialized by MySQL on the first start of an empty data volume.
# This script is sourced by docker-entrypoint.sh.
SECRETS=/run/secrets/db
ADMIN_PW="$(< "$SECRETS/admin_password")"
RW_PW="$(< "$SECRETS/app_rw_password")"
RO_PW="$(< "$SECRETS/app_ro_password")"
BACKUP_PW="$(< "$SECRETS/backup_password")"
export MYSQL_PWD="$(< "$SECRETS/root_password")"

# Accept generated passwords without putting raw values in Git history.
# MySQL identifiers and data are fixed below; generated passwords are SQL-escaped.
sql_quote() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\'/\'\'}"
  printf '%s' "$value"
}
ADMIN_SQL="$(sql_quote "$ADMIN_PW")"
RW_SQL="$(sql_quote "$RW_PW")"
RO_SQL="$(sql_quote "$RO_PW")"
BACKUP_SQL="$(sql_quote "$BACKUP_PW")"

mysql --socket="${SOCKET:-/var/run/mysqld/mysqld.sock}" -uroot <<SQL
INSTALL COMPONENT 'file://component_validate_password';
SET PERSIST validate_password.length = 15;
SET PERSIST validate_password.policy = 'MEDIUM';
SET PERSIST validate_password.special_char_count = 0;

CREATE DATABASE IF NOT EXISTS campus;
CREATE USER 'admin'@'%' IDENTIFIED BY '${ADMIN_SQL}';
CREATE USER 'app_rw'@'%' IDENTIFIED BY '${RW_SQL}' WITH MAX_USER_CONNECTIONS 50;
CREATE USER 'app_ro'@'%' IDENTIFIED BY '${RO_SQL}' WITH MAX_USER_CONNECTIONS 10;
CREATE USER 'backup'@'%' IDENTIFIED BY '${BACKUP_SQL}' WITH MAX_USER_CONNECTIONS 2;

GRANT ALL PRIVILEGES ON campus.* TO 'admin'@'%';
-- Legacy app startup currently creates its schema; separate DDL from app_rw in a later migration.
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX ON campus.* TO 'app_rw'@'%';
GRANT SELECT ON campus.* TO 'app_ro'@'%';
GRANT SELECT, SHOW VIEW, TRIGGER ON campus.* TO 'backup'@'%';
FLUSH PRIVILEGES;
SQL
