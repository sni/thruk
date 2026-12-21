use warnings;
use strict;
use Test::More;

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

BEGIN {
    unshift @INC, 'lib', 'plugins/plugins-available/node-control/lib';
    require_ok 'Thruk::NodeControl::Utils';
    require_ok 'Thruk::Utils';
}

# federation values reported by a possibly untrusted peer are later used
# unquoted in ssh/ansible commands and the hook environment, so unsafe
# values must be rejected (emptied) by the allow-list guard
my %cases = (
    omd_site    => [
        [ '127.0.0.1, -c local -m shell -a id #', '' ],  # ab5aa05bb bypass: argument injection
        [ '5.40 $(id)',                               '' ],  # ab5aa05bb bypass: unquoted space
    ],
    omd_version => [
        [ '5.40$(id)',                                 '' ],  # command substitution
        [ '5.40; rm -rf /',                             '' ],  # metacharacters
        [ '5.40',                                        '5.40' ],
        [ '5.40-labs_2.el9~1',                           '5.40-labs_2.el9~1' ],
    ],
    host_name   => [
        [ '$(id)',                                        '' ],
        [ '-oProxyCommand=x',                             '' ],  # leading dash (option injection)
        [ '127.0.0.1, -c local -m shell -a id #',         '' ],
        [ 'node1.example',                                'node1.example' ],
        [ 'node1.example:3000',                           'node1.example:3000' ],
        [ '2001:db8::1',                                  '2001:db8::1' ],
    ],
);
sub check_federation_value {
    my($field, $value, $expected, $name) = @_;
    local $ENV{'THRUK_TEST_NO_LOG'} = '';
    is(Thruk::NodeControl::Utils::_safe_federation_value($field, $value), $expected, $name);
    if(defined $value && $value ne '' && $expected eq '') {
        isnt($ENV{'THRUK_TEST_NO_LOG'}, '', "$name: warning logged");
    } else {
        is($ENV{'THRUK_TEST_NO_LOG'}, '', "$name: no warning");
    }
}

for my $field (sort keys %cases) {
    for my $case (@{$cases{$field}}) {
        my($value, $expected) = @{$case};
        check_federation_value($field, $value, $expected, "$field: '$value' -> '$expected'");
    }
}
check_federation_value('omd_site', undef, '', 'undef value emptied');
check_federation_value('omd_site', '',    '', 'empty value kept empty');

# regression for the get_server fallback source: omd_site can also come from
# get_remote_thruk_site_name (node-reported federation address), which is
# unquoted and must be rejected by the guard before it reaches a sink
{
    package T073Peer;
    sub new { my($c,%a)=@_; return bless {%a}, $c; }
    sub peer_list { return []; }
    sub peer_list_fallback { return []; }

    package T073DB;
    sub new { my($c,$p)=@_; return bless {p=>$p}, $c; }
    sub get_peer_by_key { return $_[0]->{p}; }

    package T073C;
    sub new { my($c,$db)=@_; return bless {db=>$db}, $c; }
    sub db { return $_[0]->{db}; }
}

my $peer = T073Peer->new(key=>'k', name=>'n',
    peer_config => { options => {} },
    fed_info    => { addr => [ 'http://attacker.example/$(id)/' ] },
);
my $c    = T073C->new(T073DB->new($peer));
my $raw_site = Thruk::Utils::get_remote_thruk_site_name($c, 'k');
like($raw_site, qr/\Q$(\E/, 'fallback source yields an unsanitized site name');
check_federation_value('omd_site', $raw_site, '', 'fallback omd_site rejected by guard');

# the hostname fallback source takes the URL authority, so poison it there
my $peer_host = T073Peer->new(key=>'k2', name=>'n',
    peer_config => { options => {} },
    fed_info    => { addr => [ 'http://bad$(id).example:80/thruk/' ] },
);
my $c_host    = T073C->new(T073DB->new($peer_host));
my($raw_host) = Thruk::Utils::get_remote_thruk_hostname($c_host, 'k2');
like($raw_host, qr/\$\(/, 'fallback source yields an unsafe host name');
check_federation_value('host_name', $raw_host, '', 'fallback host_name rejected by guard');

# shell quoting for command builders and the export prefix
is(Thruk::NodeControl::Utils::_shell_quote("it's"),  "'it'\\''s'", 'single quote escaped');
is(Thruk::NodeControl::Utils::_shell_quote(''),      "''",             'empty value quoted');
is(Thruk::NodeControl::Utils::_shell_quote(undef),   "''",             'undef value quoted');
is(Thruk::NodeControl::Utils::_shell_quote('a b'),   q{'a b'},         'spaces quoted');
is(Thruk::NodeControl::Utils::_shell_quote('a)b'),   q{'a)b'},         'parentheses quoted');

my($rc) = Thruk::NodeControl::Utils::_convert_ansible_script_result(0, { rc => '', stdout => '', stderr => 'shell error' });
is($rc, -1, 'a missing job exit code counts as a failure');

done_testing();
