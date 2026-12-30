-- A NULL lock id, lock mode, timeout or release_on_commit must return 3
-- (parameter error) and a NULL lock handle must return 5 (illegal lock
-- handle), without waiting for the timeout and without taking a lock.
SET statement_timeout = '30s';
SELECT dbms_lock.request(NULL::integer);
SELECT dbms_lock.request(20, NULL);
SELECT dbms_lock.request(20, 6, NULL);
SELECT dbms_lock.request(20, 6, 1, NULL);
SELECT dbms_lock.request(NULL::varchar);
SELECT dbms_lock.request('1073741824', NULL);
SELECT dbms_lock.request('1073741824', 6, NULL);
SELECT dbms_lock.request('1073741824', 6, 1, NULL);
SELECT dbms_lock.release(NULL::integer);
SELECT dbms_lock.release(NULL::varchar);
RESET statement_timeout;
SELECT objid, mode FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid();
