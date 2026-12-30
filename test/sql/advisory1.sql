-- Unrelated advisory locks held by another session, with the same objid
-- than the locks requested by the second session.
SELECT pg_advisory_lock(5, 9);
SELECT pg_advisory_lock(4294967296 + 9);
SELECT pg_advisory_lock(5, 1073741824);
SELECT pg_sleep(4);
