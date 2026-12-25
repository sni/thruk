use warnings;
use strict;
use POSIX ();
use Test::More;

BEGIN {
    plan skip_all => 'backends required' if(!-s 'thruk_local.conf' and !defined $ENV{'PLACK_TEST_EXTERNALSERVER_URI'});
    plan tests => 2131;
}

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

BEGIN {
    use_ok 'Thruk::Controller::cmd';
    use_ok('Thruk::Constants', ':peer_states');
    use_ok('Thruk::Utils::Auth');
};

TestUtils::set_test_user_token();
my $c              = TestUtils::get_c();
my($host,$service) = TestUtils::get_test_service();
my $hostgroup      = TestUtils::get_test_hostgroup();
my $servicegroup   = TestUtils::get_test_servicegroup();
my $post           = { test_only => 1, cmd_mod => 2, host => $host, 'service' => $service, 'servicegroup' => $servicegroup, 'hostgroup' => $hostgroup };

subtest 'bulk commands cannot contain additional command frames' => sub {
    my @sent;
    no warnings 'redefine';
    local *Thruk::Controller::cmd::_bulk_send_backend = sub {
        my(undef, $backend, $commands) = @_;
        push @sent, [$backend, [@{$commands}]];
        return 1;
    };

    my $valid = 'COMMAND [1] ADD_HOST_COMMENT;hostA;1;author;comment';
    for my $separator ("\n", "\r", "\r\n", "\n\n") {
        my @values = ($separator.$valid, $valid.$separator.'COMMAND [1] ADD_HOST_COMMENT;hostB;1;author;marker');
        push @values, $valid.$separator unless $separator eq "\n";
        for my $value (@values) {
            @sent = ();
            $c->stash->{'last_command_error'} = 'previous error';
            $c->stash->{'last_command_lines'} = ['previous command'];
            my $commands = {
                first  => [$valid],
                second => [(map { 'COMMAND [1] DEL_HOST_COMMENT;'.$_ } 1..101), $value],
            };
            ok(!Thruk::Controller::cmd::bulk_send($c, $commands), 'reject CR/LF remaining after chomp');
            is_deeply(\@sent, [], 'no backend or earlier bucket was sent');
            is($c->stash->{'last_command_error'}, 'command contains invalid CR/LF characters', 'report validation error');
            is_deeply($c->stash->{'last_command_lines'}, [], 'no stale command lines reported');
        }
    }

    my $commands = [$valid."\n", 'COMMAND [1] ADD_HOST_COMMENT;hostB;1;author;literal \\n;extra'];
    ok(Thruk::Controller::cmd::bulk_send($c, { first => $commands }), 'allow trailing newline, separate commands and literal backslash-n');
    is_deeply(\@sent, [['first', $commands]], 'preserve valid command entries');
    ok(!defined $c->stash->{'last_command_error'}, 'clear previous error for a valid batch');
    done_testing();
};

