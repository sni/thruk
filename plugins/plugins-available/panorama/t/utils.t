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
done_testing();
