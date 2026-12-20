use warnings;
use strict;
use Test::More;

BEGIN {
    eval "use Test::Cmd";
    plan skip_all => 'Test::Cmd required' if $@;
    plan skip_all => 'backends required' if(!-s 'thruk_local.conf' and !defined $ENV{'PLACK_TEST_EXTERNALSERVER_URI'});
    plan tests => 146;

    use lib('t');
    require TestUtils;
    import TestUtils;

    use_ok 'Thruk::Controller::login';
    use_ok 'Thruk::Controller::restricted';
}

SKIP: {
    skip "check does not work with cookie auth already enabled", 7 if $ENV{'THRUK_TEST_AUTH'};
    TestUtils::test_page(url => '/thruk/cgi-bin/restricted.cgi', like => ['OK:']);
}

my $pages = [
    { url => '/thruk/cgi-bin/login.cgi',      like => ['Thruk Monitoring WebUI', 'loginuser' ], code => 401 },
    { url => '/thruk/cgi-bin/login.cgi?logout/thruk/cgi-bin/tac.cgi', 'redirect' => 1, location => 'tac.cgi', like => 'This item has moved' },
    { url => '/thruk/cgi-bin/login.cgi?logout/thruk/cgi-bin/tac.cgi&test=blah', 'redirect' => 1, location => 'tac.cgi\?test=blah', like => 'This item has moved' },
    { url => '/thruk/cgi-bin/login.cgi?logout/thruk/cgi-bin/tac.cgi&test=blah&test2=blub', 'redirect' => 1, location => 'tac.cgi\?test=blah&test2=blub', like => 'This item has moved' },
    { url => '/thruk/cgi-bin/login.cgi?setsession&referer=%252F%252Fattacker.invalid%252Fthruk%252F', redirect => 1, location => '^/(?!/)(?:[^/]+/)*thruk/$' },
    { url => '/thruk/cgi-bin/login.cgi?setsession&%2F%2Fattacker.invalid/thruk/', redirect => 1, location => '^/(?!/)(?:[^/]+/)*thruk/$' },
    { url => '/thruk/cgi-bin/login.cgi?setsession&referer=%2Fthruk%2Fcgi-bin%2Ftac.cgi', redirect => 1, location => '^/(?!/)(?:[^/]+/)*thruk/cgi-bin/tac\.cgi$' },
];

for my $url (@{$pages}) {
    my $test = TestUtils::make_test_hash($url);
    TestUtils::test_page(%{$test});
}

TestUtils::test_command({
    cmd   => './script/thruk_auth',
    stdin => '/thruk/',
    like => ['/^\/redirect\/thruk\/cgi\-bin\/login\.cgi$/'],
});

TestUtils::test_command({
    cmd   => './script/thruk_auth',
    stdin => '///____/thruk/cgi-bin/tac.cgi',
    like => ['/^\/redirect\/thruk\/cgi\-bin\/login\.cgi\?nocookie&thruk\/cgi\-bin\/tac\.cgi$/'],
});

TestUtils::test_command({
    cmd   => './script/thruk_auth',
    stdin => '///____/thruk/cgi-bin/tac.cgi%3ftest=blah',
    like => ['/^\/redirect\/thruk\/cgi\-bin\/login\.cgi\?nocookie&thruk\/cgi\-bin\/tac\.cgi&test=blah$/'],
});

TestUtils::test_command({
    cmd   => './script/thruk_auth',
    stdin => '///____/thruk/cgi-bin/tac.cgi?test=blah',
    like => ['/^\/redirect\/thruk\/cgi\-bin\/login\.cgi\?nocookie&thruk\/cgi\-bin\/tac\.cgi&test=blah$/'],
});

TestUtils::test_command({
    cmd   => './script/thruk_auth',
    stdin => '/auth:/127.0.0.1~~~~~~/____/thruk/themes/x.css/____/a=b',
    like => ['/^\/pass\/thruk\/themes\/x\.css\?a=b$/'],
});

# separators in the cookie or in a request header must not change path or address
for my $line (
    '/auth:/127.0.0.1~~x/____/thruk/themes/../../secret.key/____/~~~~/____/thruk//____/',
    '/auth:/127.0.0.1~~x/____/thruk/themes/x.css/____/~~~~/____/thruk//____/',
    '/auth:thruk_auth=x//____/thruk/themes/x.css/____//127.0.0.1~~~~~~/____/thruk//____/',
    '/auth:thruk_auth=x/10.0.0.1~~~~~~x/127.0.0.1~~~~~~/____/thruk/themes/x.css/____/',
    '/auth:thruk_auth=x/10.0.0.1/127.0.0.1~~~~~~/____/thruk/themes/x.css/____/',
    '/auth:/127.0.0.1~~~~~~/____/thruk/themes/../../secret.key/____/',
) {
    TestUtils::test_command({
        cmd   => './script/thruk_auth',
        stdin => $line,
        like => ['/^\/redirect\/thruk\/cgi\-bin\/login\.cgi$/'],
    });
}

# a role limited session or api key must not end up as REMOTE_USER for thruk urls
SKIP: {
    skip "internal test only", 24 if defined $ENV{'PLACK_TEST_EXTERNALSERVER_URI'};
    require Thruk::Utils::APIKeys;
    require Thruk::Utils::CookieAuth;
    my $c = TestUtils::get_c();
    for my $test (
        [undef,                        'thruk/cgi-bin/tac.cgi', '/^\/loginok\/test\/thruk\/cgi\-bin\/tac\.cgi$/'],
        [['authorized_for_read_only'], 'thruk/cgi-bin/tac.cgi', '/^\/pass\/thruk\/cgi\-bin\/tac\.cgi$/'],
        [['authorized_for_read_only'], 'pnp4nagios/index.php',  '/^\/loginok\/test\/pnp4nagios\/index\.php$/'],
    ) {
        my($roles, $path, $like) = @{$test};
        my $session = Thruk::Utils::CookieAuth::store_session($c->config, undef, { hash => 'none', username => 'test', roles => $roles });
        TestUtils::test_command({
            cmd   => './script/thruk_auth',
            stdin => '/auth:thruk_auth='.$session->{'private_key'}.'/127.0.0.1~~~~~~/____/'.$path,
            like  => [$like],
        });
        unlink($session->{'file'});

        my($privatekey, undef, $file) = Thruk::Utils::APIKeys::create_key($c, 'test', 'thruk_auth test', $roles);
        TestUtils::test_command({
            cmd   => './script/thruk_auth',
            stdin => '/auth:/127.0.0.1~~~~'.$privatekey.'~~/____/'.$path,
            like  => [$like],
        });
        unlink($file, $file.'.stats');
    }
}
