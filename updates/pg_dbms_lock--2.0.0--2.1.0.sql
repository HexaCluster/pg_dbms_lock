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
    expire_date timestamp;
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
	-- Set the expire date
	expire_date = clock_timestamp() + (expiration_secs::text || ' seconds')::interval;

	-- Verify if the lockhandle already exists
        SELECT lockid INTO lockhandle_id FROM dbms_lock.dbms_lock_allocated WHERE name = lockname;

        -- Get a new lock id based on lockid > start_id
        IF lockhandle_id IS NULL THEN
            SELECT max(lockid) + 1 INTO lockhandle_id FROM dbms_lock.dbms_lock_allocated;
            IF lockhandle_id IS NULL THEN
		lockhandle_id := start_id;
            END IF;
        END IF;
    
        -- Create an entry in the dbms_lock.dbms_lock_allocated table
        -- that will be completed by the call to dbms_lock.request
        query := format('INSERT INTO dbms_lock.dbms_lock_allocated VALUES (%L, %s, %L) ON CONFLICT (name) DO UPDATE SET expiration = %L', lockname, lockhandle_id, expire_date::timestamp(0), expire_date::timestamp(0));
        query := format('SELECT (h).pid, (h).cookie FROM %I.pg_background_launch(%L::pg_catalog.text, 0) as h', bgschema, query);
        EXECUTE query INTO lockpid, lockcookie_id;
        query := format('SELECT * FROM %I.pg_background_result(%s::pg_catalog.int4, %s::pg_catalog.int8) as (result pg_catalog.text)', bgschema, lockpid, lockcookie_id);
        EXECUTE query;

	-- Set output parameter
	lockhandle := lockhandle_id::varchar;

	-- Cleanup named locks that have expired
        DELETE FROM dbms_lock.dbms_lock_allocated WHERE expiration < clock_timestamp();
    EXCEPTION
      WHEN OTHERS THEN
        RAISE EXCEPTION 'cannot register named dbms_lock advisory lock (%) into table dbms_lock.dbms_lock_allocated: %', lockname, SQLERRM;
    END;
END;
$$;
