use warnings;
use strict;
use File::Temp ();
use Test::More;

no warnings "once"; # test overrides $Thruk::BP::Utils::base_folder once, on purpose

BEGIN {
    plan skip_all => 'internal test only' if defined $ENV{'PLACK_TEST_EXTERNALSERVER_URI'};
    plan tests => 29;
}

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

use_ok('Thruk::BP::Utils');
use_ok('Thruk::BP::Components::BP');
use_ok('Thruk::BP::Components::Node');
use_ok('Thruk::Utils::IO');

is_deeply(Thruk::BP::Utils::clean_function_args(), [], "args 1");
is_deeply(Thruk::BP::Utils::clean_function_args("'host', 'svc'"), ["host", "svc"], "args 2");
is_deeply(Thruk::BP::Utils::clean_function_args('"host", "svc"'), ["host", "svc"], "args 3");
is_deeply(Thruk::BP::Utils::clean_function_args('"host", \'svc\''), ["host", "svc"], "args 4");
is_deeply(Thruk::BP::Utils::clean_function_args('"host"'), ["host"], "args 5");
is_deeply(Thruk::BP::Utils::clean_function_args('1, 2'), [1, 2], "args 6");
is_deeply(Thruk::BP::Utils::clean_function_args('1'), [1], "args 7");
is_deeply(Thruk::BP::Utils::clean_function_args('"1a", 5, "a2a"'), ['1a', 5, 'a2a'], "args 8");

# custom functions
my $functions = Thruk::BP::Utils::_parse_custom_functions('t/xt/business_process/data/test_cust_function.pm');
my $expected_functions = [{
            'args' => [{
                          'args' => 'text that should be echoed',
                          'name' => 'Text',
                          'type' => 'text'
                       }, {
                          'args' => [ 'no', 'yes' ],
                          'type' => 'checkbox',
                          'name' => 'Reverse'
                       }, {
                          'args' => [ 'no', 'yes' ],
                          'name' => 'Uppercase',
                          'type' => 'select'
                       }],
            'file' => 't/xt/business_process/data/test_cust_function.pm',
            'function' => 'echo_function',
            'name' => 'echo_function',
            'help' => 'echofunction:

This function just echoes the
provided text sample and optionally
reverses the text.'
}];
is_deeply($functions, $expected_functions, 'parse custom functions 1');

###########################################################
# group members must be fetched when filters are in place, even if there
# is no direct status node for them - otherwise group statistics stay empty
my $services = [{
    host_name                => 'host1',
    description              => 'svc-crit',
    state                    => 2,
    has_been_checked         => 1,
    acknowledged             => 0,
    scheduled_downtime_depth => 0,
    checks_enabled           => 1,
    check_type               => 0,
    host_state               => 0,
    groups                   => ['bp-test-sg'],
    host_groups              => [],
}];

my $db = bless {
    'calls'    => [],
    'services' => $services,
}, 'main';

sub get_hosts {
    my($self) = @_;
    push @{$self->{'calls'}}, 'get_hosts';
    return [];
}
sub get_services {
    my($self) = @_;
    push @{$self->{'calls'}}, 'get_services';
    return $self->{'services'};
}
sub get_servicegroups { die("direct servicegroup statistics must not be used with filters"); }
sub get_hostgroups    { die("direct hostgroup statistics must not be used with filters"); }

my $c = bless { 'db' => $db }, 'main';
sub db { return $_[0]->{'db'}; }

my $bp = bless {
    'name'           => 'test',
    'filter'         => ['downtime_filter'],
    'default_filter' => [],
    'nodes'          => [
        { id => 'node2', function => 'groupstatus', hostgroup => '', servicegroup => 'bp-test-sg', filter => [] },
    ],
}, 'Thruk::BP::Components::BP';

my $livedata = $bp->bulk_fetch_live_data($c);
is_deeply($db->{'calls'}, ['get_services'], 'group members are fetched for group only business processes');
my $sg = $livedata->{'servicegroups'}->{'bp-test-sg'};
is($sg->{'num_services'},        1, 'servicegroup has one service');
is($sg->{'num_services_crit'},   1, 'servicegroup has one critical service');
is($sg->{'worst_service_state'}, 2, 'servicegroup worst state is critical');

###########################################################
# the core runs event handler arguments on a shell command line, so setting them is reserved to admins
sub check_user_roles { return $_[0]->{'roles'}->{$_[1]}; }
sub config           { return $_[0]->{'config'}; }
my $tmpdir = File::Temp::tempdir(CLEANUP => 1);
mkdir($tmpdir.'/bp');
local $Thruk::BP::Utils::base_folder = $tmpdir.'/bp';
$c->{'config'} = { 'var_path' => $tmpdir };
$bp->{'nodes'} = [Thruk::BP::Components::Node->new({ id => 'node1', label => 'test', function => 'fixed("OK")', event_handler => 'restart_service' })];
is($bp->check_event_handler($c), undef, 'event handler without arguments is allowed');
$bp->{'nodes'}->[0]->{'event_handler'} = 'restart_service!httpd & id';
like($bp->check_event_handler($c), qr/no\ permission/mx, 'event handler arguments are rejected');
{
    local $c->{'roles'} = { 'admin' => 1 };
    is($bp->check_event_handler($c), undef, 'event handler arguments are allowed for admins');
}
Thruk::Utils::IO::json_lock_store($tmpdir.'/bp/1.tbp', { name => 'saved', nodes => [{ id => 'node1', label => 'saved', event_handler => 'restart_service!httpd' }] });
like($bp->check_event_handler($c), qr/no\ permission/mx, 'changed event handler arguments are rejected');
$bp->{'nodes'}->[0]->{'event_handler'} = 'restart_service!httpd';
is($bp->check_event_handler($c), undef, 'saved event handler arguments can be kept');
eval { $bp->{'nodes'}->[0]->{'event_handler'} = 'restart_service!other'; $bp->save($c); };
like($@, qr/bad\ request:.*no\ permission/mx, 'business process with new event handler arguments cannot be saved');

###########################################################
# a value must stay on its own line (nagios) and inside its own string (icinga2) in the exported objects
my $obj = { 'hosts' => {}, 'services' => { 'test' => { 'svc' => {
    'host_name'           => 'test',
    'service_description' => 'svc',
    'use'                 => "tpl\r\n}\ndefine command {\n command_name \"inject\"\\\n",
}}}};
my $nagios = Thruk::BP::Utils::_get_nagios_objects($c, $obj);
is(scalar(split(/\n/mx, $nagios)), 5, 'nagios service has one line for each attribute');
is(scalar(() = $nagios =~ m/^\s*define\s/gmx), 1, 'nagios value does not open a second object');
like($nagios, qr/^\s+use\s+tpl\s+\}\s+define\s+command\s+\{\s+command_name\s+"inject"$/mx, 'nagios value is a single line and does not end with a continuation');

my $icinga2 = Thruk::BP::Utils::_get_icinga2_objects($c, $obj);
is(scalar(split(/\n/mx, $icinga2)), 4, 'icinga2 service has one line for each attribute');
like($icinga2, qr/^\s+import\s+"tpl\s+\}\s+define\s+command\s+\{\s+command_name\s+\\"inject\\"\\\\\s*"$/mx, 'icinga2 value stays inside its string');
is(Thruk::BP::Utils::_quote_icinga2_value('a"b\\c'), 'a\\"b\\\\c', 'icinga2 value has quotes and backslashes escaped');
