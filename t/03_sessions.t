use Test::Simple tests => 10;

$ENV{LANG}='C';

# Test that an exclusive lock held by session 1 blocks the shared lock
# requests of sessions 2 and 3, and that both shared locks are then granted
# at the same time once the exclusive lock is released.
#
# The background sessions are started with fork/exec so that we can wait
# for them to terminate instead of relying on fixed sleeps (see issue #11).

my $DB = 'regress_dbms_lock';

# Start a psql session in background with its output redirected to $out,
# returns the pid of the child process.
sub start_session
{
	my ($sql, $out) = @_;

	my $pid = fork();
	die "ERROR: can not fork: $!\n" if (!defined $pid);
	if ($pid == 0)
	{
		open(STDOUT, '>', $out) or die "ERROR: can not write to $out: $!\n";
		open(STDERR, '>', '/dev/null');
		exec('psql', '-X', '-d', $DB, '-f', $sql) or exit(127);
	}

	return $pid;
}

# Wait for a background session to terminate, returns its exit code
sub wait_session
{
	my $pid = shift;

	waitpid($pid, 0);

	return $? >> 8;
}

# Poll pg_locks until an advisory lock in the given mode is granted,
# returns true when found before the timeout (in seconds).
sub wait_for_lock
{
	my ($mode, $timeout) = @_;

	for (my $i = 0; $i < $timeout * 10; $i++)
	{
		my $n = `psql -X -At -d $DB -c "SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND granted AND mode = '$mode' AND database = (SELECT oid FROM pg_database WHERE datname = current_database())"`;
		chomp($n);
		return 1 if ($n && $n > 0);
		select(undef, undef, undef, 0.1);
	}

	return 0;
}

# Session 1 takes the exclusive lock and holds it for 5 seconds
my $pid1 = start_session('test/sql/session1.sql', 'results/session1.out');

# Sessions 2 and 3 must not start before session 1 holds its exclusive
# lock, otherwise they could get their shared lock first.
ok( wait_for_lock('ExclusiveLock', 30), "session 1 holds the exclusive lock");

# Start the two others sessions in shared lock, they should be executed at quite the same time
my $pid2 = start_session('test/sql/session2.sql', 'results/session2.out');
my $pid3 = start_session('test/sql/session3.sql', 'results/session3.out');

# Wait for the three sessions to terminate
ok( wait_session($pid3) == 0, "test for session3 lock");
ok( wait_session($pid2) == 0, "test for session2 lock");
ok( wait_session($pid1) == 0, "test for session1 lock");

# Check the scheduling of the sessions instead of the truncated durations
# which depend on where in the second each timestamp falls:
#   - each session kept its lock at least the time of its sleep
#   - sessions 2 and 3 got their shared lock only after session 1 has
#     held the exclusive lock during its 5 seconds sleep
#   - sessions 2 and 3 held their shared lock at the same time
$ret = `psql -X -d $DB -f - > results/session.out 2>&1 <<'EOF'
WITH s AS (
    SELECT session,
           max(executed) FILTER (WHERE action = 'started') AS started,
           max(executed) FILTER (WHERE action = 'ended')   AS ended
    FROM lock_test GROUP BY session
)
SELECT s.session,
       s.ended - s.started >= CASE s.session WHEN 1 THEN interval '5 seconds'
                                             WHEN 2 THEN interval '2 seconds'
                                             WHEN 3 THEN interval '3 seconds'
                              END AS lock_held,
       CASE WHEN s.session = 1 THEN NULL
            ELSE s.started >= s1.started + interval '5 seconds'
       END AS waited_for_exclusive
FROM s CROSS JOIN (SELECT started FROM s WHERE session = 1) s1
ORDER BY s.session;

WITH s AS (
    SELECT session,
           max(executed) FILTER (WHERE action = 'started') AS started,
           max(executed) FILTER (WHERE action = 'ended')   AS ended
    FROM lock_test GROUP BY session
)
SELECT s2.started < s3.ended AND s3.started < s2.ended AS shared_locks_overlap
FROM s s2, s s3 WHERE s2.session = 2 AND s3.session = 3;
EOF`;
ok( $? == 0, "result for sessions 2 and 3 work");

$ret = `psql -X -d $DB -c "SELECT objid, mode FROM pg_locks WHERE objid IS NOT NULL AND locktype = 'advisory' AND database = (SELECT oid FROM pg_database WHERE datname = current_database()) ORDER BY objid;" >> results/session.out`;
ok( $? == 0, "pending advisory locks");

$ret = `diff results/session.out test/expected/session.out 2>&1`;
ok( $? == 0, "diff for exclusive/shared locks");

$ret = `diff results/session1.out test/expected/session1.out 2>&1`;
ok( $? == 0, "diff for exclusive/shared locks, session 1");

$ret = `diff results/session2.out test/expected/session2.out 2>&1`;
ok( $? == 0, "diff for exclusive/shared locks, session 2");

$ret = `diff results/session3.out test/expected/session3.out 2>&1`;
ok( $? == 0, "diff for exclusive/shared locks, session 3");

