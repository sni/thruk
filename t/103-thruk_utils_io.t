use warnings;
use strict;
use Cwd ();
use File::Temp qw/tempdir tempfile/;
use Test::More;
use utf8;

use Thruk::Utils::Encode ();

plan skip_all => 'internal test only' if defined $ENV{'PLACK_TEST_EXTERNALSERVER_URI'};
plan tests => 57;

use_ok('Thruk::Utils::IO');
use_ok('Thruk::Config');

my $testdata = { data => [
    'string',
    12345,
    { nested => ['list'] },
    '€',
    'öäüß',
    '的',
    '€ öäüß 的',
]};
my($fh, $file) = tempfile();
unlink($file);
close($fh);

ok(!-f $file, "file does not exist yet: ".$file);
Thruk::Utils::IO::json_lock_store($file, $testdata);
ok(-f $file, "file does not exist now: ".$file);

my $readdata = Thruk::Utils::IO::json_lock_retrieve($file);
is_deeply($testdata, $readdata, 'data is the same');

ok(unlink($file), 'remove tempfile');

################################################################################
for my $data (@{$testdata->{'data'}}) {
    Thruk::Utils::IO::json_lock_store($file, [$data]);
    ok(-f $file, "file does not exist now: ".$file);

    my $readdata = Thruk::Utils::IO::json_lock_retrieve($file);
    is_deeply([$data], $readdata, 'data is the same');
    ok(unlink($file), 'remove tempfile');
}

################################################################################
my $hostname = `hostname`;
my(undef, $hostname2) = Thruk::Utils::IO::cmd("hostname");
is($hostname2, $hostname, "hostnames are equal");

my $hostname3 = Thruk::Utils::IO::cmd("hostname");
is($hostname3, $hostname, "hostnames are equal");

{
    require Thruk::Pool::Simple;
    local $SIG{'ALRM'} = 'IGNORE';
    my $pool = Thruk::Pool::Simple->new(size => 2, handler => sub {
        my($rc) = Thruk::Utils::IO::cmd($_[0], { timeout => 1 });
        return $rc;
    });
    $pool->add_bulk(['sleep 2', 'sleep 2']);
    is_deeply($pool->remove_all(), [[-1], [-1]], 'parallel commands time out independently');
}

################################################################################
# write utf8
for my $teststr (@{$testdata->{'data'}}) {
    next if ref $teststr;
    {
        local $SIG{__WARN__} = sub { };
        my $rc = Thruk::Utils::IO::write($file, $teststr);
        is($rc, 1, "write succeeded");
    };

    my $str = Thruk::Utils::IO::read($file);
    $str = Thruk::Utils::Encode::decode_any($str);
    is($str, $teststr, "read string matched");

    (undef, $str) = Thruk::Utils::IO::cmd("cat ".$file);
    is($str, $teststr, "read string from cat matched");
    ok(unlink($file), 'remove tempfile');
}

################################################################################
# a failed chmod must list the path without running it through a shell
SKIP: {
    skip("chmod does not fail as root", 3) if $> == 0;

    my $cwd = Cwd::getcwd();
    my $dir = tempdir(CLEANUP => 1);
    chdir($dir);
    my $link = $dir."/x';touch injected;'";
    ok(symlink("/dev/null", $link), "symlink to a file we cannot chmod created");
    local $ENV{'THRUK_TEST_NO_LOG'} = "";
    Thruk::Utils::IO::ensure_permissions('file', $link);
    like($ENV{'THRUK_TEST_NO_LOG'}, qr|failed\ to\ ensure\ permissions.*\n.*\Q$link\E\ \->\ /dev/null|mx, "warning for failed chmod contains the ls output");
    ok(!-e $dir."/injected", "no shell command from the path was run");
    chdir($cwd);
};
