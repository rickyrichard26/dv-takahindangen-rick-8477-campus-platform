# Initialized once by the official MySQL image on an empty persistent volume.
# This script is sourced by docker-entrypoint.sh; it must not enable set -u.
SECRETS=/run/secrets/db
ADMIN_PW="$(< "$SECRETS/admin_password")"
RW_PW="$(< "$SECRETS/app_rw_password")"
RO_PW="$(< "$SECRETS/app_ro_password")"
export MYSQL_PWD="$(< "$SECRETS/root_password")"

# SQL-escape single quotes in parameter values before interpolating them.
sql_quote() {
  local v="$1"
  printf '%s' "${v//\'/\'\'}"
}
ADMIN_SQL="$(sql_quote "$ADMIN_PW")"
RW_SQL="$(sql_quote "$RW_PW")"
RO_SQL="$(sql_quote "$RO_PW")"

mysql --socket="${SOCKET:-/var/run/mysqld/mysqld.sock}" -uroot <<SQL
INSTALL COMPONENT 'file://component_validate_password';
SET PERSIST validate_password.length = 15;
SET PERSIST validate_password.policy = 'MEDIUM';
SET PERSIST validate_password.special_char_count = 0;

CREATE DATABASE IF NOT EXISTS campus;
CREATE USER 'admin'@'%'  IDENTIFIED BY '${ADMIN_SQL}';
CREATE USER 'app_rw'@'%' IDENTIFIED BY '${RW_SQL}' WITH MAX_USER_CONNECTIONS 50;
CREATE USER 'app_ro'@'%' IDENTIFIED BY '${RO_SQL}' WITH MAX_USER_CONNECTIONS 10;

GRANT ALL PRIVILEGES ON campus.* TO 'admin'@'%';
-- Migrations and schema creation must run as admin, not the application.
GRANT SELECT, INSERT, UPDATE, DELETE ON campus.* TO 'app_rw'@'%';
GRANT SELECT ON campus.* TO 'app_ro'@'%';
FLUSH PRIVILEGES;
SQL
