----
-- Script to create the base objects of the pg_dbms_lock extension
----

CREATE TABLE dbms_lock.dbms_lock_allocated (
	name varchar(128) PRIMARY KEY,		-- Name of the lock
	lockid bigint,				-- Lock identifier number
	expiration timestamp(0) with time zone	-- Planned lock expiration date
);
COMMENT ON TABLE dbms_lock.dbms_lock_allocated
    IS 'Describes user-allocated named locks.';
REVOKE ALL ON TABLE dbms_lock.dbms_lock_allocated FROM PUBLIC;

----
-- DBMS_LOCK.SLEEP
----
CREATE OR REPLACE PROCEDURE dbms_lock.sleep( seconds double precision )
    LANGUAGE PLPGSQL
    AS $$
BEGIN
    PERFORM pg_sleep(seconds);
END;
$$;

COMMENT ON PROCEDURE dbms_lock.sleep(double precision)
    IS 'Amount of seconds, to suspend the current session.';
REVOKE ALL ON PROCEDURE dbms_lock.sleep FROM PUBLIC;

----
-- Internal function executed by the background worker launched by
-- dbms_lock.allocate_unique(), it must not be called directly. The named
-- lock is registered and the expired ones are removed in the transaction
-- of the worker, so that no row of dbms_lock.dbms_lock_allocated stays
-- locked by the transaction of the caller. Returns the lock id of the name.
----
CREATE OR REPLACE FUNCTION dbms_lock.register_named_lock(
	p_name varchar,				-- Name of the lock
	p_expiration_secs integer)		-- Number of seconds before expiration
    RETURNS bigint
    SET search_path = pg_catalog, pg_temp
    LANGUAGE PLPGSQL
    AS $$
DECLARE
    v_lockid bigint;
    start_id bigint := 1073741824; -- Lock ids associated to lock name must be taken from this value
    last_id bigint := 1999999999;  -- up to this value
BEGIN
    -- Only one session at a time can search for a lock id and register it,
    -- otherwise two names could receive the same lock id. The lock is
    -- released at the end of the transaction of the background worker.
    LOCK TABLE dbms_lock.dbms_lock_allocated IN SHARE ROW EXCLUSIVE MODE;

    -- Verify if the lock name already exists
    SELECT lockid INTO v_lockid FROM dbms_lock.dbms_lock_allocated WHERE name = p_name;

    IF v_lockid IS NULL THEN
	-- Get a new lock id based on lockid > start_id
	SELECT max(lockid) + 1 INTO v_lockid FROM dbms_lock.dbms_lock_allocated;
	IF v_lockid IS NULL THEN
	    v_lockid := start_id;
	ELSIF v_lockid > last_id THEN
	    -- The end of the range is reached, reuse the first lock id
	    -- that is not registered anymore.
	    IF NOT EXISTS (SELECT 1 FROM dbms_lock.dbms_lock_allocated WHERE lockid = start_id) THEN
		v_lockid := start_id;
	    ELSE
		SELECT min(a.lockid) + 1 INTO v_lockid
		    FROM dbms_lock.dbms_lock_allocated a
		    WHERE a.lockid >= start_id AND a.lockid < last_id
			AND NOT EXISTS (SELECT 1 FROM dbms_lock.dbms_lock_allocated b WHERE b.lockid = a.lockid + 1);
	    END IF;
	    IF v_lockid IS NULL THEN
		RAISE EXCEPTION 'no more lock identifier available in the range % to %', start_id, last_id;
	    END IF;
	END IF;
	INSERT INTO dbms_lock.dbms_lock_allocated
	    VALUES (p_name, v_lockid, clock_timestamp() + (p_expiration_secs::text || ' seconds')::interval);
    ELSE
	UPDATE dbms_lock.dbms_lock_allocated
	    SET expiration = clock_timestamp() + (p_expiration_secs::text || ' seconds')::interval
	    WHERE name = p_name;
    END IF;

    -- Cleanup named locks that have expired
    DELETE FROM dbms_lock.dbms_lock_allocated WHERE expiration < clock_timestamp();

    -- Always return the lock id stored for this name
    RETURN v_lockid;
END;
$$;

COMMENT ON FUNCTION dbms_lock.register_named_lock(varchar, integer)
    IS 'Internal function used by dbms_lock.allocate_unique(), do not call it directly.';