# regression: a CR/LF in an object-name field becomes a second, independently framed
# command after do_send_command() splits the rendered text - the guard must reject
subtest 'object-name fields with embedded CR/LF are rejected, not split into a second command frame' => sub {
    local $c->{session} = { fake => 1 };

    my $params = $c->req->parameters;
    my $saved  = { %{$params} };
    my $restore = sub { %{$params} = %{$saved}; };

    # real command numbers whose templates interpolate the field without other required fields
    my %cmd_typ = ( host => '26', service => '30', hostgroup => '63', servicegroup => '109' );
    for my $field (qw/host service hostgroup servicegroup/) {
        for my $sep ("\n", "\r", "\r\n") {
            delete $c->stash->{'form_errors'};
            $c->stash->{'last_command_error'} = 'previous error';
            %{$params} = ( cmd_typ => $cmd_typ{$field}, com_author => 'test', host => 'mon1', service => 'svc1',
                           $field => "mon1".$sep."DISABLE_NOTIFICATIONS" );
            Thruk::Controller::cmd::do_send_command($c);
            # no command frame may be queued, whatever the return value is
            my @queued = map { @{$_} } values %{$c->stash->{'commands2send'} // {}};
            is(scalar @queued, 0, "$field: no command queued");
            is($c->stash->{'last_command_error'}, 'previous error', "$field rejected before any send was attempted");
            my $msg = ($c->stash->{'form_errors'}->[0] // {})->{'message'} // '';
            like($msg, qr/^\Q$field\E contains invalid CR\/LF characters$/m, "$field error recorded for the right field");
        }
    }
    $restore->();
    done_testing();
};

# regression: the expire-ack branch appends the raw end_time (or expire_time
# copied into it) to com_data after the strip, so a CR/LF in a date field
# becomes a second, independently framed command
subtest 'expire-ack date fields with embedded CR/LF are rejected, not split into a second command frame' => sub {
    local $c->{session} = { fake => 1 };

    my $params = $c->req->parameters;
    my $saved  = { %{$params} };
    my $restore = sub { %{$params} = %{$saved}; };

    for my $field (qw/end_time expire_time/) {
        for my $sep ("\n", "\r", "\r\n") {
            delete $c->stash->{'form_errors'};
            $c->stash->{'last_command_error'} = 'previous error';
            %{$params} = ( cmd_typ => '33', com_author => 'test', host => 'mon1', use_expire => 1,
                           com_data => 'ack', $field => "2026-11-20 10:00:00".$sep."DISABLE_NOTIFICATIONS" );
            Thruk::Controller::cmd::do_send_command($c);
            # no command frame may be queued, whatever the return value is
            my @queued = map { @{$_} } values %{$c->stash->{'commands2send'} // {}};
            is(scalar @queued, 0, "$field: no command queued");
            is($c->stash->{'last_command_error'}, 'previous error', "$field rejected before any send was attempted");
            my $msg = ($c->stash->{'form_errors'}->[0] // {})->{'message'} // '';
            like($msg, qr/^\Q$field\E contains invalid CR\/LF characters$/m, "$field error recorded for the right field");
        }
    }
    $restore->();
    done_testing();
};

# regression: not every caller of do_send_command() comes through index()
# (ex.: the panorama reschedule). The free-text fields must be stripped by the
# function itself, before it renders the template and splits it on newlines
subtest 'free-text fields with embedded CR/LF are stripped without index(), not split into a second command frame' => sub {
    local $c->{session} = { fake => 1 };
    local $c->stash->{'commands2send'} = {};

    my $params = $c->req->parameters;
    my $saved  = { %{$params} };
    my $restore = sub { %{$params} = %{$saved}; };

    # real command numbers whose templates interpolate the field
    my %cmd_typ = ( com_data => '1', plugin_output => '87', performance_data => '87' );
    for my $field (qw/com_data plugin_output performance_data/) {
        for my $sep ("\n", "\r", "\r\n") {
            $c->stash->{'commands2send'} = {};
            %{$params} = ( cmd_typ => $cmd_typ{$field}, com_author => 'test', host => $host, plugin_state => 0,
                           com_data => 'comment', plugin_output => 'output',
                           $field => "first".$sep."DISABLE_NOTIFICATIONS" );
            Thruk::Controller::cmd::do_send_command($c);
            my @queued = map { @{$_} } values %{$c->stash->{'commands2send'} // {}};
            is(scalar @queued, 1, "$field: exactly one command queued");
            like($queued[0] // '', qr/^COMMAND\ \[\d+\]\ (?:ADD_HOST_COMMENT|PROCESS_HOST_CHECK_RESULT);.*firstDISABLE_NOTIFICATIONS/m, "$field: CR/LF stripped from the queued command");
        }
    }
    $restore->();
    done_testing();
};

# regression: the CLI send_command action authorizes only the first line of a
# query, while the backend executes every COMMAND line as its own request
subtest 'cli send_command authorizes every command line of a query' => sub {
    require Thruk::Utils::CLI;
    my $c      = TestUtils::get_c();
    my $denied = 'permission denied - sending this command requires admin permissions.';
    no warnings 'redefine';
    local *Thruk::Utils::CLI::_authorize_command = sub {
        my(undef, $cmd_name) = @_;
        return($cmd_name eq 'disable_host_check') ? 1 : undef;
    };
    my $one = 'COMMAND [1] DISABLE_HOST_CHECK;mon1';
    my $two = "COMMAND [1] DISABLE_HOST_CHECK;mon1\nCOMMAND [1] DISABLE_NOTIFICATIONS";
    is(Thruk::Utils::CLI::_authorize_send_command($c, { args => ['command', $two] }), $denied, 'the second COMMAND line is authorized too');
    is(Thruk::Utils::CLI::_authorize_send_command($c, { args => ['command', $one] }), undef, 'a single permitted command line still passes');
    is(Thruk::Utils::CLI::_authorize_send_command($c, { args => ['command', "COMMAND [1] DISABLE_NOTIFICATIONS\n".$one] }), $denied, 'a forbidden first line is refused');
    done_testing();
};

subtest 'cli raw queries reject mixed reads and commands' => sub {
    require Thruk::Utils::CLI;
    local $ENV{'THRUK_TEST_NO_LOG'} = "";
    my $command = 'COMMAND [1] TEST_ONLY';
    for my $query ("$command\nGET hosts", "GET hosts\n$command") {
        is(Thruk::Utils::CLI::_authorize_raw_query($c, { args => [$query] }),
           'permission denied - mixed GET/COMMAND query.', 'mixed paragraph is refused');
    }
    is(scalar(grep /rejected mixed GET\/COMMAND query/, split /\n/, $ENV{'THRUK_TEST_NO_LOG'}), 2, 'both rejections are logged');
    done_testing();
};

subtest 'recurring downtime handoff keeps host targeting and rejects mixed selections' => sub {
    my $hosts  = $c->db->get_hosts( filter => [ Thruk::Utils::Auth::get_auth_filter( $c, 'hosts' ) ], columns => [qw/name peer_key/], limit => 2 );
    my($host1, $bk1, $host2, $bk2) = ($hosts->[0]->{'name'}, $hosts->[0]->{'peer_key'}, $hosts->[1]->{'name'}, $hosts->[1]->{'peer_key'});
    my $svcs   = $c->db->get_services( filter => [ Thruk::Utils::Auth::get_auth_filter( $c, 'services' ) ], columns => [qw/host_name description peer_key/], limit => 1 );
    my($s_host, $s_desc, $s_bk)   = (@{$svcs->[0]}{qw/host_name description peer_key/});

    # a host selection opens the editor with the host target and the all-services option
    my $page = TestUtils::test_page(
        'url'  => '/thruk/cgi-bin/cmd.cgi',
        'post' => {
              'quick_command'      => '2',
              'recurring'          => '1',
              'hostserviceoptions' => '1',
              'com_data'           => 'handoff',
              'selected_hosts'     => "$host1;;$bk1~~$host2;;$bk2",
        },
        'like' => [ qr/<option[^>]*\bselected[^>]*>Host<\/option>/ ],
    );
    my $hostval = '';
    $hostval = $1 if $page->{'content'} =~ m/<input[^>]*id="host"[^>]*value="([^"]*)"/;
    like($hostval, qr/\Q$host1\E/, 'first host is kept');
    like($hostval, qr/\Q$host2\E/, 'second host is kept');
    my $sel = '';
    $sel = $1 if $page->{'content'} =~ m/<select[^>]*name="hostserviceoptions"[^>]*>(.*?)<\/select>/s;
    like($sel, qr/value="1"\s+selected/, 'all-services option is kept');

    # a mixed host and service selection is not one recurring downtime
    TestUtils::test_page(
        'url'  => '/thruk/cgi-bin/cmd.cgi',
        'post' => {
              'quick_command'     => '2',
              'recurring'         => '1',
              'com_data'          => 'mixed',
              'referer'           => 'status.cgi',
              'selected_hosts'    => "$host1;;$bk1",
              'selected_services' => "$s_host;$s_desc;$s_bk",
        },
        'redirect' => 1,
        'location' => 'status\.cgi',
    );
    TestUtils::test_page(
        'url'             => '/thruk/cgi-bin/extinfo.cgi?type=6',
        'like'            => 'mixed host and service selections are not supported',
        'fail_message_ok' => 1,
    );
    TestUtils::set_cookie('thruk_message', '', 1);
    done_testing();
};

# test quick commands
my $backends = $c->db->get_peers();
@{$backends} = grep { !defined $_->{disabled} || $_->{disabled} != HIDDEN_LMD_PARENT } @{$backends}; # remove lmd parents, for this test
SKIP: {
    my $num = 22;
    skip "test is useless with only a single backend",                $num if (scalar @{$backends} <= 1);
    skip "test is requires authorized_for_all_service_commands role", $num if !$c->user->check_user_roles('authorized_for_all_service_commands');
    skip "test is requires authorized_for_all_host_commands role",    $num if !$c->user->check_user_roles('authorized_for_all_host_commands');

    local $ENV{'THRUK_TEST_NO_LOG'} = '';
    local $ENV{'THRUK_TEST_NO_AUDIT_LOG'} = 1;
    my $backend_error = '400: Failed validation of service as type service (argument 0)';

    TestUtils::test_page(
        'url'      => '/thruk/cgi-bin/cmd.cgi',
        'post'     => {
              'quick_command'       => '1',
              'selected_hosts'      => '',
              'selected_services'   => "host1;svc1;".$backends->[0]->{'key'}.'~~host1;svc1;'.$backends->[1]->{'key'},
              'spread'              => '0',
              'start_time'          => POSIX::strftime("%Y-%m-%d %H:%M:%S", localtime(time()+10)),
              'referer'             => 'status.cgi',
        },
        'like'     => 'This item has moved',
        'redirect' => 1,
    );
    like($ENV{'THRUK_TEST_NO_AUDIT_LOG'}, '/\['.$backends->[0]->{'name'}.'\] cmd: COMMAND \[\d+\] SCHEDULE_SVC_CHECK;host1;svc1;\d+/', 'got first command');
    like($ENV{'THRUK_TEST_NO_AUDIT_LOG'}, '/\['.$backends->[1]->{'name'}.'\] cmd: COMMAND \[\d+\] SCHEDULE_SVC_CHECK;host1;svc1;\d+/', 'got second command');

    like($ENV{'THRUK_TEST_NO_LOG'}, qr/\Q$backend_error\E/, 'backend rejection was logged');
    $ENV{'THRUK_TEST_NO_AUDIT_LOG'} = 1;
    $ENV{'THRUK_TEST_NO_LOG'}       = "";
    TestUtils::test_page(
        'url'      => '/thruk/cgi-bin/cmd.cgi',
        'post'     => {
              'cmd_mod'      => '2',
              'cmd_typ'      => '11',
              'start_time'   => POSIX::strftime("%Y-%m-%d %H:%M:%S", localtime(time()+10)),
              'referer'      => 'status.cgi',
              'backend'      => [$backends->[0]->{'key'}, $backends->[1]->{'key'}],
        },
        'like'     => 'This item has moved',
        'redirect' => 1,
    );
    my $backends_string = join(',', sort ($backends->[0]->{'name'}, $backends->[1]->{'name'}));
    like($ENV{'THRUK_TEST_NO_AUDIT_LOG'}, '/\['.$backends_string.'\] cmd: COMMAND \[\d+\] DISABLE_NOTIFICATIONS/', 'got combined command');
};

$ENV{'THRUK_TEST_NO_AUDIT_LOG'} = 1;
$ENV{'THRUK_TEST_NO_LOG'}       = "";

TestUtils::test_page(
    'url'      => '/thruk/cgi-bin/cmd.cgi?cmd_typ=96&host='.$host.'&backend='.$backends->[0]->{'key'}.'&backend='.$backends->[0]->{'key'},
    'like'     => 'Command Options',
);


for my $file (sort glob("templates/cmd/*")) {
    next if($file eq '.' or $file eq '..');

    # normal commands
    if($file =~ m/templates\/cmd\/cmd_typ_(\d+)\.tt/mx) {
        next if($1 == 200 || $1 == 201);
        $post->{cmd_typ} = $1;
        TestUtils::test_page(
            'url'     => '/thruk/cgi-bin/cmd.cgi?cmd_typ='.$1,
            'like'    => 'External Command Interface',
        );
        TestUtils::test_page(
            'url'     => '/thruk/cgi-bin/cmd.cgi',
            'post'    => $post,
            'like'    => 'External Command Interface',
        );
    }

    # quick commands
    elsif($file =~ m/templates\/cmd\/cmd_typ_c(\d+)\.tt/mx) {
        TestUtils::test_page(
            'url'     => '/thruk/cgi-bin/cmd.cgi?quick_command='.$1.'&confirm=no',
            'like'    => 'External Command Interface',
        );
    }
    else {
        BAIL_OUT("$0: found file which does not match cmd template: ".$file);
    }
}
