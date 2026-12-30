use Test::Simple tests => 2;

$ENV{LANG}='C';

# Test that an invalid lock handle is reported as an illegal lock handle

$ret = `psql -X -d regress_dbms_lock -f test/sql/handle.sql > results/handle.out 2>&1`;
ok( $? == 0, "test for handle");

$ret = `diff results/handle.out test/expected/handle.out 2>&1`;
ok( $? == 0, "diff for handle");
