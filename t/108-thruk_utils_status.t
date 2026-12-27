use warnings;
use strict;
use Cpanel::JSON::XS ();
use File::Temp qw/tempdir/;
use Test::More;
use utf8;

plan tests => 176;

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

undef $ENV{'THRUK_MODE'}; # do not die on backend errors

use_ok('Thruk::Utils');
use_ok('Thruk::Utils::Status');
use_ok('Monitoring::Livestatus::Class::Lite');

my $c = TestUtils::get_c();

{
    no warnings 'redefine';
    local *Thruk::Utils::check_csrf = sub { return 0; };
    local *Thruk::Context::check_user_roles = sub {
        my($c, $role) = @_;
        return $role eq 'authorized_for_read_only';
    };
    is_deeply([Thruk::Utils::Status::serveraction($c)], [1, 'permission denied for read only user'], 'read only users cannot run server actions');
    local *Thruk::Context::check_user_roles = sub { return 0; };
    is_deeply([Thruk::Utils::Status::serveraction($c)], [1, 'invalid request'], 'command users still require CSRF validation');
}

# resource file values must not reach user controlled link arguments (GHSA-p8w9-5369-c6wj)
{
    no warnings qw/once redefine/;
    local *Thruk::Utils::check_csrf = sub { return 1; };
    local *Thruk::Context::check_user_roles = sub { return 0; };

    my $dir = tempdir(CLEANUP => 1);
    my $local_res = $dir.'/local.res';
    my $peer_res  = $dir.'/peer.res';
    # $DASHBOARD_ID$ and $DASHBOARD_ICON$ are also supported request macros.
    # entries with these names must not be copied into the link table
    open(my $fh, '>', $local_res) or die($!);
    print $fh '$USER1$ = user1-local'."\n";
    print $fh '$SNMPCOMMUNITY$ = local-community'."\n";
    print $fh '$DASHBOARD_ID$ = dash-secret'."\n";
    print $fh '$DASHBOARD_ICON$ = icon-secret'."\n";
    close($fh);
    # peer resource file overrides the local keys and adds peer-only keys;
    # a fix that only strips the local file would leak the peer-only keys
    open($fh, '>', $peer_res) or die($!);
    print $fh '$USER1$ = peer-override'."\n";
    print $fh '$SNMPCOMMUNITY$ = peer-community'."\n";
    print $fh '$USER2$ = peer-user2-secret'."\n";
    print $fh '$PEERONLYCOMMUNITY$ = peer-only-secret'."\n";
    close($fh);

    my @ran;
    local *Thruk::Utils::IO::cmd = sub {
        my($cmd, $options) = @_;
        push @ran, @{$cmd};
        return(0, '');
    };

    my $peer = {
        key            => 'b-peer',
        name           => 'peer',
        type           => 'livestatus',
        resource_file  => $peer_res,
    };
    local *Thruk::Backend::Manager::get_peer_by_key = sub {
        my($self, $key) = @_;
        return($peer) if $key eq 'b-peer';
    };
    local *Thruk::Backend::Manager::get_hosts = sub {
        my($self, $opt, $filter) = @_; # positional args like the real wrapper: 'filter', \@filter
        my $name = $filter->[-1]->{'name'};
        return([ { 'name' => $name, 'state' => 0, 'peer_key' => $name eq 'peerhost' ? 'b-peer' : undef } ]);
    };

    my $run_action = sub {
        my($host, $action, $link) = @_;
        # expand_user_macros = ALL is the strongest case: every resource macro is in the table
        $c->config->{'expand_user_macros'}    = [ 'ALL' ];
        $c->config->{'resource_file'}        = [$local_res];
        $action //= "/bin/echo cfg=\$USER1\$ link=\$SNMPCOMMUNITY\$ \$HOSTNAME\$ plain";
        $link   //= 'server://regtest/%24USER1%24/%24SNMPCOMMUNITY%24/%24USER2%24/%24PEERONLYCOMMUNITY%24/%24HOSTNAME%24/plain/%24SELECTED_HOSTS%24';
        # configured cmdline args expand resource macros, link args must not.
        # the default link args also carry peer-only and a caller-provided macro.
        # the action allows its link arguments explicitly (max_args 7).
        $c->config->{'action_menu_actions'}  = { 'regtest' => { 'cmd' => $action, 'max_args' => 7 } };
        $c->req->parameters->{'link'}        = $link;
        $c->req->parameters->{'host'}        = $host;
        @ran                                 = ();
        my($rc, $output) = Thruk::Utils::Status::serveraction($c, {'$SELECTED_HOSTS$' => 'sel'});
        is_deeply([$rc, $output], [0, ''], 'action ran');
        return(\@ran);
    };

    # local resource file
    my $got = $run_action->('web01');
    is($got->[1], 'cfg=user1-local',    'configured command line still expands numbered resource macros');
    is($got->[2], 'link=local-community', 'configured command line still expands named resource macros');
    is($got->[5], '$USER1$',            'link argument does not expand numbered resource macro');
    is($got->[6], '$SNMPCOMMUNITY$',    'link argument does not expand named resource macro');
    is($got->[9].' '.$got->[10], 'web01 plain', 'link argument keeps non-resource and plain values');
    is($got->[11], 'sel',                'link argument keeps the caller-provided macro');

    # host of a remote peer: the peer resource file values are isolated as well.
    # $USER2$ and $PEERONLYCOMMUNITY$ exist only in the peer file, so a fix that
    # strips only the local resource file would leak them here.
    $got = $run_action->('peerhost');
    is($got->[1], 'cfg=peer-override',   'configured command line still expands peer numbered resource macros');
    is($got->[2], 'link=peer-community', 'configured command line still expands peer named resource macros');
    is($got->[5], '$USER1$',             'peer: link argument does not expand numbered resource macro');
    is($got->[6], '$SNMPCOMMUNITY$',     'peer: link argument does not expand named resource macro');
    is($got->[7], '$USER2$',             'peer: link argument does not expand peer-only numbered resource macro');
    is($got->[8], '$PEERONLYCOMMUNITY$', 'peer: link argument does not expand peer-only named resource macro');
    is($got->[9].' '.$got->[10], 'peerhost plain', 'peer: link argument keeps non-resource and plain values');
    is($got->[11], 'sel',                  'peer: link argument keeps the caller-provided macro');

    # a resource entry with the name of a request macro must not reach link args.
    # with the request parameter set, the link arg gets the request value.
    $c->req->parameters->{'dashboard'} = 'dash01';
    $c->req->parameters->{'icon'}      = 'icon01';
    $got = $run_action->('web01',
        "/bin/echo cfg=\$DASHBOARD_ID\$ \$DASHBOARD_ICON\$ \$HOSTNAME\$",
        'server://regtest/%24DASHBOARD_ID%24/%24DASHBOARD_ICON%24/%24HOSTNAME%24');
    is($got->[1].' '.$got->[2].' '.$got->[3], 'cfg=dash01 icon01 web01', 'configured command line keeps request values');
    is($got->[4].' '.$got->[5].' '.$got->[6], 'dash01 icon01 web01', 'link argument uses the request value, not the resource value');

    # without the request parameters, the link arg must stay literal (no resource copy)
    delete $c->req->parameters->{'dashboard'};
    delete $c->req->parameters->{'icon'};
    $got = $run_action->('web01',
        "/bin/echo cfg=\$DASHBOARD_ID\$ \$DASHBOARD_ICON\$ \$HOSTNAME\$",
        'server://regtest/%24DASHBOARD_ID%24/%24DASHBOARD_ICON%24/%24HOSTNAME%24');
    is($got->[4].' '.$got->[5].' '.$got->[6], '$DASHBOARD_ID$ $DASHBOARD_ICON$ web01', 'link argument stays literal without the request parameter');
}

