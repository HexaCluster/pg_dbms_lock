-- The expiration date was stored without time zone and compared in the time
-- zone of each session. The existing values are converted using the time zone
-- of the session that executes this script.
ALTER TABLE dbms_lock.dbms_lock_allocated ALTER COLUMN expiration TYPE timestamp(0) with time zone;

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
REVOKE ALL ON FUNCTION dbms_lock.register_named_lock FROM PUBLIC;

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
