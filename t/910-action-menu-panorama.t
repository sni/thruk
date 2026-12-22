use warnings;
use strict;
use Cpanel::JSON::XS qw/decode_json/;
use File::Spec;
use File::Temp qw/tempdir/;
use Test::More;

use Thruk::Config 'noautoload';
use Thruk::Utils::Filter ();

BEGIN {
    plan skip_all => 'backends required' if(!-s 'thruk_local.conf' and !defined $ENV{'PLACK_TEST_EXTERNALSERVER_URI'});
}

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

# regression test for issue #1472:
# Panorama renders every *.js action menu into one page. Menus are resolved by a
# global function name, so two menus whose first function shares a name clobber
# each other and every host shows the same (last alphabetical) menu. Each menu
# must keep its own copy of the function so colliding names do not collide.

my $config = Thruk::Config::set_config_env();

# two js menus whose first function shares the name js_collision
my $dir = tempdir(CLEANUP => 1);
sub _menu_file {
    my($name, $label) = @_;
    my $file = File::Spec->catfile($dir, $name);
    open(my $fh, '>', $file) or die;
    print $fh 'function js_collision(d) { return({"icon":"uil-link","label":"'.$label.'"}); }';
    close($fh);
    return $file;
}
my $file_aa = _menu_file('js_aa.js', 'menu_aa');
my $file_bz = _menu_file('js_bz.js', 'menu_bz');

$config->{'action_menu_items'} = {
    js_aa => 'file://'.$file_aa,
    js_bz => 'file://'.$file_bz,
};

my $res = TestUtils::request('/thruk/cgi-bin/panorama.cgi');
my $content = $res->content;

ok($res->is_success, 'panorama page renders');
like($content, qr/_thruk_action_menus\s*=\s*\{\}/, 'menu registry declared');

# both distinct bodies are embedded, each in its own IIFE, so the collision is resolved
like($content, qr/menu_aa/, 'menu_aa body embedded');
like($content, qr/menu_bz/, 'menu_bz body embedded');

# each menu resolves through the registry with its own id, not a shared global name
like($content, qr/var action_menu_items\s*=\s*\[\{.*?\}\]\s*;/ms, 'action_menu_items json present');
my($json) = $content =~ /var action_menu_items\s*=\s*(\[\{.*?\}\])\s*;/ms;
ok(defined $json, 'action_menu_items json captured');
my $menus = decode_json($json);
is(scalar @{$menus}, 2, 'both menus present in action_menu_items');
my %by_name = map { $_->{'name'} => $_ } @{$menus};
is($by_name{'js_aa'}->{'function'}, 'js_collision', 'js_aa carries its function name');
is($by_name{'js_bz'}->{'function'}, 'js_collision', 'js_bz carries its function name');
is($by_name{'js_aa'}->{'id'}, 'js_aa', 'js_aa resolves to its own registry id');
is($by_name{'js_bz'}->{'id'}, 'js_bz', 'js_bz resolves to its own registry id');
is((() = $content =~ /\Q_thruk_action_menus["\E/g), 2, 'two registry entries emitted, one per menu file');

# distinct files sanitizing to the same name (ex. a-b.js and a_b.js) must get
# distinct registry ids so one does not shadow the other
{
    my $file_ab = _menu_file('a-b.js', 'menu_dedupe_a');
    my $file_ab1 = _menu_file('a_b.js', 'menu_dedupe_b');
    $config->{'action_menu_items'} = {
        'a-b' => 'file://'.$file_ab,
        'a_b' => 'file://'.$file_ab1,
    };
    my $res2 = TestUtils::request('/thruk/cgi-bin/panorama.cgi');
    my $content2 = $res2->content;
    ok($res2->is_success, 'dedupe page renders');
    my($json2) = $content2 =~ /var action_menu_items\s*=\s*(\[\{.*?\}\])\s*;/ms;
    ok(defined $json2, 'dedupe action_menu_items json captured');
    my $menus2 = decode_json($json2);
    my %b2 = map { $_->{'name'} => $_ } @{$menus2};
    is($b2{'a-b'}->{'id'}, 'a_b', 'a-b gets base id a_b');
    is($b2{'a_b'}->{'id'}, 'a_b_1', 'a_b gets distinct id a_b_1');
    is((() = $content2 =~ /\Q_thruk_action_menus["\E/g), 2, 'dedupe page embeds two distinct registry entries');
}

# a js menu without a parseable entry function is flagged as an error
{
    my $no_fn = File::Spec->catfile($dir, 'js_nofn.js');
    open(my $fh, '>', $no_fn) or die;
    print $fh "var not_a_menu = 1;\n";
    close($fh);
    $config->{'action_menu_items'} = { js_nofn => 'file://'.$no_fn };
    local $ENV{'THRUK_TEST_NO_LOG'} = "";
    my $menu = Thruk::Utils::Filter::get_action_menu(TestUtils::get_c(), 'js_nofn');
    is($ENV{'THRUK_TEST_NO_LOG'}, "error in action menu js_nofn: no function found\n", 'logs only the missing function error');
    is($menu->{'type'}, 'js', 'menu detected as js');
    is($menu->{'err'}, 'no function in menu js_nofn', 'missing entry function yields err');
}

done_testing();
