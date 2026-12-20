use warnings;
use strict;
use HTTP::Response ();
use Test::More;

use Thruk::Request ();

use_ok('Thruk::Utils');
use_ok('Thruk::Context');
use_ok('Thruk::Controller::proxy');

my $req = Thruk::Request->new({ REQUEST_METHOD => 'GET', SERVER_NAME => 'localhost', 'psgi.url_scheme' => 'http' });
my $c   = bless { req => $req, env => $req->env, config => { http_backend_reverse_proxy_sandbox => 1 }, stash => { url_prefix => '/thruk/' } }, 'Thruk::Context';

############################################################
# content of a remote site must stay out of our own origin
subtest 'proxy urls are sandboxed' => sub {
    my $flags = Thruk::Utils::proxy_sandbox($c);
    like($flags, qr/\ballow-scripts\b/, 'sandbox allows scripts');
    unlike($flags, qr/allow-same-origin|allow-top-navigation/, 'sandbox keeps pages out of our origin');
    is(Thruk::Utils::proxy_sandbox($c, '/thruk/cgi-bin/proxy.cgi/peer1/grafana/dashboard-solo/script/histou.js?host=a'), $flags, 'proxy url gets sandbox flags');
    is(Thruk::Utils::proxy_sandbox($c, '/grafana/dashboard-solo/script/histou.js?host=a'), '', 'local url is not sandboxed');
    local $c->config->{'http_backend_reverse_proxy_sandbox'} = 0;
    is(Thruk::Utils::proxy_sandbox($c), '', 'sandbox can be disabled');
    is(Thruk::Utils::proxy_sandbox($c, '/thruk/cgi-bin/proxy.cgi/peer1/grafana/'), '', 'sandbox can be disabled for proxy urls');
};

subtest 'proxy responses and graph frames use the sandbox' => sub {
    my $flags = Thruk::Utils::proxy_sandbox($c);
    my $page  = HTTP::Response->new(200, 'OK', ['Content-Type' => 'text/html', 'Content-Security-Policy' => "default-src 'self'"], '<script>1</script>');
    no warnings qw/redefine once/;
    local *Thruk::Controller::proxy::proxy_request = sub { return $page->clone(); };
    local $c->{'user'}   = { username => 'test' };
    local $c->{'res'}    = $req->new_response(200);
    local $c->{'config'} = { %{$c->config}, http_backend_reverse_proxy => 1 };
    Thruk::Controller::proxy::index($c, '/thruk/cgi-bin/proxy.cgi/peer1/grafana/index.html');
    is_deeply([$c->res->headers->header('Content-Security-Policy')], ["default-src 'self'", 'sandbox '.$flags], 'proxied page is sandboxed');
    $c->{'res'} = $req->new_response(200);
    $c->config->{'http_backend_reverse_proxy_sandbox'} = 0;
    Thruk::Controller::proxy::index($c, '/thruk/cgi-bin/proxy.cgi/peer1/grafana/index.html');
    is_deeply([$c->res->headers->header('Content-Security-Policy')], ["default-src 'self'"], 'proxied page is not sandboxed if disabled');

    for my $file (qw/_histou_graph.tt _pnp_graph.tt/) {
        my $tt = do { local $/; open(my $fh, '<', 'templates/'.$file) or die; <$fh> };
        my @frames = $tt =~ m/(<iframe\s[^>]*>)/gmx;
        is(scalar @frames, 1, $file.' has one graph frame');
        like($frames[0], qr/\[%\sIF\s\w+_sandbox\s%\]\ssandbox="\[%\s\w+_sandbox\s\|\shtml\s%\]"\[%\sEND\s%\]/mx, $file.' graph frame uses the sandbox');
        unlike($tt, qr/\beval\(/mx, $file.' does not eval data from the graph source');
    }
};

############################################################
# no cookie of a remote site may apply outside of the proxy url
subtest 'cookies stay below the proxy url' => sub {
    my $prefix  = '/thruk/cgi-bin/proxy.cgi/peer1';
    my %cookies = (
        'thruk_auth=x; path=/thruk/'                        => 'thruk_auth=x; path='.$prefix.'/thruk/',
        'thruk_auth=x; Path=/thruk/'                        => 'thruk_auth=x; path='.$prefix.'/thruk/',
        'thruk_auth=x; path=/a; Path = /thruk/; HttpOnly'   => 'thruk_auth=x; HttpOnly; path='.$prefix.'/thruk/',
        'one=1; path=/; Domain=example.com; Secure'         => 'one=1; Secure; path='.$prefix.'/',
        'two=2; HttpOnly'                                   => 'two=2; HttpOnly',
        'three=3; Path=relative'                            => 'three=3',
    );
    my $res = HTTP::Response->new(200);
    for my $cookie (sort keys %cookies) {
        $res->push_header('Set-Cookie', $cookie);
    }
    Thruk::Controller::proxy::_cleanup_response($c, { key => 'peer1' }, '/grafana/index.html', $res);
    is_deeply([$res->header('Set-Cookie')], [map { $cookies{$_} } sort keys %cookies], 'each cookie is rewritten separately');
};

done_testing();
