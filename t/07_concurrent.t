use Test::Simple tests => 5;

$ENV{LANG}='C';

# Test that dbms_lock.allocate_unique() returns the lock id registered for
# the lock name when other sessions allocate named locks at the same time.

# The first session takes its snapshot then waits 3 seconds before the
# call to dbms_lock.allocate_unique()
$ret = `nohup psql -X -d regress_dbms_lock -f test/sql/concurrent1.sql > results/concurrent1.out 2>&1 &`;
ok( $? == 0, "test for concurrent allocation, session 1");

sleep(1);

# The second session registers two named locks in the meantime
$ret = `psql -X -d regress_dbms_lock -f test/sql/concurrent2.sql > results/concurrent2.out 2>&1`;
ok( $? == 0, "test for concurrent allocation, session 2");

sleep(4);

$ret = `psql -X -d regress_dbms_lock -c "SELECT name, lockid FROM dbms_lock.dbms_lock_allocated ORDER BY lockid;" -c "TRUNCATE dbms_lock.dbms_lock_allocated;" >> results/concurrent2.out 2>&1`;
ok( $? == 0, "registered named locks");

$ret = `diff results/concurrent1.out test/expected/concurrent1.out 2>&1`;
ok( $? == 0, "diff for concurrent allocation, session 1");

$ret = `diff results/concurrent2.out test/expected/concurrent2.out 2>&1`;
ok( $? == 0, "diff for concurrent allocation, session 2");