----
-- DBMS_LOCK.ALLOCATE_UNIQUE
----
CREATE OR REPLACE PROCEDURE dbms_lock.allocate_unique (
	lockname IN varchar,
	lockhandle INOUT varchar,
	expiration_secs IN integer DEFAULT 864000)
    SECURITY DEFINER
    SET search_path = pg_catalog, pg_temp
    LANGUAGE PLPGSQL
    AS $$
DECLARE
    query text;
    bgschema name;
    lockhandle_id bigint;
    lockcookie_id bigint;
    lockpid int;
BEGIN
    IF lockname IS NULL THEN
	RAISE EXCEPTION 'Parameter error';
    END IF;

    -- This procedure is executed with the privileges of its owner, nothing
    -- must be looked up through the search_path of the caller. pg_background
    -- is relocatable, call its functions in the schema where it is installed
    -- and with their exact signature.
    SELECT n.nspname INTO bgschema
	FROM pg_catalog.pg_extension e JOIN pg_catalog.pg_namespace n ON (n.oid = e.extnamespace)
	WHERE e.extname = 'pg_background';
    IF bgschema IS NULL THEN
	RAISE EXCEPTION 'extension pg_background is not installed in this database';
    END IF;

    BEGIN
        -- Create or refresh the entry in the dbms_lock.dbms_lock_allocated
        -- table and remove the expired ones, in an autonomous transaction.
        -- The lock id is chosen there and returned as result, a value read
        -- in the snapshot of this transaction could be already used.
        query := format('SELECT dbms_lock.register_named_lock(%L::pg_catalog.varchar, %L::pg_catalog.int4)', lockname, expiration_secs);
        query := format('SELECT (h).pid, (h).cookie FROM %I.pg_background_launch(%L::pg_catalog.text, 0) as h', bgschema, query);
        EXECUTE query INTO lockpid, lockcookie_id;
        query := format('SELECT * FROM %I.pg_background_result(%s::pg_catalog.int4, %s::pg_catalog.int8) as (result pg_catalog.int8)', bgschema, lockpid, lockcookie_id);
        EXECUTE query INTO lockhandle_id;

	-- Set output parameter
	lockhandle := lockhandle_id::varchar;
    EXCEPTION
      WHEN OTHERS THEN
        RAISE EXCEPTION 'cannot register named dbms_lock advisory lock (%) into table dbms_lock.dbms_lock_allocated: %', lockname, SQLERRM;
    END;
END;
$$;

COMMENT ON PROCEDURE dbms_lock.allocate_unique(varchar, varchar, integer)
    IS 'Allocates a unique lock identifier (in the range of 1073741824 to 1999999999) given a lock name.';
REVOKE ALL ON PROCEDURE dbms_lock.allocate_unique FROM PUBLIC;

----
-- DBMS_LOCK.REQUEST
----
CREATE OR REPLACE FUNCTION dbms_lock.request(
	id integer,				-- Numeric identifier of the lock
	lockmode integer DEFAULT 6,			-- Locking mode requested for lock
	timeout integer DEFAULT 32767,			-- Time in seconds to wait for successful conversion
	release_on_commit boolean DEFAULT false		-- If TRUE, release lock automatically on COMMIT or ROLLBACK
) RETURNS integer
    LANGUAGE PLPGSQL
    AS $$
DECLARE
    t_start timestamp with time zone := clock_timestamp();
    ret boolean := false;
    start_id int := 1073741824; -- Lock ids associated to lock name must be taken from this value
BEGIN
    -- A NULL value is not a valid parameter, the comparisons below would
    -- not catch it.
    IF id IS NULL OR lockmode IS NULL OR timeout IS NULL OR release_on_commit IS NULL THEN
	RAISE NOTICE 'Parameter error';
	return 3;
    END IF;

    IF id >= start_id THEN
	RAISE NOTICE 'Parameter error';
	return 3;
    END IF;

    -- We only support Exclusive and Shared locks
    IF lockmode != 6 and lockmode != 4 THEN
	RAISE NOTICE 'the DBMS_LOCK lock mode % is not supported', lockmode;
	RETURN 3;
    END IF;

    -- Limit timeout possibility to MAXWAIT
    IF timeout > 32767 THEN
	RAISE NOTICE 'Parameter error';
	return 3;
    END IF;

    -- An advisory lock taken with a single bigint key is stored with the high
    -- 32 bits of the key in classid, the low 32 bits in objid and objsubid = 1.
    -- Other advisory locks with the same objid must be ignored.
    IF EXISTS (SELECT objid FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid() AND classid::bigint = ((id::bigint >> 32) & 4294967295) AND objid::bigint = (id::bigint & 4294967295) AND objsubid = 1 AND database = (SELECT oid FROM pg_database WHERE datname = current_database())) THEN
        RAISE WARNING 'Already own lock specified by id or lockhandle';
        RETURN 4;
    END IF;
    
    LOOP
	IF release_on_commit THEN
	    IF lockmode = 4 THEN
	        SELECT pg_try_advisory_xact_lock_shared(id) INTO ret;
	    ELSE
	        SELECT pg_try_advisory_xact_lock(id) INTO ret;
	    END IF;
	ELSE
	    IF lockmode = 4 THEN
	        SELECT pg_try_advisory_lock_shared(id) INTO ret;
	    ELSE
	        SELECT pg_try_advisory_lock(id) INTO ret;
	    END IF;
	END IF;
        IF ret THEN
	    -- Success
            RETURN 0;
        END IF;

        IF (clock_timestamp() > t_start + (timeout||' seconds')::interval) THEN
            -- The timeout exceeding
	    RAISE WARNING 'Could not acquire advisory lock in % seconds', timeout;
	    RETURN 1;
        END IF;

	-- The lock cannot be held, wait 10 ms and retry
        PERFORM pg_sleep(0.01);
    END LOOP;