# the server controls which actions a user may run and which arguments they
# accept. link arguments are opt-in, the argument count and value are checked,
# and a valid csrf token and write access alone do not grant a restricted
# action (GHSA-v3fx-r3rm-5v5h)
{
    no warnings qw/once redefine/;
    local *Thruk::Utils::check_csrf = sub { return 1; };

    my $has_admin = 0;
    local *Thruk::Context::check_user_roles = sub {
        my($c, $roles) = @_;
        return 1 if $has_admin && $roles eq 'admin';
        return 0; # read only and all other roles are denied
    };

    my @ran;
    local *Thruk::Utils::IO::cmd = sub {
        my($cmd, $options) = @_;
        push @ran, @{$cmd};
        return(0, '');
    };
    local *Thruk::Backend::Manager::get_hosts = sub {
        my($self, $opt, $filter) = @_;
        my $name = $filter->[-1]->{'name'};
        return([ { 'name' => $name, 'state' => 0 } ]);
    };
    local *Thruk::Backend::Manager::get_services = sub {
        my($self, $opt, $filter) = @_;
        my $host = $filter->[-1]->{'host_name'};
        my $desc = $filter->[-1]->{'description'};
        return([ { 'name' => $host, 'description' => $desc, 'state' => 0 } ]);
    };

    $c->config->{'action_menu_actions'} = {
        # a plain string carries no argument policy
        'noargs'     => '/bin/true',
        # accepts one link argument
        'note'       => { 'cmd' => '/bin/echo note', 'max_args' => 1 },
        # needs exactly one link argument
        'note2'      => { 'cmd' => '/bin/echo two', 'min_args' => 1, 'max_args' => 1 },
        # accepts one link argument that must match the pattern
        'note3'      => { 'cmd' => '/bin/echo pattern', 'max_args' => 1, 'arg_pattern' => '^[a-z]+$' },
        # needs the admin role
        'restricted' => { 'cmd' => '/bin/echo restricted', 'roles' => 'admin' },
        # accepts one link argument and needs a host or service
        'badargs'    => { 'cmd' => '/bin/echo bad', 'max_args' => 1, 'required' => 1 },
        # a permitted user
        'userok'     => { 'cmd' => '/bin/echo userok', 'users' => 'thrukadmin, other' },
        # the user is not listed
        'userbad'    => { 'cmd' => '/bin/echo userbad', 'users' => 'alice, bob' },
        # membership in any listed group is enough
        'groupok'    => { 'cmd' => '/bin/echo groupok', 'groups' => 'Nobody, Admins' },
        # the user is in none of the listed groups
        'groupbad'   => { 'cmd' => '/bin/echo groupbad', 'groups' => 'Nobody, Operators' },
        # user and group are alternatives, a match in either one is enough
        'bothgrp'    => { 'cmd' => '/bin/echo bothgrp', 'users' => 'alice', 'groups' => 'Admins' },
        'bothusr'    => { 'cmd' => '/bin/echo bothusr', 'users' => 'thrukadmin', 'groups' => 'Nobody' },
        # a role stays an additional mandatory condition
        'roleuser'   => { 'cmd' => '/bin/echo roleuser', 'roles' => 'admin', 'users' => 'thrukadmin' },
        'roleuserbad'=> { 'cmd' => '/bin/echo roleuserbad', 'roles' => 'admin', 'users' => 'alice' },
    };

    my $user_obj = $c->user;
    local $user_obj->{'groups'} = [ 'Admins' ];

    my $run = sub {
        my($link, %params) = @_;
        # clear the object and request macro parameters, then apply the request
        $c->req->parameters->{$_} = delete $params{$_} for qw/host service icon dashboard/;
        $c->req->parameters->{'link'} = $link;
        @ran = ();
        my($rc, $msg) = Thruk::Utils::Status::serveraction($c);
        return($rc, $msg, \@ran);
    };

    # a plain-string action accepts no link argument (secure default)
    my($rc, $msg, $got) = $run->('server://noargs/extra');
    is($rc, 1, 'a plain-string action rejects a link argument');
    like($msg, qr/not\ allowed\ for\ action\ noargs/mx, 'the denial reports that link arguments are not allowed');
    is(0, scalar @{$got}, 'the command did not run');

    # ... and runs without a link argument
    ($rc, $msg, $got) = $run->('server://noargs');
    is($rc, 0, 'the plain-string action runs without a link argument');
    is_deeply($got, [ '/bin/true' ], 'no argument is passed');

    # an action that allows one link argument accepts a legitimate argument
    ($rc, $msg, $got) = $run->('server://note/a');
    is($rc, 0, 'an action with one allowed argument ran');
    is_deeply($got, [ '/bin/echo', 'note', 'a' ], 'the single allowed argument is passed through');

    # ... but a second link argument is rejected before the command runs
    ($rc, $msg, $got) = $run->('server://note/a/b');
    is($rc, 1, 'a second link argument is rejected');
    like($msg, qr/too\ many\ arguments/mx, 'the rejection reports too many arguments');
    is(0, scalar @{$got}, 'the command did not run');

    # an action that requires one link argument is refused when the argument is missing
    ($rc, $msg, $got) = $run->('server://note2');
    is($rc, 1, 'a required argument that is missing is rejected');
    like($msg, qr/too\ few\ arguments/mx, 'the rejection reports too few arguments');
    is(0, scalar @{$got}, 'the command did not run');

    # ... and runs once the argument is present
    ($rc, $msg, $got) = $run->('server://note2/a');
    is($rc, 0, 'the action with the required argument ran');
    is_deeply($got, [ '/bin/echo', 'two', 'a' ], 'the required argument is passed through');

    # a disallowed argument value is rejected
    ($rc, $msg, $got) = $run->('server://note3/BAD!');
    is($rc, 1, 'a disallowed argument value is rejected');
    like($msg, qr/invalid\ argument\ for\ action\ note3/mx, 'the rejection reports an invalid argument');
    is(0, scalar @{$got}, 'the command did not run');

    # ... an allowed argument value runs
    ($rc, $msg, $got) = $run->('server://note3/ok');
    is($rc, 0, 'an allowed argument value ran');

    # the value check runs on the macro-expanded value, not the literal link
    ($rc, $msg, $got) = $run->('server://note3/%24DASHBOARD_ICON%24', icon => 'BAD!');
    is($rc, 1, 'a macro that expands to a disallowed value is rejected');
    like($msg, qr/invalid\ argument\ for\ action\ note3/mx, 'the macro expansion is checked');
    is(0, scalar @{$got}, 'the command did not run');
    ($rc, $msg, $got) = $run->('server://note3/%24DASHBOARD_ICON%24', icon => 'ok');
    is($rc, 0, 'a macro that expands to an allowed value ran');

    # the pattern matches the whole value, not a single line. a multiline value
    # that only matches line by line is rejected.
    ($rc, $msg, $got) = $run->('server://note3/ok%0aBAD');
    is($rc, 1, 'a multiline literal value is rejected');
    like($msg, qr/invalid\ argument\ for\ action\ note3/mx, 'the multiline literal is checked');
    is(0, scalar @{$got}, 'the multiline literal never reached the command');
    ($rc, $msg, $got) = $run->('server://note3/%24DASHBOARD_ICON%24', icon => "ok\nBAD");
    is($rc, 1, 'a multiline macro-expanded value is rejected');
    is(0, scalar @{$got}, 'the multiline macro expansion never reached the command');

    # a restricted action needs the configured role even with a valid csrf token
    ($rc, $msg, $got) = $run->('server://restricted');
    is($rc, 1, 'a restricted action is denied without the role');
    like($msg, qr/permission\ denied\ for\ action\ restricted/mx, 'the denial reports permission denied');
    is(0, scalar @{$got}, 'the restricted command did not run');

    # ... and runs once the user has the required role
    $has_admin = 1;
    ($rc, $msg, $got) = $run->('server://restricted');
    is($rc, 0, 'the restricted action runs with the role');

    # an action that needs an object is denied when the browser omits the host
    $has_admin = 0;
    ($rc, $msg, $got) = $run->('server://badargs/x');
    is($rc, 1, 'an action needing an object is denied without host or service');
    like($msg, qr/requires\ a\ host\ or\ service/mx, 'the denial reports the missing object');

    # ... and runs once the object is present
    ($rc, $msg, $got) = $run->('server://badargs/x', host => 'web01');
    is($rc, 0, 'the action needing an object runs with the host');
    is_deeply($got, [ '/bin/echo', 'bad', 'x' ], 'the argument is passed with the object');

    # the authenticated user can run the action for the permitted users
    ($rc, $msg, $got) = $run->('server://userok');
    is($rc, 0, 'the action runs for a permitted user');
    is_deeply($got, [ '/bin/echo', 'userok' ], 'the permitted user command ran');

    # a user that is not listed is refused
    ($rc, $msg, $got) = $run->('server://userbad');
    is($rc, 1, 'an action for other users is refused');
    is(0, scalar @{$got}, 'the denied user command did not run');

    # a user that is not in the listed groups is refused
    ($rc, $msg, $got) = $run->('server://groupbad');
    is($rc, 1, 'an action for other groups is refused');
    is(0, scalar @{$got}, 'the denied group command did not run');

    # membership in any listed group is enough
    ($rc, $msg, $got) = $run->('server://groupok');
    is($rc, 0, 'the action runs for a user in a listed group');

    # a match in the users or the groups list is enough
    ($rc, $msg, $got) = $run->('server://bothgrp');
    is($rc, 0, 'a group match qualifies when the user is not listed');
    ($rc, $msg, $got) = $run->('server://bothusr');
    is($rc, 0, 'a user match qualifies when the user is not in the listed group');

    # a role stays an additional mandatory condition
    ($rc, $msg, $got) = $run->('server://roleuser');
    is($rc, 1, 'a permitted user is refused without the required role');
    is(0, scalar @{$got}, 'the denied command did not run');
    $has_admin = 1;
    ($rc, $msg, $got) = $run->('server://roleuser');
    is($rc, 0, 'the action runs with the role and the permitted user');
    $has_admin = 0;
    ($rc, $msg, $got) = $run->('server://roleuserbad');
    is($rc, 1, 'a user without the role is refused even without a user match');
}

