-- Only the exclusive (6) and shared (4) lock modes are supported, the
-- other ones must return 3 (parameter error).
SELECT dbms_lock.request(10, 5, 1);
SELECT dbms_lock.request('1073741824', 2, 1);
SELECT objid, mode FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid();
