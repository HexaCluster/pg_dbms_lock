-- The lock ids of named locks are in the range 1073741824 to 1999999999.
-- When the last id of the range is used, the first id that is not
-- registered anymore is taken.
TRUNCATE dbms_lock.dbms_lock_allocated;
INSERT INTO dbms_lock.dbms_lock_allocated VALUES ('range_last', 1999999999, clock_timestamp() + interval '1 day');
CALL dbms_lock.allocate_unique('range_a', NULL);
CALL dbms_lock.allocate_unique('range_b', NULL);
INSERT INTO dbms_lock.dbms_lock_allocated VALUES ('range_gap', 1073741827, clock_timestamp() + interval '1 day');
CALL dbms_lock.allocate_unique('range_c', NULL);
CALL dbms_lock.allocate_unique('range_d', NULL);
SELECT name, lockid FROM dbms_lock.dbms_lock_allocated ORDER BY lockid;

TRUNCATE dbms_lock.dbms_lock_allocated;
