use warnings;
use strict;
use Cpanel::JSON::XS qw/decode_json/;
use Test::More;

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

my $test = {
    cmd  => q|/usr/bin/env thruk r -d '{"username":"testuser2","roles":["authorized_for_read_only","authorized_for_all_hosts","authorized_for_all_services"]}' /thruk/api_keys|,
    like => ['/private_key/'],
};
TestUtils::test_command($test) or BAIL_OUT('could not create read-only key');
my $key = decode_json($test->{'stdout'});

{
    local $ENV{'THRUK_TEST_AUTH_KEY'} = $key->{'private_key'};
    local $ENV{'THRUK_TEST_AUTH_USER'};
    my $base = 'http://localhost/demo/thruk/r';

    TestUtils::test_page(
        url  => $base.'/thruk/whoami',
        like => ['testuser2', 'authorized_for_read_only'],
    );
    TestUtils::test_page(
        url    => $base.'/hosts',
        post   => { columns => 'name', name => 'localhost' },
        like   => ['localhost'],
        unlike => ['UPPERCASE'],
    );
    TestUtils::test_page(
        url  => $base.'/thruk/api_keys',
        like => [$key->{'hashed_key'}],
    );
    TestUtils::test_page(
        url    => $base.'/thruk/api_keys',
        post   => {},
        like   => [$key->{'hashed_key'}],
        unlike => ['successfully created api key'],
    );
    TestUtils::test_page(
        url    => $base.'/thruk/api_keys/'.$key->{'hashed_key'},
        post   => {},
        like   => [$key->{'hashed_key'}],
        unlike => ['successfully'],
    );
    TestUtils::test_page(
        url    => $base.'/hosts/localhost/cmd/schedule_forced_host_check',
        post   => {},
        code   => 400,
        like   => ['only GET requests allowed'],
        unlike => ['successfully'],
    );
    TestUtils::test_page(
        url    => $base.'/thruk/api_keys/'.$key->{'hashed_key'},
        method => 'DELETE',
        code   => 400,
        like   => ['only GET requests allowed'],
    );
}

unlink($key->{'file'});
unlink($key->{'file'}.'.stats');
done_testing();