END;
$$;

COMMENT ON FUNCTION dbms_lock.request(integer, integer, integer, boolean)
    IS 'Acquire a lock in the mode specified by the lockmode parameter. Note that only Exclusive (X_MODE) and Shared (S_MODE) mode are supported.';
REVOKE ALL ON FUNCTION dbms_lock.request FROM PUBLIC;

CREATE OR REPLACE FUNCTION dbms_lock.request(
	lockhandle varchar,				-- Numeric identifier of the lock
	lockmode integer DEFAULT 6,			-- Locking mode requested for lock
	timeout integer DEFAULT 32767,			-- Time in seconds to wait for successful conversion
	release_on_commit boolean DEFAULT false		-- If TRUE, release lock automatically on COMMIT or ROLLBACK
) RETURNS integer
    LANGUAGE PLPGSQL
    AS $$
DECLARE
    t_start timestamp with time zone := clock_timestamp();
    ret boolean := false;
    start_id int := 1073741824; -- Lock ids associated to lock name must be taken from this value
BEGIN
    -- A lock handle is a lock id returned by ALLOCATE_UNIQUE(), verify that
    -- this is a number before it is used as an integer.
    IF lockhandle IS NULL OR lockhandle !~ '^[0-9]{1,10}$' THEN
	RAISE NOTICE 'Illegal lock handle';
	return 5;
    END IF;
    IF lockhandle::bigint < start_id OR lockhandle::bigint > 2147483647 THEN
	RAISE NOTICE 'Illegal lock handle';
	return 5;
    END IF;

    -- A NULL value is not a valid parameter, the comparisons below would
    -- not catch it.
    IF lockmode IS NULL OR timeout IS NULL OR release_on_commit IS NULL THEN
	RAISE NOTICE 'Parameter error';
	return 3;
    END IF;

    -- We only support Exclusive and Shared locks
    IF lockmode != 6 and lockmode != 4 THEN
	RAISE NOTICE 'the DBMS_LOCK lock mode % is not supported', lockmode;
	RETURN 3;
    END IF;

    -- Limit timeout possibility to MAXWAIT
    IF timeout > 32767 THEN
	RAISE NOTICE 'Parameter error';
	return 3;
    END IF;

    -- An advisory lock taken with a single bigint key is stored with the high
    -- 32 bits of the key in classid, the low 32 bits in objid and objsubid = 1.
    -- Other advisory locks with the same objid must be ignored.
    IF EXISTS (SELECT objid FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid() AND classid = 0 AND objid = lockhandle::integer AND objsubid = 1 AND database = (SELECT oid FROM pg_database WHERE datname = current_database())) THEN
        RAISE WARNING 'Already own lock specified by id or lockhandle';
        RETURN 4;
    END IF;

    LOOP
	IF release_on_commit THEN
	    IF lockmode = 4 THEN
	        SELECT pg_try_advisory_xact_lock_shared(lockhandle::integer) INTO ret;
	    ELSE
	        SELECT pg_try_advisory_xact_lock(lockhandle::integer) INTO ret;
	    END IF;
	ELSE
	    IF lockmode = 4 THEN
	        SELECT pg_try_advisory_lock_shared(lockhandle::integer) INTO ret;
	    ELSE
	        SELECT pg_try_advisory_lock(lockhandle::integer) INTO ret;
	    END IF;
	END IF;

        IF ret THEN
	    -- Success
            RETURN 0;
        END IF;

        IF (clock_timestamp() > t_start + (timeout||' seconds')::interval) THEN
            -- The timeout exceeding
	    RAISE WARNING 'Could not acquire advisory lock in % seconds', timeout;
	    RETURN 1;
        END IF;

	-- The lock cannot be held, wait 10 ms and retry
        PERFORM pg_sleep(0.01);
    END LOOP;

