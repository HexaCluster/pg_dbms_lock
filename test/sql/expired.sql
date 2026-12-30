-- Two named locks that have expired are allocated again in the same
-- transaction. The first call removes the expired entry of the second lock,
-- the second call must not wait for the end of the transaction.
TRUNCATE dbms_lock.dbms_lock_allocated;
CALL dbms_lock.allocate_unique('expired_a', NULL, 1);
CALL dbms_lock.allocate_unique('expired_b', NULL, 1);
SELECT pg_sleep(3);

SET statement_timeout = '30s';
DO $$
DECLARE
    v_lockhandle varchar;
BEGIN
    CALL dbms_lock.allocate_unique('expired_a', v_lockhandle);
    RAISE NOTICE 'expired_a => %', v_lockhandle;
    CALL dbms_lock.allocate_unique('expired_b', v_lockhandle);
    RAISE NOTICE 'expired_b => %', v_lockhandle;
END;
$$;
RESET statement_timeout;

SELECT name, lockid FROM dbms_lock.dbms_lock_allocated ORDER BY lockid;

TRUNCATE dbms_lock.dbms_lock_allocated;
