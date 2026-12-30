use Test::Simple tests => 2;

$ENV{LANG}='C';

# Test that dbms_lock.allocate_unique() does not depend on the search_path
# of the caller, nor on the schema where pg_background is installed.

$ret = `psql -X -d regress_dbms_lock -f test/sql/search_path.sql > results/search_path.out 2>&1`;
ok( $? == 0, "test for allocate_unique and the search_path");

$ret = `diff results/search_path.out test/expected/search_path.out 2>&1`;
ok( $? == 0, "diff for allocate_unique and the search_path");
