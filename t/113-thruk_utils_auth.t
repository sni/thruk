use warnings;
use strict;
use Test::More;

plan tests => 26;

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

undef $ENV{'THRUK_MODE'}; # do not die on backend errors

use_ok('Thruk::Utils::Auth');

################################################################################
my $c = TestUtils::get_c();
ok($c->user, "user object exists");

################################################################################
# permissions with selected services
{
    my $permissions = [{
        'hostgroups' => ['*'],
        'hostgroups_op' => '=',
        'hosts' => ['*'],
        'hosts_op' => '=',
        'services' => ['Https', 'Http', 'Disk /'],
        'services_op' => '=',
        'with_services' => '2'
    }];
    my $expected_hst_filter = [{ 'name' => { '!=' => '' } }];
    $c->user->{'permissions'} = $permissions;
    my $filter = Thruk::Utils::Auth::permissions_filter($c, 'hosts');
    is_deeply($filter, $expected_hst_filter, "hosts filter is correct");

    # host cmd filter
    $filter = Thruk::Utils::Auth::permissions_filter($c, 'hosts', 1);
    is_deeply($filter, [], "hosts cmd filter is correct");

    my $expected_svc_filter = [{
        '-and' => [
                    { 'description' => { '!=' => '' } },
                    { '-or' => [
                            { 'description' => { '=' => 'Https' } },
                            { 'description' => { '=' => 'Http' } },
                            { 'description' => { '=' => 'Disk /' } }
                        ]
                    }
                ]
    }];
    $filter = Thruk::Utils::Auth::permissions_filter($c, 'services');
    is_deeply($filter, $expected_svc_filter, "hosts filter is correct");

    # service cmd filter
    $filter = Thruk::Utils::Auth::permissions_filter($c, 'services', 1);
    is_deeply($filter, [], "service filter is correct");
};

################################################################################
# Site restrictions apply to wildcard reads and commands.
{
    my $rule = { hosts => ['*'], with_services => 1, with_backends => 1,
                 backends => ['east', 'west'], hst_commands => 1, svc_commands => 1 };
    local $c->user->{'permissions'} = [$rule];
    local $c->user->{'roles'} = [];
    local $c->stash->{'has_lmd'} = 1;
    for my $role (qw/all_hosts all_services all_host_commands all_service_commands/) {
        ok(!$c->user->check_user_roles('authorized_for_'.$role), "site restriction prevents global $role");
    }
    my $sites = { '-or' => [map { { peer_key => { '=' => $_ } } } qw/east west/] };
    for my $type (qw/hosts services/) {
        my $column = $type eq 'hosts' ? 'name' : 'description';
        my $expected = [{ '-and' => [$sites, { $column => { '!=' => '' } }] }];
        is_deeply(Thruk::Utils::Auth::permissions_filter($c, $type, 1), $expected, "both sites included for $type");
        local $rule->{'backends'} = [];
        is_deeply(Thruk::Utils::Auth::permissions_filter($c, $type), [], "empty sites grant no $type");
    }
}

{
    my $disk = { hosts => ['alpha'], services => ['Disk'], with_services => 2, svc_commands => 1 };
    my $http = { hosts => ['beta'], services => ['HTTP'], with_services => 2, svc_commands => 1 };
    local $c->user->{'permissions'} = [$disk, $http];
    my $pairs = [{ '-or' => [
        { '-and' => [{ host_name => { '=' => 'alpha' } }, { description => { '=' => 'Disk' } }] },
        { '-and' => [{ host_name => { '=' => 'beta' } }, { description => { '=' => 'HTTP' } }] },
    ] }];
    for my $commands (0, 1) {
        is_deeply(Thruk::Utils::Auth::permissions_filter($c, 'services', $commands), $pairs,
                  "host and service stay paired (commands=$commands)");
    }
    $c->user->{'permissions'} = [$disk];
    $disk->{'services'} = [];
    is_deeply(Thruk::Utils::Auth::permissions_filter($c, 'services'), [], "empty specific services grant none");
}

