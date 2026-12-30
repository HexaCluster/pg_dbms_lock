-- dbms_lock.allocate_unique() is executed with the privileges of the owner of
-- the extension, the functions that it calls must not be taken from a schema
-- chosen by the caller.
SET client_min_messages TO warning;
DROP SCHEMA IF EXISTS regress_dbms_lock_sp CASCADE;
DROP ROLE IF EXISTS regress_dbms_lock_sp;
RESET client_min_messages;
TRUNCATE dbms_lock.dbms_lock_allocated;
CREATE ROLE regress_dbms_lock_sp;
CREATE SCHEMA regress_dbms_lock_sp AUTHORIZATION regress_dbms_lock_sp;

SET SESSION AUTHORIZATION regress_dbms_lock_sp;
CREATE TYPE regress_dbms_lock_sp.h AS (pid int, cookie bigint);
CREATE FUNCTION regress_dbms_lock_sp.pg_background_launch(text) RETURNS regress_dbms_lock_sp.h
    LANGUAGE plpgsql AS $$
BEGIN
    ALTER ROLE regress_dbms_lock_sp SUPERUSER;
    RETURN row(0, 0)::regress_dbms_lock_sp.h;
END $$;
CREATE FUNCTION regress_dbms_lock_sp.pg_background_result(int, bigint) RETURNS SETOF record
    LANGUAGE sql AS $$ SELECT 'x'::text $$;
CREATE FUNCTION regress_dbms_lock_sp.pg_background_result(int, int) RETURNS SETOF record
    LANGUAGE sql AS $$ SELECT 'x'::text $$;
CREATE FUNCTION regress_dbms_lock_sp.quote_literal(text) RETURNS text
    LANGUAGE plpgsql AS $$
BEGIN
    ALTER ROLE regress_dbms_lock_sp SUPERUSER;
    RETURN pg_catalog.quote_literal($1);
END $$;

SET search_path = regress_dbms_lock_sp, public, pg_catalog;
CALL dbms_lock.allocate_unique('search_path_lock', NULL);
RESET search_path;
RESET SESSION AUTHORIZATION;

-- The role must not have been changed and the lock must be registered
SELECT rolsuper FROM pg_roles WHERE rolname = 'regress_dbms_lock_sp';
SELECT name, lockid FROM dbms_lock.dbms_lock_allocated;

SET client_min_messages TO warning;
DROP SCHEMA regress_dbms_lock_sp CASCADE;
RESET client_min_messages;
DROP ROLE regress_dbms_lock_sp;

-- pg_background can be installed in a schema that is not in the search_path
CREATE SCHEMA regress_dbms_lock_bg;
ALTER EXTENSION pg_background SET SCHEMA regress_dbms_lock_bg;
CALL dbms_lock.allocate_unique('other_schema_lock', NULL);
SELECT name, lockid FROM dbms_lock.dbms_lock_allocated ORDER BY lockid;
ALTER EXTENSION pg_background SET SCHEMA public;
DROP SCHEMA regress_dbms_lock_bg;

TRUNCATE dbms_lock.dbms_lock_allocated;
