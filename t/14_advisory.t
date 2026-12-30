use Test::Simple tests => 5;

$ENV{LANG}='C';

# Test that the advisory locks taken outside of dbms_lock with the same
# objid, by this session or by another one, are not taken for the lock
# of dbms_lock.request() and dbms_lock.release().

# The first session holds unrelated advisory locks during 4 seconds
$ret = `nohup psql -X -d regress_dbms_lock -f test/sql/advisory1.sql > results/advisory1.out 2>&1 &`;
ok( $? == 0, "test for other advisory locks, session 1");

sleep(1);

$ret = `psql -X -d regress_dbms_lock -f test/sql/advisory2.sql > results/advisory2.out 2>&1`;
ok( $? == 0, "test for other advisory locks, session 2");

sleep(4);

$ret = `psql -X -d regress_dbms_lock -c "SELECT classid, objid, objsubid, mode FROM pg_locks WHERE locktype = 'advisory' AND database = (SELECT oid FROM pg_database WHERE datname = current_database()) ORDER BY 1, 2, 3;" >> results/advisory2.out 2>&1`;
ok( $? == 0, "pending advisory locks");

$ret = `diff results/advisory1.out test/expected/advisory1.out 2>&1`;
ok( $? == 0, "diff for other advisory locks, session 1");

$ret = `diff results/advisory2.out test/expected/advisory2.out 2>&1`;
ok( $? == 0, "diff for other advisory locks, session 2");
