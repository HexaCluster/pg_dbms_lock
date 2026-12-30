use Test::Simple tests => 2;

$ENV{LANG}='C';

# Test that named locks that have expired can be allocated again in the same transaction

$ret = `psql -X -d regress_dbms_lock -f test/sql/expired.sql > results/expired.out 2>&1`;
ok( $? == 0, "test for expired");

$ret = `diff results/expired.out test/expected/expired.out 2>&1`;
ok( $? == 0, "diff for expired");
