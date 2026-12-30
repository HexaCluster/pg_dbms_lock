-- Releasing a lock that is not owned must return 4 with a lock id
-- as well as with a lock handle.
SELECT dbms_lock.release(555);
SELECT dbms_lock.release('1073741824');

-- A lock id out of the range of the user locks is a parameter error
SELECT dbms_lock.release(1073741824);
