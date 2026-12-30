use Test::Simple tests => 2;

$ENV{LANG}='C';

# Test that an unsupported lock mode is reported as a parameter error

$ret = `psql -X -d regress_dbms_lock -f test/sql/lockmode.sql > results/lockmode.out 2>&1`;
ok( $? == 0, "test for lockmode");

$ret = `diff results/lockmode.out test/expected/lockmode.out 2>&1`;
ok( $? == 0, "diff for lockmode");