my $query = "name = 'test'";
_test_filter($query, 'Filter: name = test');
is($query, "name = 'test'", "original string unchanged");
_test_filter('name ~~ "test"',
             'Filter: name ~~ test',
             "name ~~ 'test'");
_test_filter('name~~"test"', 'Filter: name ~~ test', "name ~~ 'test'");
_test_filter('name~~"test" && name=test', "Filter: name ~~ test\nFilter: name = test\nAnd: 2", "name ~~ 'test' and name = 'test'");
_test_filter('name~test', 'Filter: name ~~ test', "name ~~ 'test'");
_test_filter('name="te~st"', 'Filter: name = te~st', "name = 'te~st'");
_test_filter('name= test', 'Filter: name = test', "name = 'test'");
_test_filter('name =test', 'Filter: name = test', "name = 'test'");
_test_filter('groups >= "test"', 'Filter: groups >= test', "groups >= 'test'");
_test_filter('check_interval != 5', 'Filter: check_interval != 5');
_test_filter('host_name = "a" AND host_name = "b"',
             "Filter: host_name = a\nFilter: host_name = b\nAnd: 2",
             "host_name = 'a' and host_name = 'b'");
_test_filter('host_name = "a" AND host_name = "b" AND host_name = "c"',
             "Filter: host_name = a\nFilter: host_name = b\nFilter: host_name = c\nAnd: 3",
             "host_name = 'a' and host_name = 'b' and host_name = 'c'");
