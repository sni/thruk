package Thruk::Utils::Auth;

=head1 NAME

Thruk::Utils::Auth - Authorization Utilities for Thruk

=head1 DESCRIPTION

Authorization Utilities Collection for Thruk

=cut

use warnings;
use strict;
use Carp;

use Thruk::Utils ();
use Thruk::Utils::Log qw/:all/;
use Thruk::Utils::Status ();

##############################################
=head1 METHODS

=cut

##############################################

=head2 get_auth_filter

  my $filter = get_auth_filter('hosts');

returns a filter which can be used for authorization

=cut
sub get_auth_filter {
    my($c, $type, $strict, $cmd_permissions, $show_cmdline_permissions) = @_;
    $strict = 0 unless defined $strict;

    return if $type eq 'status';

    confess("no backend!") unless defined $c->db();

    # if authentication is completely disabled
    if($c->config->{'use_authentication'} == 0 and $c->config->{'use_ssl_authentication'} == 0) {
        return;
    }

    # no user at all, for example when used by cli
    unless ($c->user_exists) {
        return;
    }

    if($strict and $type ne 'hosts' and $type ne 'services') {
        croak("strict authorization not implemented for: ".$type);
    }

    my $can_submit_commands = $c->user->get('can_submit_commands');
    my $user_name           = $c->user->get('username');

    # host authorization
    if($type eq 'hosts') {
        if(!$cmd_permissions && !$show_cmdline_permissions && !$strict && $c->check_user_roles('authorized_for_all_hosts')) {
            return();
        }
        if($show_cmdline_permissions) {
            return(Thruk::Utils::combine_filter(
                '-or', [
                    {'name' => '' }, # match nothing
                    @{permissions_filter($c, 'hosts', $cmd_permissions, $show_cmdline_permissions)},
                ],
            ));
        }
        return(Thruk::Utils::combine_filter(
            '-or', [
                (!$cmd_permissions || $can_submit_commands) ? {'contacts' => { '>=' => $user_name }} : {'name' => '' },
                @{permissions_filter($c, 'hosts', $cmd_permissions, $show_cmdline_permissions)},
            ],
        ));
    }

    # hostgroups authorization
    elsif($type eq 'hostgroups') {
        return();
    }

    # service authorization
    elsif($type eq 'services') {
        if(!$cmd_permissions && !$show_cmdline_permissions && !$strict && $c->check_user_roles('authorized_for_all_services')) {
            return();
        }
        if($show_cmdline_permissions) {
            return(Thruk::Utils::combine_filter(
                '-or', [
                    {'description' => '' }, # match nothing
                    @{permissions_filter($c, 'services', undef, $show_cmdline_permissions)},
                ],
            ));
        }
        if($c->config->{'use_strict_host_authorization'}) {
            return(Thruk::Utils::combine_filter(
                '-or', [
                    (!$cmd_permissions || $can_submit_commands) ? {'contacts' => { '>=' => $user_name }} : {'description' => '' },
                    @{permissions_filter($c, 'services', $cmd_permissions)},
                ],
            ));
        } else {
            return(Thruk::Utils::combine_filter(
                '-or', [
                    (!$cmd_permissions || $can_submit_commands) ? {'contacts' => { '>=' => $user_name }} : {'description' => '' },
                    (!$cmd_permissions || $can_submit_commands) ? {'host_contacts' => { '>=' => $user_name }} : {'description' => '' },
                    @{permissions_filter($c, 'services', $cmd_permissions)},
                ],
            ));
        }
    }

    # servicegroups authorization
    elsif($type eq 'servicegroups') {
        return();
    }

    # servicegroups authorization
    elsif($type eq 'timeperiods') {
        return();
    }

    # contactgroups authorization
    elsif($type eq 'contactgroups') {
        return();
    }

    # commands authorization
    elsif($type eq 'commands') {
        return();
    }

    elsif($type eq 'columns') {
        return();
    }

    # contacts authorization
    elsif($type eq 'contacts') {
        if($c->check_user_roles('authorized_for_admin')) {
            return();
        }
        return('name' => $c->user->get('username'));
    }

    # comments / downtimes authorization
    elsif($type eq 'comments' or $type eq 'downtimes') {
        my @filter;

        if(    $c->check_user_roles('authorized_for_all_services')
           and $c->check_user_roles('authorized_for_all_hosts')) {
            return;
        }

        if($c->check_user_roles('authorized_for_all_services')) {
            push @filter, { 'service_description' => { '!=' => undef } };
        } else {
            if($c->config->{'use_strict_host_authorization'}) {
                push @filter, [ Thruk::Utils::combine_filter(
                    '-or', [
                        {'service_contacts' => { '>=' => $user_name }},
                        @{_adjust_filter_prefix(permissions_filter($c, 'services'), 'services', $type)},
                    ],
                )];
            } else {
                push @filter, [ Thruk::Utils::combine_filter(
                    '-or', [
                        {'service_contacts' => { '>=' => $user_name }},
                        {'host_contacts' => { '>=' => $user_name }},
                        @{_adjust_filter_prefix(permissions_filter($c, 'services'), 'services', $type)},
                    ],
                )];
            }

        }

        if($c->check_user_roles('authorized_for_all_hosts')) {
            push @filter, { 'service_description' => undef };
        } else {
            if(Thruk::Base->config->{'use_strict_host_authorization'}) {
                push @filter, '-and ' => [
                                            [Thruk::Utils::combine_filter(
                                                                '-or', [
                                                                    {'host_contacts' => { '>=' => $user_name }},
                                                                    @{_adjust_filter_prefix(permissions_filter($c, 'hosts'), 'hosts', $type)},
                                                                ],
                                            )],
                                           'service_description' => undef,
                                         ];
            } else {
                push @filter, '-and ' => [
                                            [Thruk::Utils::combine_filter(
                                                '-or', [
                                                    {'host_contacts' => { '>=' => $user_name }},
                                                    @{_adjust_filter_prefix(permissions_filter($c, 'hosts'), 'hosts', $type)},
                                                ],
                                            )],
                                            'service_description' => undef,
                                         ];
            }
        }
        return Thruk::Utils::combine_filter('-or', \@filter);
    }

    # logfile authorization
    elsif($type eq 'log') {
        my @filter;
        my $log_filter = { filter => undef };

        if(    $c->check_user_roles('authorized_for_all_services')
           and $c->check_user_roles('authorized_for_all_hosts')
           and $c->check_user_roles('authorized_for_system_information')) {
            return({ auth_filter => $log_filter}) if $c->config->{'logcache'};
            return;
        }

        $log_filter->{'username'} = $c->user->get('username');

        # service log entries
        if($c->check_user_roles('authorized_for_all_services')) {
            $log_filter->{'authorized_for_all_services'} = 1;
            # allowed for all services related log entries
            push @filter, { 'service_description' => { '!=' => undef } };
        }
        else {
            push @filter, { '-and' => [
                              'current_service_contacts' => { '>=' => $c->user->get('username') },
                              'service_description'      => { '!=' => undef },
                          ]}
        }

        # host log entries
        if($c->check_user_roles('authorized_for_all_hosts')) {
            $log_filter->{'authorized_for_all_hosts'} = 1;
            # allowed for all host related log entries
            push @filter, { '-and' => [ 'service_description' => undef,
                                        'host_name'           => { '!=' => undef } ],
                          };
        }
        else {
            if(Thruk::Base->config->{'use_strict_host_authorization'}) {
                $log_filter->{'strict'} = 1;
                # only allowed for the host itself, not the services
                push @filter, { -and => [ 'current_host_contacts' => { '>=' => $c->user->get('username') }, { 'service_description' => undef }]};
            } else {
                # allowed for all hosts and its services
                push @filter, { 'current_host_contacts' => { '>=' => $c->user->get('username') } };
            }
        }

        # other log entries
        if($c->check_user_roles('authorized_for_system_information')) {
            $log_filter->{'authorized_for_system_information'} = 1;
            # everything not related to a specific host or service
            push @filter, { '-and' => [ 'service_description' => undef, 'host_name' => undef ]};
        }

        # log permissions from teams
        for my $type ('hosts', 'services') {
            my $rules = permissions_filter($c, $type);
            next unless @{$rules};
            my $service = $type eq 'hosts' ? undef : { '!=' => undef };
            push @filter, { '-and' => [
                { service_description => $service },
                _adjust_filter_prefix($rules, $type, 'log'),
            ]};
        }

        # combine all filter by OR
        $log_filter->{'filter'} = {'-or' => \@filter};
        return({ auth_filter => $log_filter}) if $c->config->{'logcache'};
        return($log_filter->{'filter'});
    }
    elsif($type eq 'contact') {
        if($c->check_user_roles('authorized_for_configuration_information')) {
            return();
        }
        return('name' => $c->user->get('username'));
    }

    else {
        confess("type $type not supported");
    }

    confess("cannot authorize query");
}

