# Sourced once by the mysql image entrypoint, on the first start of an empty data volume.
# Do not add "set -u": this file runs inside the entrypoint shell.
SECRETS=/run/secrets/db
ADMIN_PW="$(< "$SECRETS/admin_password")"
RW_PW="$(< "$SECRETS/app_rw_password")"
RO_PW="$(< "$SECRETS/app_ro_password")"
export MYSQL_PWD="$(< "$SECRETS/root_password")"

mysql --socket="${SOCKET:-/var/run/mysqld/mysqld.sock}" -uroot << SQL
-- Password policy of the variant: minimum length 15, symbol not required.
INSTALL COMPONENT 'file://component_validate_password';
SET PERSIST validate_password.length = 15;
SET PERSIST validate_password.policy = 'MEDIUM';
SET PERSIST validate_password.special_char_count = 0;

CREATE DATABASE IF NOT EXISTS campus;

CREATE USER 'admin'@'%'  IDENTIFIED BY '${ADMIN_PW}';
CREATE USER 'app_rw'@'%' IDENTIFIED BY '${RW_PW}' WITH MAX_USER_CONNECTIONS 50;
CREATE USER 'app_ro'@'%' IDENTIFIED BY '${RO_PW}' WITH MAX_USER_CONNECTIONS 10;

GRANT ALL PRIVILEGES ON campus.* TO 'admin'@'%';
-- app_rw: DML plus CREATE/ALTER/INDEX because the app creates its tables on startup; no DROP.
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX ON campus.* TO 'app_rw'@'%';
GRANT SELECT ON campus.* TO 'app_ro'@'%';
FLUSH PRIVILEGES;
SQL