_test_filter('host_name = "a" OR host_name = "b"',
             "Filter: host_name = a\nFilter: host_name = b\nOr: 2",
             "host_name = 'a' or host_name = 'b'");
_test_filter('host_name = "a" OR host_name = "b" OR host_name = "c"',
             "Filter: host_name = a\nFilter: host_name = b\nFilter: host_name = c\nOr: 3",
             "host_name = 'a' or host_name = 'b' or host_name = 'c'");
_test_filter("(name = 'test')",
             'Filter: name = test',
             "name = 'test'");
_test_filter('(host_name = "a" OR host_name = "b") AND host_name = "c"',
             "Filter: host_name = a\nFilter: host_name = b\nOr: 2\nFilter: host_name = c\nAnd: 2",
             "(host_name = 'a' or host_name = 'b') and host_name = 'c'");
_test_filter("name = 'te\"st'", 'Filter: name = te"st');
_test_filter("name = 'te(st)'", 'Filter: name = te(st)');
_test_filter("host_name = \"test\" or host_name = \"localhost\" and status = 0",
             "Filter: host_name = test\nFilter: host_name = localhost\nOr: 2\nFilter: status = 0\nAnd: 2",
             "(host_name = 'test' or host_name = 'localhost') and status = 0");
_test_filter(' name ~~  "test"  ',
             'Filter: name ~~ test',
             "name ~~ 'test'");
