use warnings;
use strict;
use Test::More;

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}
undef $ENV{'THRUK_MODE'}; # do not die on backend errors

use Thruk::Controller::status ();

my $c = TestUtils::get_c();
local $Thruk::Globals::c = $c;
local $c->config->{'show_custom_vars'}     = ['_PUBLIC'];
local $c->config->{'expose_custom_vars'}   = [];
local $c->config->{'show_full_commandline'} = 0;

no warnings 'redefine';
no warnings 'once';
local *Thruk::Context::check_user_roles = sub { return 0; }; # non-admin
local *Thruk::Backend::Manager::get_hosts = sub {
    return [{
        name                       => 'web01',
        address                    => '10.0.0.10',
        peer_key                   => 'p1',
        check_command              => 'check_http!-a admin:secret3F_pass!-u /health',
        custom_variable_names      => ['SECRET', 'PUBLIC'],
        custom_variable_values     => ['top_secret_token', 'visible_val'],
    }];
};
local *Thruk::Backend::Manager::get_services = sub {
    return [{
        host_name                      => 'web01',
        description                    => 'HTTP',
        peer_key                       => 'p1',
        check_command                  => 'check_nrpe!-a dbpass=hunter2',
        custom_variable_names          => ['SVCSECRET', 'PUBLIC'],
        custom_variable_values         => ['svc_secret_99', 'svc_public_1'],
        host_custom_variable_names     => ['SECRET'],
        host_custom_variable_values    => ['top_secret_token'],
    }];
};
local *Thruk::Backend::Manager::get_peer_by_key = sub {
    return { key => 'p1', name => 'site1', enabled => 1, addr => 'https://apiuser:supers@backend.internal/thruk/cgi-bin/remote.cgi' };
};

# host macro expansion must not leak hidden custom vars, command args, or backend credentials
$c->req->parameters({ host => 'web01', data => '$_HOSTPUBLIC$|$_HOSTSECRET$|$HOSTCHECKCOMMAND$|$HOSTBACKENDADDRESS$' });
my($rc, $res) = Thruk::Controller::status::_replacemacros($c);
like($res, qr/visible_val/, 'exposed host custom var is still expanded');
unlike($res, qr/top_secret_token/mx, 'hidden host custom var is not leaked');
unlike($res, qr/secret3F_pass/mx, 'host check_command arguments are stripped');
unlike($res, qr/apiuser:supers/mx, 'backend URI credentials are stripped from HOSTBACKENDADDRESS');

# service macro expansion must not leak hidden service/host custom vars, command args, or backend credentials
$c->req->parameters({ host => 'web01', service => 'HTTP', data => '$_SERVICEPUBLIC$|$_SERVICESVCSECRET$|$_HOSTSECRET$|$SERVICECHECKCOMMAND$|$SERVICEBACKENDADDRESS$' });
($rc, $res) = Thruk::Controller::status::_replacemacros($c);
like($res, qr/svc_public_1/, 'exposed service custom var is still expanded');
unlike($res, qr/svc_secret_99/mx, 'hidden service custom var is not leaked');
unlike($res, qr/top_secret_token/mx, 'hidden host custom var is not leaked via service');
unlike($res, qr/hunter2/mx, 'service check_command arguments are stripped');
unlike($res, qr/apiuser:supers/mx, 'backend URI credentials are stripped from SERVICEBACKENDADDRESS');

# dataJson uses the same restrictions
$c->req->parameters({ host => 'web01', dataJson => '{"url": "$_HOSTSECRET$"}' });
($rc, $res) = Thruk::Controller::status::_replacemacros($c);
is(ref $res, 'HASH', 'dataJson returns a hash');
unlike($res->{'url'}, qr/top_secret_token/mx, 'dataJson expansion does not leak hidden custom var');

# forward=1 expands the target and redirects, but only with a valid CSRF token
no warnings 'redefine';
my $forward = sub {
    my($url, $csrf) = @_;
    local *Thruk::Utils::check_csrf = sub { return $csrf ? 1 : 0; };
    local *Thruk::Controller::status::_replacemacros = sub { return(0, $url); };
    $c->req->parameters({ replacemacros => 1, forward => 1, host => 'web01', data => $url });
    Thruk::Controller::status::index($c);
};

$forward->('https://site1.example/x', 0);
is($c->stash->{'last_redirect_to'}, undef, 'forward without CSRF token does not redirect');

$forward->('https://site1.example/x', 1);
is($c->stash->{'last_redirect_to'}, 'https://site1.example/x', 'forward to absolute https target');

$forward->('/thruk/cgi-bin/status.cgi?host=web01', 1);
is($c->stash->{'last_redirect_to'}, '/thruk/cgi-bin/status.cgi?host=web01', 'forward to local path');

# crafted redirect targets must be rejected
$forward->('javascript:alert(1)', 1);
is($c->stash->{'last_redirect_to'}, '/thruk/cgi-bin/status.cgi?host=web01', 'javascript target does not redirect');
is($c->res->code, 400, 'javascript target returns 400');

$forward->('data:text/html,<script>alert(1)</script>', 1);
is($c->stash->{'last_redirect_to'}, '/thruk/cgi-bin/status.cgi?host=web01', 'data target does not redirect');
is($c->res->code, 400, 'data target returns 400');
done_testing();
