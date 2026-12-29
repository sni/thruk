use warnings;
use strict;
use Errno qw/EPERM ESRCH/;
use File::Temp qw/tempdir/;
use Test::More;
use Time::HiRes ();

plan skip_all => 'Author test. Set $ENV{TEST_AUTHOR} to a true value to run.' unless $ENV{TEST_AUTHOR};

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

use_ok 'Thruk::Utils::External';

my($kill_result, $kill_errno);
BEGIN {
    # Simulate process probes without requiring different user accounts.
    *CORE::GLOBAL::kill = sub {
        $! = $kill_errno;
        return $kill_result;
    };
}

my $dir = tempdir(CLEANUP => 1);
for my $case (
    [1, 0,     1, 'live process'],
    [0, EPERM, 1, 'permission denied'],
    [0, ESRCH, 0, 'missing process'],
) {
    ($kill_result, $kill_errno, my $expected, my $description) = @{$case};
    open(my $fh, '>', $dir.'/pid') or die("open pid failed: $!");
    print {$fh} $$;
    close($fh) or die("close pid failed: $!");
    is(Thruk::Utils::External::_is_running(undef, $dir), $expected, $description);
    is(-e $dir.'/pid' ? 1 : 0, $expected, $description.' pid marker');
}

{
    require Thruk::Backend::Peer;
    no warnings qw/once redefine/;
    my $polls = 0;
    local *Thruk::Backend::Peer::job_data = sub { return { is_running => ++$polls == 1, rc => 0 }; };
    my $peer = bless { name => 'local', key => 'local' }, 'Thruk::Backend::Peer';
    my $start = Time::HiRes::time();
    Thruk::Utils::External::wait_for_peer_job(undef, $peer, 'test', 0.1);
    cmp_ok(Time::HiRes::time() - $start, '>=', 0.09, 'wait between polls for a fractional interval');
}

{
    my $c = TestUtils::get_c();
    local $c->config->{'var_path'} = $dir;
    mkdir "$dir/jobs" or die $!;
    srand(42);
    my $expected = grep { rand(100) < 10 } 1..100;
    srand(42);
    my $runs = grep { defined((Thruk::Utils::External::cleanup_job_folders($c))[0]) } 1..100;
    is($runs, $expected, 'clean up jobs on 10 percent of starts');
}

done_testing();