_test_filter('host_name = "localhost" AND time > 1 AND time < 10',
             "Filter: host_name = localhost\nFilter: time > 1\nFilter: time < 10\nAnd: 3",
             "host_name = 'localhost' and time > 1 and time < 10");
_test_filter('host_name = "localhost" AND (time > 1 AND time < 10)',
             "Filter: host_name = localhost\nFilter: time > 1\nFilter: time < 10\nAnd: 2\nAnd: 2",
             "host_name = 'localhost' and (time > 1 and time < 10)");
_test_filter('last_check <= "-7d"', sub { return('Filter: last_check <= '.(time() - 86400*7)); });
_test_filter('last_check <= "now + 2h"', sub { return('Filter: last_check <= '.(time() + 7200)); });
_test_filter('last_check <= "lastyear"', 'Filter: last_check <= '.Thruk::Utils::_expand_timestring("lastyear"));
_test_filter('(host_groups ~~ "g1" AND host_groups ~~ "g2")  OR (host_name = "h1" and display_name ~~ ".*dn.*")',
             "Filter: host_groups ~~ g1\nFilter: host_groups ~~ g2\nAnd: 2\nFilter: host_name = h1\nFilter: display_name ~~ .*dn.*\nAnd: 2\nOr: 2",
             "(host_groups ~~ 'g1' and host_groups ~~ 'g2') or (host_name = 'h1' and display_name ~~ '.*dn.*')");
_test_filter('(host_name = 1) or (host_name = 2) or (host_name = 3)',
             "Filter: host_name = 1\nFilter: host_name = 2\nFilter: host_name = 3\nOr: 3",
             "host_name = 1 or host_name = 2 or host_name = 3");
_test_filter('(host_name = \'localhost\' or (type = \'EXTERNAL COMMAND\' and message ~~ \'(\s|;)localhost(;|$)\'))',
             "Filter: host_name = localhost\nFilter: type = EXTERNAL COMMAND\nFilter: message ~~ (\\s|;)localhost(;|\$)\nAnd: 2\nOr: 2",
             "host_name = 'localhost' or (type = 'EXTERNAL COMMAND' and message ~~ '(\\s|;)localhost(;|\$)')");