##############################################

=head2 permissions_filter

  my $filter = permissions_filter($c, $type, $cmd_permissions, $show_cmdline_permissions);

returns filter for permissions from teams permissions

=cut
sub permissions_filter {
    my($c, $type, $cmd_permissions, $show_cmdline_permissions) = @_;

    die("unknown type") if($type ne 'hosts' && $type ne 'services');

    my $permissions = $c->user->{'permissions'};

    # filter matching permissions
    my @matched;
    for my $p (@{$permissions}) {
        next if $type eq 'services' && !$p->{'with_services'};
        next if ($show_cmdline_permissions && !$p->{'show_command_line'});
        if($type eq 'hosts') {
            next if ($cmd_permissions && !$p->{'hst_commands'});
        } else {
            next if ($cmd_permissions && !$p->{'svc_commands'});
        }

        push @matched, $p;
    }

    return([]) unless scalar @matched > 0;

    my @rules;
    for my $p (@matched) {
        my(@hst_filter, @svc_filter);
        my $peer_filter;
        if($p->{'with_backends'}) {
            next unless $c->stash->{'has_lmd'};
            my @peers = map { { peer_key => { '=' => $_ } } }
                        grep { defined && length } @{$p->{'backends'}};
            next unless @peers;
            $peer_filter = Thruk::Utils::combine_filter('-or', \@peers);
        }
        if($type eq 'services') {
            for my $s (@{$p->{'services'}}) {
                next unless defined $s && length $s;
                my $search = {
                    text_filter => [{
                        'type'  => 'service',
                        'op'    => $p->{'services_op'} || '=',
                        'value' => $s,
                    }],
                };
                my(undef, $servicefilter) = Thruk::Utils::Status::single_search($c, $search, 1);
                push @svc_filter, $servicefilter;
                _warn($search) if $c->stash->{'has_error'};
                die("invalid auth filter") if $c->stash->{'has_error'};
            }
            if($p->{'svc_custom_var'}) {
                my $search = {
                    text_filter => [{
                        'type'    => 'custom variable',
                        'op'      => $p->{'svc_custom_op'} || '=',
                        'value'   => $p->{'svc_custom_val'},
                        'val_pre' => $p->{'svc_custom_var'},
                    }],
                };
                my($hostfilter) = Thruk::Utils::Status::single_search($c, $search, 1, undef, 1);
                push @svc_filter, $hostfilter; # use the host filter here, because the service filter would match host and service variables and we don't want that here
                _warn($search) if $c->stash->{'has_error'};
                die("invalid auth filter") if $c->stash->{'has_error'};
            }
        }
        for my $hg (@{$p->{'hostgroups'}}) {
            my $search = {
                text_filter => [{
                    'type'  => 'hostgroup',
                    'op'    => $p->{'hostgroups_op'} || '=',
                    'value' => $hg,
                }],
            };
            my($hostfilter, $servicefilter) = Thruk::Utils::Status::single_search($c, $search, 1);
            push @hst_filter, ($type eq 'hosts' ? $hostfilter : $servicefilter);
            _warn($search) if $c->stash->{'has_error'};
            die("invalid auth filter") if $c->stash->{'has_error'};
        }
        for my $h (@{$p->{'hosts'}}) {
            my $search = {
                text_filter => [{
                    'type'  => 'host',
                    'op'    => $p->{'hosts_op'} || '=',
                    'value' => $h,
                }],
            };
            my($hostfilter, $servicefilter) = Thruk::Utils::Status::single_search($c, $search, 1);
            push @hst_filter, ($type eq 'hosts' ? $hostfilter : $servicefilter);
            _warn($search) if $c->stash->{'has_error'};
            die("invalid auth filter") if $c->stash->{'has_error'};
        }
        if($p->{'hst_custom_var'}) {
            my $search = {
                text_filter => [{
                    'type'    => 'custom variable',
                    'op'      => $p->{'hst_custom_op'} || '=',
                    'value'   => $p->{'hst_custom_val'},
                    'val_pre' => $p->{'hst_custom_var'},
                }],
            };
            my($hostfilter, $servicefilter) = Thruk::Utils::Status::single_search($c, $search, undef, 1, 1);
            push @hst_filter, ($type eq 'hosts' ? $hostfilter : $servicefilter);
            _warn($search) if $c->stash->{'has_error'};
            die("invalid auth filter") if $c->stash->{'has_error'};
        }
        my $hosts = Thruk::Utils::combine_filter('-or', [_filter_dups(\@hst_filter)]);
        next unless defined $hosts;
        my $services = Thruk::Utils::combine_filter('-or', [_filter_dups(\@svc_filter)]);
        next if $type eq 'services' && $p->{'with_services'} eq '2' && !defined $services;
        push @rules, Thruk::Utils::combine_filter('-and', [$peer_filter, $hosts, $services]);
    }

    return [] unless @rules;
    return [Thruk::Utils::Status::improve_filter(Thruk::Utils::combine_filter('-or', [_filter_dups(\@rules)]))];
}