{
    local $c->config->{'use_authentication'} = 1;
    local $c->config->{'logcache'} = 0;
    local $c->user->{'roles'} = [];
    local $c->user->{'permissions'} = [];
    my $base = Thruk::Utils::Auth::get_auth_filter($c, 'log')->{'-or'};
    my $rule = { hosts => ['alpha'], with_services => 0 };
    $c->user->{'permissions'} = [$rule];
    my $host = { host_name => { '=' => 'alpha' } };
    my $host_logs = { '-and' => [{ service_description => undef }, [$host]] };
    is_deeply(Thruk::Utils::Auth::get_auth_filter($c, 'log'), { '-or' => [@{$base}, $host_logs] },
              "host-only rule adds only host logs");
    $rule->{'with_services'} = 2;
    $rule->{'services'} = ['Disk'];
    my $service_logs = { '-and' => [
        { service_description => { '!=' => undef } },
        [{ '-and' => [$host, { service_description => { '=' => 'Disk' } }] }],
    ] };
    is_deeply(Thruk::Utils::Auth::get_auth_filter($c, 'log'), { '-or' => [@{$base}, $host_logs, $service_logs] },
              "specific service rule adds only matching service logs");
}

################################################################################
# permissions with custom variables
{
    my $permissions = [{
        'hst_custom_val' => '1',
        'hst_custom_op' => '=',
        'hst_custom_var' => 'TEST',
        'svc_custom_var' => 'TEST',
        'svc_custom_op' => '=',
        'svc_custom_val' => '2',
        'with_services' => '2'
    }];
    my $expected_hst_filter = [ { 'custom_variables' => { '=' => 'TEST 1' } } ];
    $c->user->{'permissions'} = $permissions;
    my $filter = Thruk::Utils::Auth::permissions_filter($c, 'hosts');
    is_deeply($filter, $expected_hst_filter, "hosts filter is correct");

    # host cmd filter
    $filter = Thruk::Utils::Auth::permissions_filter($c, 'hosts', 1);
    is_deeply($filter, [], "hosts cmd filter is correct");

    my $expected_svc_filter = [{
        '-and' => [{ 'host_custom_variables' => { '=' => 'TEST 1' } },
                   { 'custom_variables'      => { '=' => 'TEST 2' } } ],
    }];
    $filter = Thruk::Utils::Auth::permissions_filter($c, 'services');
    is_deeply($filter, $expected_svc_filter, "hosts filter is correct");

    # service cmd filter
    $filter = Thruk::Utils::Auth::permissions_filter($c, 'services', 1);
    is_deeply($filter, [], "service filter is correct");
};

################################################################################
# comments/downtimes auth filter must use the columns of those tables
# (host_* / service_*), not hosts, services or log table columns
{
    local $c->config->{'use_authentication'} = 1;
    local $c->config->{'logcache'} = 0;
    local $c->user->{'roles'} = [];
    local $c->user->{'permissions'} = [{
        hosts          => ['alpha'],
        services       => ['Disk'],
        with_services  => '2',
        hst_custom_var => 'TEST', hst_custom_op => '=', hst_custom_val => '1',
        svc_custom_var => 'TEST', svc_custom_op => '=', svc_custom_val => '2',
    }];
    # collect all columns the backend sees, from the serialized filter
    require Monitoring::Livestatus::Class::Lite;
    my $cols = sub {
        my($filter) = @_;
        my %seen;
        for my $line (@{Monitoring::Livestatus::Class::Lite::filter_statement($filter, 'F:')}) {
            my($col) = $line =~ m/^\w+:+\s+(\S+)/mx; # skip group lines like F:Or: 2
            $seen{$col} = 1 if defined $col && length $col;
        }
        return [sort keys %seen];
    };
    my $expected = [ sort qw/host_contacts host_custom_variables host_name
                                 service_contacts service_custom_variables service_description/ ];
    is_deeply($cols->(Thruk::Utils::Auth::get_auth_filter($c, 'comments')), $expected,
              "comments filter uses only columns of the comments table");
    is_deeply($cols->(Thruk::Utils::Auth::get_auth_filter($c, 'downtimes')), $expected,
              "downtimes filter uses only columns of the downtimes table");
    is_deeply($cols->(Thruk::Utils::Auth::get_auth_filter($c, 'log')),
              [ sort qw/current_host_contacts current_host_custom_variables
                           current_service_contacts current_service_custom_variables
                           host_name service_description/ ],
              "log filter still uses columns of the log table");
}

################################################################################