################################################################################
# request parameters can end up as filter values, all they may produce is a filter on their own column
{
    my $stm = sub {
        my($filter, $stats) = @_;
        my $table = Monitoring::Livestatus::Class::Lite->new('test.sock')->table('hosts')->filter($filter);
        $table->stats($stats) if $stats;
        return(join("\n", @{$table->statement(1)}));
    };
    is($stm->([{ contacts => { '>=' => 'alice' }}, { host_name => { '!~~' => 'db' }}]),
       "Filter: contacts >= alice\nFilter: host_name !~~ db",
       'hash key is used as operator');
    is($stm->({ host_name => ["none\nOr: 2", 'db1'] }),
       "Filter: host_name = none\\nOr: 2\nFilter: host_name = db1",
       'list values get their line breaks escaped');
    is($stm->({ state => 0 }, [ 'total' => { -isa => { -and => [ 'state' => 0, 'checked' => 1 ]}}, 'latency' => { -isa => [ -sum => 'latency' ]}]),
       "Filter: state = 0\nStats: state = 0\nStats: checked = 1\nStatsAnd: 2 as total\nStats: sum latency as latency",
       'stats still accept the stats operators');
    for my $value (
        { "!= none\nOr: 2\nFilter: host_name =" => 'db1' },
        { "!=\n" => 'db1' },
        { '!= none' => 'db1' },
        { '=' => { "!= none\nOr: 2\nFilter: host_name =" => 'db1' }},
        { '-and' => { "!= none\nOr: 2\nFilter: host_name =" => 'db1' }},
        { '-isa' => [{ '-or' => [{ '-sum' => 'x' }, { name => { '!=' => 'none' }}]}, { name => 'db1' }]},
        { '-sum' => 'x' },
    ) {
        eval { $stm->([{ contacts => { '>=' => 'alice' }}, { host_name => $value }]); };
        like($@, qr/not\ supported/mx, 'filter with invalid operator is refused');
    }
    eval { $stm->({ "name != none\nOr: 2\nFilter: name" => 'db1' }); };
    like($@, qr/not\ supported:\ line\ break/mx, 'column name with line break is refused');
}

# quick search: plain strings must not be treated as lexical queries
for my $str ('galliker', 'dislike', 'server like', 'srv01') {
    is(Thruk::Utils::Status::_is_lexical_query($str), 0, "'$str' is a plain search");
}
for my $str ('host like srv', 'host unlike srv', 'host_name ~ abc', 'state>0', '(host_name = a or host_name = b)', '_HOSTLOCATION = BA') {
    is(Thruk::Utils::Status::_is_lexical_query($str), 1, "'$str' is a lexical query");
}

