-- Runs once, when the cropsify_db data volume is first created
-- (docker-entrypoint-initdb.d). An existing volume is never touched: on a machine
-- that already has one, create the role and schemas by hand as a superuser.
--
-- The agro service owns only its own schemas, through its own role.
\getenv agro_password AGRO_DB_PASSWORD
CREATE ROLE agro_kb LOGIN PASSWORD :'agro_password';
CREATE SCHEMA agro_kb AUTHORIZATION agro_kb;
CREATE SCHEMA agro_kb_test AUTHORIZATION agro_kb;
