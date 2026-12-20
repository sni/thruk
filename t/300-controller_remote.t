use warnings;
use strict;
use Test::More tests => 98;

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
    $ENV{'THRUK_TEST_NO_LOG'} = 1;
}

use_ok 'Thruk::Controller::remote';
use_ok 'Thruk::Config';

TestUtils::test_page(
    'url'          => '/thruk/cgi-bin/remote.cgi',
    'like'         => 'OK',
    'skip_doctype' => 1,
);

TestUtils::test_page(
    'url'          => '/thruk/cgi-bin/remote.cgi?startup',
    'like'         => 'startup done',
    'skip_doctype' => 1,
);

TestUtils::test_page(
    'url'          => '/thruk/cgi-bin/remote.cgi?compile',
    'like'         => '(already compiled|\d+ templates precompiled in \d+\.\d+s)',
    'skip_doctype' => 1,
);

TestUtils::test_page(
    'url'          => '/thruk/cgi-bin/remote.cgi?log',
    'post'         => { 'test log data' => '' },
    'like'         => 'OK',
    'skip_doctype' => 1,
);

# make sure we have a secret key
if(!Thruk::Config::secret_key()) {
    require Thruk;
    local $ENV{'THRUK_MODE'} = 'FASTCGI';
    Thruk::_create_secret_file();
}
# a key with a false value is still a key: it must be refused, not replaced by another login
for my $key ('"0"', '0') {
    TestUtils::test_page(
        'url'          => '/thruk/cgi-bin/remote.cgi',
        'post'         => { data => '{"options":{"action": "raw", "sub":"Thruk::Config::get_thruk_version"},"credential":'.$key.'}' },
        'code'         => 403,
        'like'         => 'wrong authentication key',
    );
}

# backends required for this test
my $c        = TestUtils::get_c();
my $backends = $c->db->get_peers();
SKIP: {
    skip "backends required", 7 if (scalar @{$backends} == 0);
    TestUtils::test_page(
        'url'          => '/thruk/cgi-bin/remote.cgi',
        'post'         => { data => '{"options":{"action": "raw", "sub":"get_processinfo"},"credential":"'.Thruk::Config::secret_key().'"}' },
        'like'         => ['version', 'configtool', 'data_source_version'],
        'unlike'       => ['ARRAY'],
    );
};

###########################################################
# Lifecycle commands must never signal real workers in this test.
{
    require Thruk::Utils::CLI;
    require Thruk::Authentication::User;
    no warnings qw/redefine once/;
    my $stops = 0;
    my $roles;
    local *Thruk::stop_all = sub { $stops++; return 1; };
    local *Thruk::Context::authenticate = sub {
        my($ctx, %args) = @_;
        return 0 unless $args{'apikey'} eq 'dummykey';
        $ctx->{'user'} = bless({roles => $roles}, 'Thruk::Authentication::User');
        return 1;
    };
    local $c->{'user'};

    for my $role ([], ['authorized_for_read_only'], ['authorized_for_admin']) {
        $roles = $role;
        my $admin = grep { $_ eq 'authorized_for_admin' } @{$roles};
        for my $action ('stop', 'restart') {
            $stops = 0;
            my $res = Thruk::Utils::CLI::from_fcgi($c,
                '{"credential":"dummykey","options":{"action":"'.$action.'","src":"local"}}');
            is($res->{'rc'}, $admin ? 0 : 1, $action.' remote exit status for '.join(',', @{$roles}));
            like($res->{'output'}, $admin ? qr/^OK -/ : qr/admin privileges required/, $action.' remote output');
            is($stops, $admin ? 1 : 0, $action.' only stops workers for remote admins');
        }
    }

    $c->{'user'} = bless({roles => []}, 'Thruk::Authentication::User');
    for my $action ('stop', 'restart') {
        $stops = 0;
        my $res = Thruk::Utils::CLI::_run_commands($c, {action => $action}, 'local');
        is($res->{'rc'}, 0, $action.' local exit status');
        like($res->{'output'}, qr/^OK -/, $action.' local output');
        is($stops, 1, $action.' remains available to trusted local CLI');
    }
}

###########################################################
# a key is checked as one string, one well formed line in a multi-line value must not pass
{
    no warnings qw/redefine once/;
    my $key = "key\n+/+";
    local *Thruk::Config::secret_key = sub { return $key; };
    TestUtils::test_page(
        'url'          => '/thruk/cgi-bin/remote.cgi',
        'post'         => { data => '{"options":{"action": "raw", "sub":"get_processinfo"},"credential":"key\n+/+"}' },
        'code'         => 403,
        'like'         => ['wrong authentication key'],
        'skip_doctype' => 1,
    );
}

###########################################################
# graph -o writes files on the local command line only, not for remote requests
{
    require Thruk::Utils::CLI;
    require Thruk::Authentication::User;
    no warnings qw/redefine once/;
    local *Thruk::Utils::get_perf_image = sub { return "testimage"; };
    local *Thruk::Context::authenticate = sub {
        my($ctx, %args) = @_;
        return 0 unless $args{'apikey'} eq 'dummykey';
        $ctx->{'user'} = bless({roles => ['authorized_for_admin']}, 'Thruk::Authentication::User');
        return 1;
    };
    local $c->{'user'};

    my $file = $c->config->{'tmp_path'}.'/graph_output_'.$$.'.test';
    unlink($file);
    my $res = Thruk::Utils::CLI::from_fcgi($c,
        '{"credential":"dummykey","options":{"action":"graph","commandoptions":["--host=test","--width=101","-o","'.$file.'"]}}');
    is($res->{'rc'}, 1, 'graph -o remote exit status');
    like($res->{'output'}, qr/only available from the local command line/, 'graph -o remote output');
    ok(!-e $file, 'graph -o writes no file for remote requests, not even for admins');

    $c->{'user'} = bless({roles => []}, 'Thruk::Authentication::User');
    $res = Thruk::Utils::CLI::_run_commands($c, {action => 'graph', commandoptions => ['--host=test', '--width=102', '-o', $file]}, 'local');
    is($res->{'rc'}, 0, 'graph -o local exit status');
    like($res->{'output'}, qr/graph written to/, 'graph -o local output');
    ok(-s $file, 'graph -o still writes the file for the local cli without any role');
    unlink($file, glob($c->config->{'tmp_path'}.'/graphs/test__HOST_-*-10[12]-300.png'));
}
