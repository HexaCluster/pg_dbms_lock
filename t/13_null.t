use Test::Simple tests => 2;

$ENV{LANG}='C';

# Test that NULL parameters are reported as errors

$ret = `psql -X -d regress_dbms_lock -f test/sql/null.sql > results/null.out 2>&1`;
ok( $? == 0, "test for null");

$ret = `diff results/null.out test/expected/null.out 2>&1`;
ok( $? == 0, "diff for null");
