-- A lock handle that is not a lock id returned by ALLOCATE_UNIQUE()
-- must return 5 (illegal lock handle).
SELECT dbms_lock.request('not_a_handle', 6, 1);
SELECT dbms_lock.request('99999999999', 6, 1);
SELECT dbms_lock.request('', 6, 1);
SELECT dbms_lock.request(' 1073741824', 6, 1);
SELECT dbms_lock.request('123', 6, 1);
SELECT dbms_lock.release('not_a_handle');
SELECT dbms_lock.release('99999999999');
SELECT dbms_lock.release('123');

-- A valid lock handle is still accepted
SELECT dbms_lock.request('1073741824', 6, 1);
SELECT dbms_lock.release('1073741824');
