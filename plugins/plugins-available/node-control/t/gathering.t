use warnings;
use strict;
use File::Temp qw/tempdir/;
use Test::More;

use lib 't', 'plugins/plugins-available/node-control/lib';
use TestUtils;

use Thruk::NodeControl::Utils ();
use Thruk::Utils::IO ();

my $c = TestUtils::get_c();
my $peer = $c->db->get_peers()->[0];
plan skip_all => 'backends required' unless defined $peer;
plan tests => 7;
local $c->config->{'var_path'} = tempdir(CLEANUP => 1);
my $dir = $c->config->{'var_path'}.'/node_control';
Thruk::Utils::IO::mkdir_r($dir);
my $file = $dir.'/'.$peer->{'key'}.'.json';
my $old = time() - 600;

Thruk::Utils::IO::json_lock_store($file, { gathering => $$, last_gather_runtime => $old });
alarm(240);
is(Thruk::NodeControl::Utils::get_server($c, $peer, {})->{'gathering'}, $$, 'a new gather can follow an old result');
ok(alarm(0), 'reading cached facts preserves the caller timeout');
utime $old, $old, $file or die $!;
is(Thruk::NodeControl::Utils::get_server($c, $peer, {})->{'gathering'}, 0, 'expire a legacy marker with a live PID');
is(Thruk::Utils::IO::json_retrieve($file)->{'gathering'}, 0, 'clear the cached marker');

Thruk::Utils::IO::json_lock_store($file, { gathering => $$, gathering_started => $old });
is(Thruk::NodeControl::Utils::get_server($c, $peer, {})->{'gathering'}, 0, 'a recent cache write does not extend a gather');

{
    no warnings 'redefine';
    local *Thruk::NodeControl::Utils::_ansible_adhoc_cmd = sub {
        ok(alarm(0), 'the gather timeout is active after locking the cache');
        my $facts = Thruk::Utils::IO::json_retrieve($file);
        ok($facts->{'gathering_started'} > $old, 'record the new gather start');
        die "stop before running ansible\n";
    };
    Thruk::NodeControl::Utils::ansible_get_facts($c, $peer, 1);
}
