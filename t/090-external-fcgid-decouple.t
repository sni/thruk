use warnings;
use strict;
use File::Temp qw/tempdir/;
use POSIX;
use Socket;
use Test::More;

plan skip_all => 'Author test. Set $ENV{TEST_AUTHOR} to a true value to run.' unless $ENV{TEST_AUTHOR};
plan tests => 9;

use_ok("Thruk::Utils::External");

# FCGI teardown (libfcgi WriteCloseRecords) writes EOF + END_REQUEST records to
# the request transport fd when the FCGI::Request is destroyed. A detached
# job's log_archive file must not reuse one of those closed socket fd numbers,
# or the teardown bytes land in the log. _decouple_fcgid() reserves them.
#
# _decouple_fcgid calls setsid and closes fds 0-10 that are sockets, so run it
# in a forked child and collect the result through a temp file (not a pipe, so
# the report survives the fd closing).
# keep the handles alive so the fds stay open for the child
our @KEEP_SOCKETS;
sub socket_fd {
    my($a, $b);
    socketpair($a, $b, AF_UNIX(), SOCK_STREAM, 0) or die("socketpair failed: $!");
    close($a);
    push(@KEEP_SOCKETS, $b);
    return(fileno($b));
}

sub probe {
    my(@sock_fds) = @_;
    my $dir  = tempdir(CLEANUP => 0);
    my $log  = "$dir/log";
    my $out  = "$dir/report";
    my $pid  = fork();
    die("fork failed: $!") unless defined $pid;
    if(!$pid) {
        Thruk::Utils::External::_decouple_fcgid();
        my $status = join(" ", map {
            my $t = readlink("/proc/self/fd/$_") // 'closed';
            $_.($t eq '/dev/null' ? 'R' : 'F');
        } @sock_fds);
        open(my $lfh, '>', $log) or die("child log open failed: $!");
        my $logfd = fileno($lfh);
        close($lfh);
        open(my $rfh, '>', $out) or die("child report open failed: $!");
        print $rfh "sock $status\nlogfd $logfd\n";
        close($rfh);
        POSIX::_exit(0);
    }
    waitpid($pid, 0);
    open(my $rfh, '<', $out) or die("parent report open failed: $!");
    local $/;
    my $report = <$rfh>;
    close($rfh);
    unlink($out, $log);
    return($report);
}

# single transport socket, as fcgid hands the request
my $fd = socket_fd();
my $report = probe($fd);
like($report, qr/$fd R/mx, "single closed fcgi socket fd is reserved to /dev/null");
my($logfd) = $report =~ /logfd (\d+)/m;
ok(defined $logfd, "child reported the log file fd");
isnt($logfd, $fd, "log file opened after decouple does not reuse the freed socket fd");

# multiple transport sockets, as FCGI::PM can hand out
@KEEP_SOCKETS = ();
my @fds = map { socket_fd() } 1..3;
$report = probe(@fds);
for my $fd (@fds) {
    like($report, qr/$fd R/mx, "fcgi socket fd $fd is reserved to /dev/null");
}
my($logfd2) = $report =~ /logfd (\d+)/m;
ok(defined $logfd2, "child reported the log file fd");
my $reused  = grep { $_ == $logfd2 } @fds;
is(0 + $reused, 0, "log file opened after decouple does not reuse any freed socket fd");

done_testing();
