package Thruk::Controller::Rest::V1::bp;

use warnings;
use strict;

use Thruk::Controller::rest_v1 ();
use Thruk::Utils::IO ();

=head1 NAME

Thruk::Controller::Rest::V1::bp - Business Process Rest interface version 1

=head1 DESCRIPTION

Thruk Controller

=head1 METHODS

=cut

##########################################################
# REST PATH: GET /thruk/bp
# lists business processes.
Thruk::Controller::rest_v1::register_rest_path_v1('GET', qr%^/thruk/bp$%mx, \&_rest_get_thruk_bp);
sub _rest_get_thruk_bp {
    my($c) = @_;
    require Thruk::BP::Utils;

    my $bps = Thruk::BP::Utils::load_bp_data($c, { drafts => 1 });
    my $data = [];
    for my $bp (@{$bps}) {
        push @{$data}, $bp->TO_JSON();
    }
    return($data);
}

##########################################################
# REST PATH: GET /thruk/bp/<nr>
# business processes for given number.
# alias for /thruk/bp?id=<nr>
Thruk::Controller::rest_v1::register_rest_path_v1('GET', qr%^/thruk/bp/(\d+)$%mx, \&_rest_get_thruk_bp_by_id);
sub _rest_get_thruk_bp_by_id {
    my($c, undef, $nr) = @_;
    require Thruk::BP::Utils;

    my $bps = Thruk::BP::Utils::load_bp_data($c, { id => $nr, drafts => 1 });
    if($bps->[0]) {
        return($bps->[0]->TO_JSON());
    }
    return({ 'message' => 'no such business process', code => 404 });
}

##########################################################
# REST PATH: POST /thruk/bp
# create new business process.
Thruk::Controller::rest_v1::register_rest_path_v1('POST', qr%^/thruk/bp$%mx, \&_rest_get_thruk_bp_new, ['authorized_for_business_processes']);
sub _rest_get_thruk_bp_new {
    my($c) = @_;
    require Thruk::Utils::Reports;
    require Thruk::BP::Utils;
    require Thruk::BP::Components::BP;

    Thruk::BP::Utils::clean_orphaned_edit_files($c, 86400);
    my($file, $newid) = Thruk::BP::Utils::next_free_bp_file($c, $c->req->parameters->{'id'});
    my $bp = Thruk::BP::Components::BP->new($c, $file, $c->req->parameters);
    my $label = Thruk::BP::Utils::clean_nasty($c->req->parameters->{'name'} || 'New Business Process');
    $label = Thruk::BP::Utils::make_uniq_label($c, $label);
    $bp->set_label($c, $label);
    $bp->save($c);

    my $bps = Thruk::BP::Utils::load_bp_data($c);
    my($rc,$msg) = Thruk::BP::Utils::save_bp_objects($c, $bps);
    Thruk::BP::Utils::update_cron_file($c); # check cronjob
    if($rc != 0) {
        return({ 'message' => 'reload command failed', code => 500 });
    }

    $bps = Thruk::BP::Utils::load_bp_data($c, { id => $newid, drafts => 1 });
    if(!$bps->[0]) {
        return({ 'message' => 'creating business process failed', code => 500 });
    }
    return({ 'message' => 'business process successfully created', data => $bps->[0]->TO_JSON() });
}

##########################################################
# REST PATH: POST /thruk/bp/<nr>
# update business processes configuration for given number.
# REST PATH: PATCH /thruk/bp/<nr>
# update business processes configuration partially for given number.
# REST PATH: DELETE /thruk/bp/<nr>
# remove business processes for given number.
Thruk::Controller::rest_v1::register_rest_path_v1(['POST', 'PATCH','DELETE'], qr%^/thruk/bp/(\d+)$%mx, \&_rest_get_thruk_bp_by_id_crud, ['authorized_for_business_processes']);
sub _rest_get_thruk_bp_by_id_crud {
    my($c, undef, $nr) = @_;
    require Thruk::BP::Utils;

    my $bps = Thruk::BP::Utils::load_bp_data($c, { id => $nr, drafts => 1 });
    if(!$bps->[0]) {
        return({ 'message' => 'no such business process', code => 404 });
    }
    my $bp     = $bps->[0];
    my $method = $c->req->method;

    my $action = "updated";
    if($method eq 'DELETE') {
        $bp->remove($c);
        $action = "removed";
    }
    if($method eq 'PATCH') {
        my $file = delete $bp->{'file'};
        Thruk::Utils::IO::merge_deep($bp, $c->req->parameters);
        $bp->set_file($c, $file);
        $bp->{'id'} = $nr;
        $bp->save($c);
        $bp->commit($c);
    }
    if($method eq 'POST') {
        $bp->FROM_JSON($c, $c->req->parameters);
        $bp->save($c);
        $bp->commit($c);
    }

    $bps = Thruk::BP::Utils::load_bp_data($c);
    my($rc,$msg) = Thruk::BP::Utils::save_bp_objects($c, $bps);
    Thruk::BP::Utils::update_cron_file($c); # check cronjob
    if($rc != 0) {
        return({ 'message' => 'reload command failed', code => 500 });
    }
    return({ 'message' => 'business process successfully '.$action });
}

