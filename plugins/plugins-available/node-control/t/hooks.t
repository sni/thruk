use warnings;
use strict;
use Test::More tests => 2;

use lib 'plugins/plugins-available/node-control/lib';
use Thruk::NodeControl::Utils ();

my $output = <<'END';
[ERROR]: Task failed: Module failed: non-zero return code
Origin: <adhoc 'shell' task>

site@host | FAILED | rc=1 >>
omd home not clean
 M version
?? etc/thruk/plugins-enabled/agentsnon-zero return code
END

my ($log, $rc);
{
    no warnings 'redefine';
    local *Thruk::NodeControl::Utils::_remote_cmd = sub { return (0, 'job') };
    local *Thruk::Utils::External::wait_for_peer_job = sub {
        print $output if $_[5];
        return { rc => 2, stdout => $output };
    };
    local *STDOUT;
    open STDOUT, '>', \$log or die $!;
    $rc = Thruk::NodeControl::Utils::_remote_run_hook(undef, {}, 'exit 1', {});
}
is($rc, 1, 'return the hook exit code');
is($log, "*** [ERROR] omd home not clean\n M version\n?? etc/thruk/plugins-enabled/agents\n",
    'highlight the hook failure and preserve the file list without the Ansible suffix');
