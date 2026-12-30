-- This session has a snapshot taken before the other session registers
-- its named locks, it must get the lock id registered for the lock name.
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT count(*) FROM dbms_lock.dbms_lock_allocated;
SELECT pg_sleep(3);
CALL dbms_lock.allocate_unique('concurrent_job', NULL);
COMMIT;
