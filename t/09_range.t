use Test::Simple tests => 2;

$ENV{LANG}='C';

# Test that the lock ids of named locks stay in the documented range

$ret = `psql -X -d regress_dbms_lock -f test/sql/range.sql > results/range.out 2>&1`;
ok( $? == 0, "test for range");

$ret = `diff results/range.out test/expected/range.out 2>&1`;
ok( $? == 0, "diff for range");
