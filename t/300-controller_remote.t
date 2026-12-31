use warnings;
use strict;
use Cpanel::JSON::XS ();
use File::Temp qw/tempdir/;
use HTTP::Request::Common ();
use Test::More tests => 107;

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
for my $json (0, 1) {
    my($res, $ctx) = TestUtils::ctx_request(HTTP::Request::Common::POST(
        '/thruk/cgi-bin/remote.cgi?backend=site*&json='.$json, [data => '{"credential":"invalid!"}']));
    is($res->code, 403, 'reject invalid credentials');
    ok(!$ctx->stash->{'defaults_added'}, 'skip page defaults on authentication failure');
    if($json) {
        is_deeply(Cpanel::JSON::XS::decode_json($res->content),
            {failed => Cpanel::JSON::XS::true(), code => 403, message => 'wrong authentication key'}, 'minimal JSON error');
    } else {
        is($res->content_type, 'text/plain', 'plain text error');
    }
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

    local $c->config->{'tmp_path'} = tempdir(CLEANUP => 1);
    my $file = $c->config->{'tmp_path'}.'/graph_output.test';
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

    # --if-exists only suppresses the case where the host/service exists but
    # has no action or notes url with a valid graph. A failed export and a
    # missing host/service still fail and print an error.
    local $ENV{'THRUK_TEST_NO_LOG'};
    $ENV{'THRUK_TEST_NO_LOG'} = '';
    # a graph url exists but the export returns no image
    local *Thruk::Utils::get_perf_image = sub { $c->stash->{'last_graph_output'} = 'no valid image'; $c->stash->{'last_graph_reason'} = 'no valid image'; return ''; };
    my $res2 = Thruk::Utils::CLI::_run_commands($c, {action => 'graph', commandoptions => ['--host=test', '--width=103']}, 'local');
    is($res2->{'rc'}, 1, 'failed graph export fails');
    like($ENV{'THRUK_TEST_NO_LOG'}, qr/no valid image/, 'failed graph export warns about the exporter output');
    like($ENV{'THRUK_TEST_NO_LOG'}, qr/export failed: no valid image/, 'failed graph export prints the error reason');
    $ENV{'THRUK_TEST_NO_LOG'} = '';
    $res2 = Thruk::Utils::CLI::_run_commands($c, {action => 'graph', commandoptions => ['--host=test', '--width=103', '--if-exists']}, 'local');
    is($res2->{'rc'}, 1, '--if-exists does not suppress a failed graph export');
    like($ENV{'THRUK_TEST_NO_LOG'}, qr/no valid image/, '--if-exists still warns about a failed graph export');

    delete $c->stash->{'last_graph_output'};
    local *Thruk::Utils::get_perf_image = sub { $c->stash->{'last_graph_no_url'} = 1; return ''; }; # no valid graph url
    $ENV{'THRUK_TEST_NO_LOG'} = '';
    $res2 = Thruk::Utils::CLI::_run_commands($c, {action => 'graph', commandoptions => ['--host=test', '--width=104']}, 'local');
    is($res2->{'rc'}, 1, 'graph without a valid url fails');
    like($ENV{'THRUK_TEST_NO_LOG'}, qr/could not export any image/, 'graph without a valid url prints a warning');
    $ENV{'THRUK_TEST_NO_LOG'} = '';
    $res2 = Thruk::Utils::CLI::_run_commands($c, {action => 'graph', commandoptions => ['--host=test', '--width=104', '--if-exists']}, 'local');
    is($res2->{'rc'}, 0, '--if-exists suppresses a missing graph url');
    unlike($ENV{'THRUK_TEST_NO_LOG'}, qr/could not export any image/, '--if-exists prints no warning for a missing graph url');
}

###########################################################
# a missing host still fails and prints an error with --if-exists
SKIP: {
    skip "backends required", 4 if (scalar @{$backends} == 0);
    local $ENV{'THRUK_TEST_NO_LOG'};
    $ENV{'THRUK_TEST_NO_LOG'} = '';
    require Thruk::Utils::CLI;
    my $res3 = Thruk::Utils::CLI::_run_commands($c, {action => 'graph', commandoptions => ['--host=no-such-host-xyz', '--width=105']}, 'local');
    is($res3->{'rc'}, 1, 'graph for a missing host fails');
    like($ENV{'THRUK_TEST_NO_LOG'}, qr/no such host/, 'missing host prints an error');
    $ENV{'THRUK_TEST_NO_LOG'} = '';
    $res3 = Thruk::Utils::CLI::_run_commands($c, {action => 'graph', commandoptions => ['--host=no-such-host-xyz', '--width=105', '--if-exists']}, 'local');
    is($res3->{'rc'}, 1, '--if-exists does not suppress a missing host');
    like($ENV{'THRUK_TEST_NO_LOG'}, qr/no such host/, 'missing host still prints an error with --if-exists');
}