END;
$$;

----
-- DBMS_LOCK.RELEASE
----
CREATE OR REPLACE FUNCTION dbms_lock.release(
	id integer				-- Numeric identifier of the lock
) RETURNS integer
    LANGUAGE PLPGSQL
    AS $$
DECLARE
    ret boolean := false;
    is_shared boolean;
    start_id int := 1073741824;
BEGIN
    IF id IS NULL OR id >= start_id THEN
	RAISE NOTICE 'Parameter error';
	return 3;
    END IF;

    -- Search if this is a shared advisory lock or not, only among the locks
    -- of this session taken with the same single bigint key.
    SELECT (CASE WHEN mode = 'ShareLock' THEN true ELSE false END) INTO is_shared
	FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid() AND granted AND classid::bigint = ((id::bigint >> 32) & 4294967295) AND objid::bigint = (id::bigint & 4294967295) AND objsubid = 1 AND database = (SELECT oid FROM pg_database WHERE datname = current_database());
    IF NOT FOUND THEN
        -- The lock is not owned
        RAISE WARNING 'Do not own lock %; cannot release', id;
        RETURN 4;
    END IF;

    IF is_shared THEN
        SELECT pg_advisory_unlock_shared(id) INTO ret;
    ELSE
        SELECT pg_advisory_unlock(id) INTO ret;
    END IF;
    IF ret THEN
	-- Success
        RETURN 0;
    END IF;

    -- The lock is not owned
    RAISE WARNING 'Do not own lock %; cannot release', id;
    RETURN 4;

END;
$$;

COMMENT ON FUNCTION dbms_lock.release(integer)
    IS 'Releases a previously acquired lock.';
REVOKE ALL ON FUNCTION dbms_lock.release FROM PUBLIC;

CREATE OR REPLACE FUNCTION dbms_lock.release(
	lockhandle varchar			-- Handle for lock returned by ALLOCATE_UNIQUE
) RETURNS integer
    LANGUAGE PLPGSQL
    AS $$
DECLARE
    ret boolean := false;
    is_shared boolean;
    start_id int := 1073741824; -- Lock ids associated to lock name must be taken from this value
BEGIN
    -- A lock handle is a lock id returned by ALLOCATE_UNIQUE(), verify that
    -- this is a number before it is used as an integer.
    IF lockhandle IS NULL OR lockhandle !~ '^[0-9]{1,10}$' THEN
	RAISE NOTICE 'Illegal lock handle';
	return 5;
    END IF;
    IF lockhandle::bigint < start_id OR lockhandle::bigint > 2147483647 THEN
	RAISE NOTICE 'Illegal lock handle';
	return 5;
    END IF;

    -- Search if this is a shared advisory lock or not, only among the locks
    -- of this session taken with the same single bigint key.
    SELECT (CASE WHEN mode = 'ShareLock' THEN true ELSE false END) INTO is_shared
	FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid() AND granted AND classid = 0 AND objid = lockhandle::integer AND objsubid = 1 AND database = (SELECT oid FROM pg_database WHERE datname = current_database());
    IF NOT FOUND THEN
        -- The lock is not owned
        RAISE WARNING 'Do not own lock %; cannot release', lockhandle;
        RETURN 4;
    END IF;

    IF is_shared THEN
        SELECT pg_advisory_unlock_shared(lockhandle::integer) INTO ret;
    ELSE
        SELECT pg_advisory_unlock(lockhandle::integer) INTO ret;
    END IF;

    IF ret THEN
	-- Success
        RETURN 0;
    END IF;

    -- The lock is not owned
    RAISE WARNING 'Do not own lock %; cannot release', lockhandle::integer;
    RETURN 4;

END;
$$;

GRANT USAGE ON SCHEMA dbms_lock TO PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA dbms_lock TO PUBLIC;
GRANT EXECUTE ON ALL PROCEDURES IN SCHEMA dbms_lock TO PUBLIC;
GRANT SELECT ON TABLE dbms_lock.dbms_lock_allocated TO PUBLIC;
-- Internal function, only for the owner of the extension
REVOKE ALL ON FUNCTION dbms_lock.register_named_lock FROM PUBLIC;
