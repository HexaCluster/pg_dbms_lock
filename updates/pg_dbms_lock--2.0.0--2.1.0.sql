CREATE OR REPLACE FUNCTION dbms_lock.register_named_lock(
	p_name varchar,				-- Name of the lock
	p_lockid bigint,			-- Lock identifier number
	p_expiration_secs integer)		-- Number of seconds before expiration
    RETURNS bigint
    SET search_path = pg_catalog, pg_temp
    LANGUAGE PLPGSQL
    AS $$
BEGIN
    INSERT INTO dbms_lock.dbms_lock_allocated
	VALUES (p_name, p_lockid, clock_timestamp() + (p_expiration_secs::text || ' seconds')::interval)
	ON CONFLICT (name) DO UPDATE SET expiration = EXCLUDED.expiration;

    -- Cleanup named locks that have expired
    DELETE FROM dbms_lock.dbms_lock_allocated WHERE expiration < clock_timestamp();

    RETURN p_lockid;
END;
$$;

COMMENT ON FUNCTION dbms_lock.register_named_lock(varchar, bigint, integer)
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
    lockhandle_id int;
    lockcookie_id bigint;
    lockpid int;
    start_id int := 1073741824; -- Lock ids associated to lock name must be taken from this value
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
	-- Verify if the lockhandle already exists
        SELECT lockid INTO lockhandle_id FROM dbms_lock.dbms_lock_allocated WHERE name = lockname;

        -- Get a new lock id based on lockid > start_id
        IF lockhandle_id IS NULL THEN
            SELECT max(lockid) + 1 INTO lockhandle_id FROM dbms_lock.dbms_lock_allocated;
            IF lockhandle_id IS NULL THEN
		lockhandle_id := start_id;
            END IF;
        END IF;
    
        -- Create or refresh the entry in the dbms_lock.dbms_lock_allocated
        -- table and remove the expired ones, in an autonomous transaction.
        query := format('SELECT dbms_lock.register_named_lock(%L::pg_catalog.varchar, %L::pg_catalog.int8, %L::pg_catalog.int4)', lockname, lockhandle_id, expiration_secs);
        query := format('SELECT (h).pid, (h).cookie FROM %I.pg_background_launch(%L::pg_catalog.text, 0) as h', bgschema, query);
        EXECUTE query INTO lockpid, lockcookie_id;
        query := format('SELECT * FROM %I.pg_background_result(%s::pg_catalog.int4, %s::pg_catalog.int8) as (result pg_catalog.int8)', bgschema, lockpid, lockcookie_id);
        EXECUTE query;

	-- Set output parameter
	lockhandle := lockhandle_id::varchar;
    EXCEPTION
      WHEN OTHERS THEN
        RAISE EXCEPTION 'cannot register named dbms_lock advisory lock (%) into table dbms_lock.dbms_lock_allocated: %', lockname, SQLERRM;
    END;
END;
$$;
