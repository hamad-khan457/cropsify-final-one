#!/bin/sh
# A database per service, on the one PostgreSQL server.
#
#   cropsify            the Node API (users, farms, conversations...)   POSTGRES_USER
#   cropsify_agro       agro-service: schemas agro_kb, agro_kb_test      role agro_kb
#   cropsify_assistant  assistant-service: assistant_kb, assistant_kb_test  role assistant_kb
#
# Each service logs in with its own role, which owns only its own database: no
# service can read another's tables. Runs by itself when the data volume is first
# created (docker-entrypoint-initdb.d). On an existing volume run it by hand - it is
# idempotent, creates only what is missing and never drops anything:
#
#   docker compose exec -T postgres sh /docker-entrypoint-initdb.d/10-service-databases.sh
#
# Upgrading a volume from before the split (the agro service's schema agro_kb inside
# the main database): agro_kb is copied, with its data, into cropsify_agro the first
# time. The old copy stays in the main database until you drop it yourself, once the
# agro service is checked against the new one:
#   docker compose exec postgres psql -U "$DB_USER" -d "$DB_NAME" -c 'DROP SCHEMA agro_kb CASCADE'
# The assistant's knowledge base is not copied: the assistant reloads it from its files.

MAIN_DB="${POSTGRES_DB:-cropsify}"
SU="${POSTGRES_USER:-postgres}"

q() {  # psql as the superuser: q <database> [psql args...]
  db="$1"; shift
  psql -v ON_ERROR_STOP=1 -X -q -U "$SU" -d "$db" "$@"
}

ensure_role() {  # ensure_role <role> <password>
  q "$MAIN_DB" -v role="$1" -v pw="$2" <<'SQL'
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', :'role', :'pw')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'role') \gexec
SQL
}

ensure_database() {  # ensure_database <database> <owner role>
  q "$MAIN_DB" -v db="$1" -v owner="$2" <<'SQL'
SELECT format('CREATE DATABASE %I OWNER %I', :'db', :'owner')
 WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = :'db') \gexec
SELECT format('REVOKE CONNECT, TEMPORARY ON DATABASE %I FROM PUBLIC', :'db') \gexec
SELECT format('ALTER ROLE %I IN DATABASE %I SET search_path = %I, public', :'owner', :'db', :'owner') \gexec
SQL
}

tables_in() {  # tables_in <database> <schema>: how many tables it has, 0 if none or no database
  # Through stdin: psql does not interpolate :'variables' in -c commands.
  n=$(echo "SELECT count(*) FROM pg_tables WHERE schemaname = :'s'" | q "$1" -tA -v s="$2" 2>/dev/null)
  echo "${n:-0}"
}

ensure_schema() {  # ensure_schema <database> <schema> <owner role>
  q "$1" -v s="$2" -v owner="$3" <<'SQL'
SELECT format('CREATE SCHEMA IF NOT EXISTS %I AUTHORIZATION %I', :'s', :'owner') \gexec
SQL
}

ensure_role agro_kb "${AGRO_DB_PASSWORD:?AGRO_DB_PASSWORD is not set}"
ensure_role assistant_kb "${ASSISTANT_DB_PASSWORD:?ASSISTANT_DB_PASSWORD is not set}"

ensure_database cropsify_agro agro_kb
if [ "$(tables_in cropsify_agro agro_kb)" = "0" ] && [ "$(tables_in "$MAIN_DB" agro_kb)" != "0" ]; then
  echo "service databases: copying schema agro_kb from $MAIN_DB into cropsify_agro"
  # An empty schema left by an earlier run would stop the dump's CREATE SCHEMA;
  # RESTRICT drops it only if it really holds nothing.
  q cropsify_agro -c 'DROP SCHEMA IF EXISTS agro_kb RESTRICT'
  pg_dump -U "$SU" -d "$MAIN_DB" -n agro_kb | q cropsify_agro >/dev/null
fi
ensure_schema cropsify_agro agro_kb agro_kb
ensure_schema cropsify_agro agro_kb_test agro_kb

ensure_database cropsify_assistant assistant_kb
ensure_schema cropsify_assistant assistant_kb assistant_kb
ensure_schema cropsify_assistant assistant_kb_test assistant_kb

echo "service databases: cropsify_agro and cropsify_assistant ready"
