use warnings;
use strict;
use Data::Dumper;
use Test::More;
use utf8;

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

use_ok("Thruk::Utils::Panorama");

my $testfolder = $0;
$testfolder =~ s|/[^/]+$||gmx;

####################################################
my $c = TestUtils::get_c();
my $dashboard = Thruk::Utils::Panorama::load_dashboard($c, 1, undef, $testfolder."/data/utf8.tab");
isnt($dashboard, undef, "dashboard loaded");
is($dashboard->{'panlet_2'}->{'xdata'}->{'label'}->{'labeltext'}, 'codelabelöäüß€', 'label read from code part');
is($dashboard->{'panlet_1'}->{'xdata'}->{'label'}->{'labeltext'}, 'datalabelöäüß€', 'label read from __data__ part');

####################################################
# the dashboard id ends up in filenames, so only letters, numbers, dash and underscore are accepted
for my $nr ('../1', '1/../2', 'a.b', "1\n../../2", "../../2\n1", "1\n", '') {
    my $name = $nr;
    $name =~ s/\n/\\n/gmx;
    my $loaded = Thruk::Utils::Panorama::load_dashboard($c, $nr, undef, $testfolder."/data/utf8.tab");
    is($loaded, undef, "invalid dashboard id '".$name."' is not loaded");
    my $access = Thruk::Utils::Panorama::is_authorized_for_dashboard($c, $nr);
    is($access, Thruk::Utils::Panorama::ACCESS_NONE(), "no permissions for invalid dashboard id '".$name."'");
    my $saved  = Thruk::Utils::Panorama::save_dashboard($c, { 'id' => $nr, 'tab' => {} });
    is($saved, undef, "invalid dashboard id '".$name."' is not saved");
}

####################################################
# a panel name becomes an element id in the browser, it must be panlet_<nr> and nothing else
{
    use_ok("Thruk::Controller::panorama");
    require File::Temp;
    my $tempdir = File::Temp::tempdir(CLEANUP => 1);
    mkdir($tempdir.'/panorama');
    local $c->config->{'etc_path'}   = $tempdir;
    local $c->config->{'var_path'}   = $tempdir;
    local $c->stash->{'is_admin'}    = 1;
    local $c->stash->{'remote_user'} = 'test';

    my $evil  = "panlet_3\n\"><img src=x onerror=\"alert(1)\">";
    my $panel = { 'xdata' => { 'cls' => 'TP.TextLabelWidget' } };
    my $saved = Thruk::Utils::Panorama::save_dashboard($c, {
        'id'                => 'new',
        'tab'               => { 'xdata' => { 'title' => 'test' } },
        'pantab_1_panlet_1' => $panel,
        'panlet_2'          => $panel,
        $evil               => $panel,
        'pantab_1_'.$evil   => $panel,
        "panlet_4\n"        => $panel,
    });
    isnt($saved, undef, "dashboard saved");
    my $loaded = Thruk::Utils::Panorama::load_dashboard($c, $saved->{'nr'});
    is_deeply([sort grep(/panlet/mx, keys %{$loaded})], ['panlet_1', 'panlet_2'], 'malformed panel names are not saved');

    my $data = Thruk::Controller::panorama::_merge_dashboard_into_hash($c, {
        'id'         => 'pantab_1',
        'panlet_1'   => $panel,
        $evil        => $panel,
        "panlet_4\n" => $panel,
    }, {});
    is_deeply([sort keys %{$data}], ['pantab_1_panlet_1'], 'malformed panel names are not sent to the browser');
}

####################################################
done_testing();