sub _test_filter {
    my($filter, $expect, $exp_ftext) = @_;
    my($f, $s, $exp);
    # add retry, check depends on time
    for(1..3) {
        $f = Thruk::Utils::Status::parse_lexical_filter($filter);
        $s = Monitoring::Livestatus::Class::Lite->new('test.sock')->table('hosts')->filter($f)->statement(1);
        $s = join("\n", @{$s});
        $exp = $expect;
        if(ref $exp) {
            $exp = &{$expect}();
        }
        $s =~ s/(\d{10})/&_round_timestamps($1)/gemxs;
        $exp =~ s/(\d{10})/&_round_timestamps($1)/gemxs;
        if($s eq $exp) {
            last;
        }
        sleep(1);
    }

    is($s, $exp, 'got correct statement');

    my $txt = Thruk::Utils::Status::filter2text($f);
    is($txt, $exp_ftext//$filter, "filter text is fine") if $filter !~ m/last_check/mx;
}

# round timestamp by 30 seconds to avoid test errors on slow machines
sub _round_timestamps {
    my($x) = @_;
    $x = int($x / 30) * 30;
    return($x);
}

################################################################################
{
    my $params = {
        'dfl_s0_hostprops' => '0',
        'dfl_s0_hoststatustypes' => '15',
        'dfl_s0_op' => [
                        '=',
                        '~'
                        ],
        'dfl_s0_serviceprops' => '0',
        'dfl_s0_servicestatustypes' => '31',
        'dfl_s0_type' => [
                            'host',
                            'service'
                        ],
        'dfl_s0_val_pre' => [
                            '',
                            ''
                            ],
        'dfl_s0_value' => [
                            'localhost',
                            'http'
                        ],
        'dfl_s1_hostprops' => '0',
        'dfl_s1_hoststatustypes' => '15',
        'dfl_s1_op' => '=',
        'dfl_s1_serviceprops' => '0',
        'dfl_s1_servicestatustypes' => '31',
        'dfl_s1_type' => 'host',
        'dfl_s1_val_pre' => '',
        'dfl_s1_value' => 'test'
    };
    my $exp = [{
            'host_prop_filtername'          => 'Any',
            'host_statustype_filtername'    => 'All',
            'hostprops'                     => 0,
            'hoststatustypes'               => 15,
            'service_prop_filtername'       => 'Any',
            'service_statustype_filtername' => 'All',
            'serviceprops'                  => 0,
            'servicestatustypes'            => 31,
            'text_filter'                   => [{
                    'op'        => '=',
                    'type'      => 'host',
                    'val_pre'   => '',
                    'value'     => 'localhost'
                },
                {
                    'op'        => '~',
                    'type'      => 'service',
                    'val_pre'   => '',
                    'value'     => 'http'
                }]
        }, {
            'host_prop_filtername' => 'Any',
            'host_statustype_filtername' => 'All',
            'hostprops' => 0,
            'hoststatustypes' => 15,
            'service_prop_filtername' => 'Any',
            'service_statustype_filtername' => 'All',
            'serviceprops' => 0,
            'servicestatustypes' => 31,
            'text_filter' => [{
                    'op'        => '=',
                    'type'      => 'host',
                    'val_pre'   => '',
                    'value'     => 'test'
                }],
    }];
    my $got = Thruk::Utils::Status::get_searches($c, '', $params);
    is_deeply($got, $exp, "parsed search items from params");
    my $txt = Thruk::Utils::Status::search2text($c, "service", $got);
    my $ext_text = "((host_name = 'localhost' and (description ~~ 'http' or display_name ~~ 'http')) or host_name = 'test')";
    is($txt, $ext_text, "search2text worked")
};

################################################################################
{
    local $ENV{'THRUK_USE_LMD'} = undef;
    my $params = {'dfl_s0_hostprops' => '0','dfl_s0_hoststatustypes' => '15','dfl_s0_op' => '~','dfl_s0_serviceprops' => '0','dfl_s0_servicestatustypes' => '31','dfl_s0_type' => 'hostgroup','dfl_s0_value' => 'test123noneexisting','dfl_s0_value_sel' => '5','style' => 'detail'};
    my $exp = [
          {
            'host_prop_filtername' => 'Any',
            'host_statustype_filtername' => 'All',
            'hostprops' => 0,
            'hoststatustypes' => 15,
            'service_prop_filtername' => 'Any',
            'service_statustype_filtername' => 'All',
            'serviceprops' => 0,
            'servicestatustypes' => 31,
            'text_filter' => [
                               {
                                 'op' => '~',
                                 'type' => 'hostgroup',
                                 'val_pre' => '',
                                 'value' => 'test123noneexisting'
                               }
                             ]
          }
        ];
    my $got = Thruk::Utils::Status::get_searches($c, '', $params);
    is_deeply($got, $exp, "parsed search items from params");
    my $txt = Thruk::Utils::Status::search2text($c, "service", $got);
    my $ext_text = "host_groups >= 'test123noneexisting'";
    is($txt, $ext_text, "search2text worked")
};

################################################################################
{
    my $filter = [
          { '-or' => { 'host_groups' => { '>=' => [ 'test' ] } } }
    ];
    my $txt = Thruk::Utils::Status::filter2text($filter);
    my $ext_text = "host_groups >= 'test'";
    is($txt, $ext_text, "search2text worked")
};

################################################################################
{
    my $filter = [
          { 'name' => ["a", "b", "c"] }
    ];
    my $txt = Thruk::Utils::Status::filter2text($filter);
    my $ext_text = "name = 'a' and name = 'b' and name = 'c'";
    is($txt, $ext_text, "search2text worked")
};

################################################################################
# test broken filter
my $broken = [
    ['_CITY = "Munich" and rta', "/unexpected end of query after/"],
    ['_CITY = "Munich and rta', "/parse error at/"],
    ['_CITY = "Munich" ( and rta', "/unexpected AND at/"],
    ['_CITY = "Munich" ( rta = 1', "/expected closing bracket/"],
];
for my $b (@{$broken}) {
    my $f;
    eval {
        $f = Thruk::Utils::Status::parse_lexical_filter($b->[0]);
    };
    my $err = $@;
    like($err, $b->[1], "query failed to parse");
    is($f, undef, "no filter returned");
}

################################################################################
# test query optimizer
{
    my $filter = {
        '-or' => [
            {
                '-and' => [
                    { 'host_groups' => { '>=' => 'hostgroup_01' } },
                    {
                        '-or' => [
                                    'plugin_output', { '~~' => 'checked' },
                                    'long_plugin_output', { '~~' => 'checked' }
                                ]
                    }
                ]
            }, {
                '-and' => [
                    {
                        'host_groups' => { '>=' => 'hostgroup_01' }
                    },
                    {
                        '-or' => [
                                    'plugin_output', { '~~' => 'checked' },
                                    'long_plugin_output', { '~~' => 'checked' }
                                ]
                    },
                    {
                        '-and' => [
                                    'plugin_output', { '!~~' => 'random' },
                                    'long_plugin_output', { '!~~' => 'random' }
                                ]
                    }
                ]
            }
        ]
    };
    my $exp = {
          '-and' => [
                { '-and' => [ { 'host_groups' => { '>=' => 'hostgroup_01' } } ] },
                {
                '-or' => [
                            {
                                '-and' => [
                                            {
                                            '-or' => [
                                                        'plugin_output', { '~~' => 'checked' },
                                                        'long_plugin_output', { '~~' => 'checked' }
                                                    ]
                                            }
                                        ]
                            },
                            {
                                '-and' => [
                                            {
                                            '-or' => [
                                                        'plugin_output', { '~~' => 'checked' },
                                                        'long_plugin_output', { '~~' => 'checked' }
                                                    ]
                                            },
                                            {
                                            '-and' => [
                                                        'plugin_output', { '!~~' => 'random' },
                                                        'long_plugin_output', { '!~~' => 'random' }
                                                        ]
                                            }
                                        ]
                            }
                            ]
                }
            ]
        };
    my $json = Cpanel::JSON::XS->new->utf8->canonical;
    my $enc  = $json->encode($filter);
    my $optimized = Thruk::Utils::Status::improve_filter($filter);
    my $enc2 = $json->encode($optimized);
    ok($enc ne $enc2, "query can be optimized");
    is_deeply($optimized, $exp, "optimized query is correct");
};

################################################################################
# negated regex hostgroup search must exclude all matched groups (issue #890)
{
    my $cache = { 'hostgroup' => [ '09A', '09B', 'zzz' ] };
    $c->stash->{'cache_groups_filter'} = $cache;
    my $stm = sub {
        my($filter, $table) = @_;
        return(join("\n", @{Monitoring::Livestatus::Class::Lite->new('test.sock')->table($table)->filter($filter)->statement(1)}));
    };
    my($hfilter, $sfilter) = Thruk::Utils::Status::get_groups_filter($c, '~~', '^09', 'hostgroup');
    is_deeply($hfilter, [ { '-or' => { groups => { '>=' => [ '09A', '09B' ] } } } ], "positive regex hostgroup filter keeps or");
    is($stm->($hfilter, 'hosts'),
        "Filter: groups >= 09A\nFilter: groups >= 09B\nOr: 2",
        "positive hosts query");
    is_deeply($sfilter, [ { '-or' => { host_groups => { '>=' => [ '09A', '09B' ] } } } ], "positive regex hostgroup service filter keeps or");
    is($stm->($sfilter, 'services'),
        "Filter: host_groups >= 09A\nFilter: host_groups >= 09B\nOr: 2",
        "positive services query");
    ($hfilter, $sfilter) = Thruk::Utils::Status::get_groups_filter($c, '!~~', '^09', 'hostgroup');
    is_deeply($hfilter, [ { '-and' => { groups => { '!>=' => [ '09A', '09B' ] } } } ], "negated regex hostgroup filter uses and");
    is($stm->($hfilter, 'hosts'),
        "Filter: groups !>= 09A\nFilter: groups !>= 09B\nAnd: 2",
        "negated hosts query hides hosts of any matched group");
    is_deeply($sfilter, [ { '-and' => { host_groups => { '!>=' => [ '09A', '09B' ] } } } ], "negated regex hostgroup service filter uses and");
    is($stm->($sfilter, 'services'),
        "Filter: host_groups !>= 09A\nFilter: host_groups !>= 09B\nAnd: 2",
        "negated services query hides services of any matched group");
    delete $c->stash->{'cache_groups_filter'};
}

################################################################################
# test advanced filter with totals filter link
{
    my $params = {
        'q'     => 'host = test',
        'style' => 'detail',
    };
    my(undef, $servicefilter) = Thruk::Utils::Status::do_filter($c, 'dfl_', $params);
    my $exp = [ { 'host_name' => { '=' => 'test' } } ];
    is_deeply($servicefilter, $exp, "service filter is correct");

    # add parameter from totals link
    $params->{'servicestatustypes'} = 16;
    (undef, $servicefilter) = Thruk::Utils::Status::do_filter($c, 'dfl_', $params);
    $exp = { '-and' => [
               [ { 'host_name' => { '=' => 'test' } } ],
               { '-and' => { 'has_been_checked' => 1, 'state' => 2 } },
    ] };

    is_deeply($servicefilter, $exp, "service filter is correct");
};
