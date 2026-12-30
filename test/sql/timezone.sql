-- The expiration date of a named lock must not depend on the time zone
-- of the session that registers it or of the session that removes the
-- expired locks.
TRUNCATE dbms_lock.dbms_lock_allocated;
SET timezone = 'UTC';
CALL dbms_lock.allocate_unique('timezone_job', NULL, 3600);

-- Five hours and a half ahead of UTC
SET timezone = 'Asia/Kolkata';
CALL dbms_lock.allocate_unique('timezone_other', NULL, 3600);
SELECT name, lockid FROM dbms_lock.dbms_lock_allocated ORDER BY lockid;

-- Eight hours behind UTC
SET timezone = 'America/Los_Angeles';
CALL dbms_lock.allocate_unique('timezone_job', NULL, 3600);
SELECT name, lockid, expiration > clock_timestamp() + interval '59 minutes' AND expiration < clock_timestamp() + interval '61 minutes' AS expire_in_one_hour
    FROM dbms_lock.dbms_lock_allocated ORDER BY lockid;

RESET timezone;
TRUNCATE dbms_lock.dbms_lock_allocated;