##########################################################
# REST PATH: POST /thruk/bp/<nr>/refresh
# recalculate business processes status for given number.
Thruk::Controller::rest_v1::register_rest_path_v1(['POST'], qr%^/thruk/bp/(\d+)/refresh$%mx, \&_rest_get_thruk_bp_by_id_refresh, ['authorized_for_business_processes']);
sub _rest_get_thruk_bp_by_id_refresh {
    my($c, undef, $nr) = @_;
    require Thruk::BP::Utils;

    my $bps = Thruk::BP::Utils::load_bp_data($c, { id => $nr, drafts => 1 });
    if(!$bps->[0]) {
        return({ 'message' => 'no such business process', code => 404 });
    }
    my $bp = $bps->[0];
    $bp->update_status($c);

    return({ 'message' => 'business process refreshed successfully' });
}

##########################################################
# REST PATH: GET /thruk/bp/<nr>/objects
# combined list of hosts and services directly referenced by a business process.
# see https://www.naemon.io/documentation/usersguide/livestatus.html#hosts for host columns.
# see https://www.naemon.io/documentation/usersguide/livestatus.html#services for service columns.
Thruk::Controller::rest_v1::register_rest_path_v1('GET', qr%^/thruk/bp/(\d+)/objects$%mx, \&_rest_get_thruk_bp_objects);
sub _rest_get_thruk_bp_objects {
    my($c, undef, $nr) = @_;
    require Thruk::BP::Utils;

    my $bps = Thruk::BP::Utils::load_bp_data($c, { id => $nr, drafts => 1 });
    if(!$bps->[0]) {
        return({ 'message' => 'no such business process', code => 404 });
    }
    my $objects = [];
    _bp_objects_collect($c, $bps->[0], $objects);
    return($objects);
}

##########################################################
# REST PATH: GET /thruk/bp/<nr>/objects/recursive
# combined list of hosts and services including all transitively linked BPs.
# see https://www.naemon.io/documentation/usersguide/livestatus.html#hosts for host columns.
# see https://www.naemon.io/documentation/usersguide/livestatus.html#services for service columns.
Thruk::Controller::rest_v1::register_rest_path_v1('GET', qr%^/thruk/bp/(\d+)/objects/recursive$%mx, \&_rest_get_thruk_bp_objects_recursive);
sub _rest_get_thruk_bp_objects_recursive {
    my($c, undef, $nr) = @_;
    require Thruk::BP::Utils;
    require Thruk::Utils;

    my $bps = Thruk::BP::Utils::load_bp_data($c, { id => $nr, drafts => 1 });
    if(!$bps->[0]) {
        return({ 'message' => 'no such business process', code => 404 });
    }
    my %bp_lookup;
    my $objects = [];
    _bp_objects_recurse($c, $bps->[0], $objects, \%bp_lookup);
    return($objects);
}

sub _bp_objects_collect {
    my($c, $bp, $objects) = @_;
    my $livedata = $bp->bulk_fetch_live_data($c, 1, 1);

    if($livedata->{'hosts'}) {
        for my $name (sort keys %{$livedata->{'hosts'}}) {
            my $h = $livedata->{'hosts'}->{$name};
            push @{$objects}, { %{$h}, 'host_name' => $name, '_type' => 'host' };
        }
    }
    if($livedata->{'services'}) {
        for my $hostname (sort keys %{$livedata->{'services'}}) {
            for my $svcname (sort keys %{$livedata->{'services'}->{$hostname}}) {
                my $s = $livedata->{'services'}->{$hostname}{$svcname};
                push @{$objects}, { %{$s}, '_type' => 'service' };
            }
        }
    }
    return;
}

sub _bp_objects_recurse {
    my($c, $bp, $objects, $bp_lookup) = @_;
    my $bp_id = $bp->{'id'};
    return if $bp_lookup->{$bp_id};
    $bp_lookup->{$bp_id} = 1;

    my $livedata = $bp->bulk_fetch_live_data($c, 1, 1);
    if($livedata->{'hosts'}) {
        for my $name (sort keys %{$livedata->{'hosts'}}) {
            my $h = $livedata->{'hosts'}->{$name};
            push @{$objects}, { %{$h}, 'host_name' => $name, '_type' => 'host' };
        }
    }
    if($livedata->{'services'}) {
        for my $hostname (sort keys %{$livedata->{'services'}}) {
            for my $svcname (sort keys %{$livedata->{'services'}->{$hostname}}) {
                my $s = $livedata->{'services'}->{$hostname}{$svcname};
                push @{$objects}, { %{$s}, '_type' => 'service' };
            }
        }
    }

    my %recursive_bps;
    if($livedata->{'hosts'}) {
        for my $host (values %{$livedata->{'hosts'}}) {
            my $vars = Thruk::Utils::get_custom_vars($c, $host);
            if($vars->{'THRUK_BP_ID'} && !$bp_lookup->{$vars->{'THRUK_BP_ID'}}) {
                $recursive_bps{$vars->{'THRUK_BP_ID'}} = 1;
            }
        }
    }
    if($livedata->{'services'}) {
        for my $name (keys %{$livedata->{'services'}}) {
            for my $service (values %{$livedata->{'services'}->{$name}}) {
                my $vars = Thruk::Utils::get_custom_vars($c, $service);
                if($vars->{'THRUK_BP_ID'} && !$bp_lookup->{$vars->{'THRUK_BP_ID'}}) {
                    $recursive_bps{$vars->{'THRUK_BP_ID'}} = 1;
                }
            }
        }
    }
    for my $link_id (sort keys %recursive_bps) {
        my $linked = Thruk::BP::Utils::load_bp_data($c, { id => $link_id });
        if(scalar @{$linked} == 1) {
            _bp_objects_recurse($c, $linked->[0], $objects, $bp_lookup);
        }
    }
    return;
}

##########################################################

1;