##############################################
# remove duplicates from filter
sub _filter_dups {
    my($filter) = @_;

    my %seen;
    my @filtered;

    require Monitoring::Livestatus::Class::Lite;
    for my $f (@{$filter}) {
        my $key = join("\n", @{Monitoring::Livestatus::Class::Lite::filter_statement($f, "F:")});
        next if $seen{$key}++;
        $seen{$key} = 1;
        push @filtered, $f;
    }

    return @filtered;
}

##############################################
sub _adjust_filter_prefix {
    my($filter, $type, $table) = @_;

    if(ref $filter eq 'ARRAY') {
        for my $f (@{$filter}) {
            _adjust_filter_prefix($f, $type, $table);
        }

        return $filter;
    }
    if(ref $filter eq 'HASH') {
        for my $key (sort keys %{$filter}) {
            if($key eq '-and' || $key eq '-or') {
                _adjust_filter_prefix($filter->{$key}, $type, $table);
                next;
            }

            next if $key eq 'peer_key' || $key eq 'host_name';
            my $newKey;
            if(   $key eq 'name')        { $newKey = 'host_name'; }
            elsif($key eq 'description') { $newKey = 'service_description'; }
            elsif($table eq 'log') {
                # log table uses current_host_* / current_service_* columns
                if($type eq 'hosts')    { $newKey = 'current_host_'.$key; }
                elsif($key =~ m/^host_/mx) { $newKey = 'current_'.$key; }
                else                    { $newKey = 'current_service_'.$key; }
            }
            # comments/downtimes tables use host_* / service_* columns
            elsif($key =~ m/^host_/mx) { $newKey = $key; } # already prefixed, e.g. host_name
            elsif($type eq 'hosts')    { $newKey = 'host_'.$key; }
            else                       { $newKey = 'service_'.$key; }

            if($key ne $newKey) {
                $filter->{$newKey} = delete $filter->{$key};
            }
        }

        return $filter;
    }

    return $filter;
}

##############################################

1;
