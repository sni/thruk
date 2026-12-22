use warnings;
use strict;
use Test::More;

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

use_ok 'Thruk::Utils::CLI';
use_ok 'Thruk::Utils::CLI::Url';

my $c = TestUtils::ctx_request('/');
local $ENV{'THRUK_VERBOSE'} = 0;

my @calls;
{
    no warnings qw/redefine once/;
    *Thruk::Utils::CLI::request_url = sub { push @calls, $_[1]; return(200, { result => 'canary', headers => {} }); };
}

my @absolute = ('http://127.0.0.1:1/x', 'https://example.invalid/', 'HTTP://example.invalid/', ' http://example.invalid/',
                'http://169.254.169.254/latest/meta-data/', 'ftp://example.invalid/', 'file:///etc/passwd');

for my $origin ('CLI', 'FCGI', '', undef, 'other') {
    local $ENV{'THRUK_CLI_SRC'} = $origin;
    my $name = $origin // 'unset';
    for my $url (@absolute) {
        @calls = ();
        my $res = Thruk::Utils::CLI::Url::cmd($c, 'url', [$url]);
        if($origin && $origin eq 'CLI') {
            is_deeply(\@calls, [$url], "$name: '$url' fetched from the local command line");
        } else {
            is_deeply(\@calls, [], "$name: '$url' not fetched");
            is($res->{'rc'}, 1, "$name: '$url' rejected");
            like($res->{'output'}, qr/only\ allowed\ from\ the\ local\ command\ line/mx, "$name: '$url' reports origin restriction");
        }
    }

    # a relative url with a second line which request_url() would read as absolute (m/^https?:/mx)
    @calls = ();
    my $nl = Thruk::Utils::CLI::Url::cmd($c, 'url', ["/thruk/r/thruk/whoami\nhttp://127.0.0.1:1/z"]);
    if(!$origin || $origin ne 'CLI') {
        is_deeply(\@calls, [], "$name: url with an absolute second line not fetched");
        is($nl->{'rc'}, 1, "$name: url with an absolute second line rejected");
    }

    # all-inclusive (-i) makes the server fetch the resources referenced by a relative page
    for my $flag ('-i', '--all-inclusive') {
        @calls = ();
        my $res = Thruk::Utils::CLI::Url::cmd($c, 'url', [$flag, '/thruk/r/thruk/whoami']);
        if(!$origin || $origin ne 'CLI') {
            is_deeply(\@calls, [], "$name: $flag not run");
            is($res->{'rc'}, 1, "$name: $flag rejected");
            like($res->{'output'}, qr/all-inclusive\ is\ only\ allowed\ from\ the\ local\ command\ line/mx, "$name: $flag reports origin restriction");
        } else {
            unlike($res->{'output'} // '', qr/only\ allowed\ from\ the\ local\ command\ line/mx, "$name: $flag not refused by origin");
        }
    }

    # an absolute url hidden behind a relative one in a multi url request is refused as well
    @calls = ();
    my $res = Thruk::Utils::CLI::Url::cmd($c, 'url', ['/thruk/r/thruk/whoami', 'http://127.0.0.1:1/y']);
    if(!$origin || $origin ne 'CLI') {
        ok(!(grep { $_ =~ m/^http/mx } @calls), "$name: absolute url in a multi url request not fetched");
    }

    # relative thruk urls keep working for every caller
    for my $url ('/thruk/r/hosts', 'status.cgi?host=all') {
        @calls = ();
        Thruk::Utils::CLI::Url::cmd($c, 'url', [$url]);
        is(scalar @calls, 1, "$name: relative url '$url' still requested");
        unlike($calls[0] // '', qr/^\s*[a-z][a-z0-9+.\-]*:/mxi, "$name: relative url '$url' stays relative");
    }
}

done_testing();
