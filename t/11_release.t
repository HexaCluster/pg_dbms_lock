use Test::Simple tests => 2;

$ENV{LANG}='C';

# Test the return code of a release for a lock that is not owned

$ret = `psql -X -d regress_dbms_lock -f test/sql/release.sql > results/release.out 2>&1`;
ok( $? == 0, "test for release");

$ret = `diff results/release.out test/expected/release.out 2>&1`;
ok( $? == 0, "diff for release");
