# Initialized by MySQL on the first start of an empty data volume.
# This script is sourced by docker-entrypoint.sh.
SECRETS=/run/secrets/db
ADMIN_PW="$(< "$SECRETS/admin_password")"
RW_PW="$(< "$SECRETS/app_rw_password")"
RO_PW="$(< "$SECRETS/app_ro_password")"
BACKUP_PW="$(< "$SECRETS/backup_password")"
export MYSQL_PWD="$(< "$SECRETS/root_password")"

# Generated passwords are not put in Git. The SQL here requires secrets without
# quote or backslash characters; reject unsupported values rather than interpolate
# unsafe input into SQL. (Use a restricted password alphabet when generating.)
validate_secret() {
  case "$1" in *[!a-zA-Z0-9_@%+=:,./-]*) echo "unsupported character in DB password" >&2; exit 1 ;; esac
}
for value in "$ADMIN_PW" "$RW_PW" "$RO_PW" "$BACKUP_PW"; do validate_secret "$value"; done

mysql --socket="${SOCKET:-/var/run/mysqld/mysqld.sock}" -uroot <<SQL
INSTALL COMPONENT 'file://component_validate_password';
SET PERSIST validate_password.length = 15;
SET PERSIST validate_password.policy = 'MEDIUM';
SET PERSIST validate_password.special_char_count = 0;

CREATE DATABASE IF NOT EXISTS campus;
CREATE USER 'admin'@'%' IDENTIFIED BY '${ADMIN_PW}';
CREATE USER 'app_rw'@'%' IDENTIFIED BY '${RW_PW}' WITH MAX_USER_CONNECTIONS 50;
CREATE USER 'app_ro'@'%' IDENTIFIED BY '${RO_PW}' WITH MAX_USER_CONNECTIONS 10;
CREATE USER 'backup'@'%' IDENTIFIED BY '${BACKUP_PW}' WITH MAX_USER_CONNECTIONS 2;

GRANT ALL PRIVILEGES ON campus.* TO 'admin'@'%';
-- Legacy app startup currently creates its schema; separate DDL from app_rw in a later migration.
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX ON campus.* TO 'app_rw'@'%';
GRANT SELECT ON campus.* TO 'app_ro'@'%';
GRANT SELECT, SHOW VIEW, TRIGGER ON campus.* TO 'backup'@'%';
FLUSH PRIVILEGES;
SQL
