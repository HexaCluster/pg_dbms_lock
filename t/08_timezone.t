use Test::Simple tests => 2;

$ENV{LANG}='C';

# Test that the expiration of named locks does not depend on the time zone of the sessions

$ret = `psql -X -d regress_dbms_lock -f test/sql/timezone.sql > results/timezone.out 2>&1`;
ok( $? == 0, "test for timezone");

$ret = `diff results/timezone.out test/expected/timezone.out 2>&1`;
ok( $? == 0, "diff for timezone");
