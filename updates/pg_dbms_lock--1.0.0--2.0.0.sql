CREATE OR REPLACE PROCEDURE dbms_lock.allocate_unique (
	lockname IN varchar,
	lockhandle INOUT varchar,
	expiration_secs IN integer DEFAULT 864000)
    SECURITY DEFINER
    LANGUAGE PLPGSQL
    AS $$
DECLARE
    query text;
    lockhandle_id int;
    lockcookie_id bigint;
    lockpid int;
    expire_date timestamp;
    start_id int := 1073741824; -- Lock ids associated to lock name must be taken from this value
BEGIN
    IF lockname IS NULL THEN
	RAISE EXCEPTION 'Parameter error';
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
        query := 'SELECT (h).pid, (h).cookie FROM pg_background_launch(' || quote_literal(query) || ') as h';
        EXECUTE query INTO lockpid, lockcookie_id;
        query := 'SELECT * FROM pg_background_result(' || lockpid || ', ' || lockcookie_id || ') as (result TEXT)';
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

