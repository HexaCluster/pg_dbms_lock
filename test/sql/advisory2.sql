-- This session uses a two keys advisory lock for something else, the
-- lock 42 is not owned.
SELECT pg_advisory_lock(1, 42);
SELECT dbms_lock.request(42, 6, 1);
SELECT dbms_lock.release(42);
SELECT pg_advisory_unlock(1, 42);

-- An exclusive two keys advisory lock and a shared lock with the same objid
SELECT pg_advisory_lock(1, 7);
SELECT dbms_lock.request(7, 4, 1);
SELECT dbms_lock.release(7);
SELECT pg_advisory_unlock(1, 7);

-- The other session holds exclusive advisory locks with objid 9
SELECT dbms_lock.request(9, 4, 1);
SELECT dbms_lock.release(9);

-- Same with a lock handle
SELECT dbms_lock.request('1073741824', 4, 1);
SELECT dbms_lock.release('1073741824');

-- A negative lock id
SELECT dbms_lock.request(-5, 6, 1);
SELECT dbms_lock.request(-5, 6, 1);
SELECT dbms_lock.release(-5);

-- No lock must remain in this session
SELECT classid, objid, objsubid, mode FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid();
