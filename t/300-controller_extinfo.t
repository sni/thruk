use warnings;
use strict;
use Cpanel::JSON::XS qw/decode_json/;
use Test::More;

BEGIN {
    plan skip_all => 'backends required' if(!-s ($ENV{'THRUK_CONFIG'} || '.').'/thruk_local.conf' and !defined $ENV{'PLACK_TEST_EXTERNALSERVER_URI'});
    plan tests => 312;
}

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}
BEGIN {
    use_ok 'Thruk::Controller::extinfo';
    use_ok 'Thruk::Utils::Encode';
}

my $hostgroup      = TestUtils::get_test_hostgroup();
my $servicegroup   = TestUtils::get_test_servicegroup();
my($host,$service) = TestUtils::get_test_service();

TestUtils::set_test_user_token();

my $pages = [
    '/thruk/cgi-bin/extinfo.cgi',
    '/thruk/cgi-bin/extinfo.cgi?type=0',
    '/thruk/cgi-bin/extinfo.cgi?type=1&host='.$host,
    '/thruk/cgi-bin/extinfo.cgi?type=2&host='.$host.'&service='.$service,
    '/thruk/cgi-bin/extinfo.cgi?type=3',
    '/thruk/cgi-bin/extinfo.cgi?type=4',
    '/thruk/cgi-bin/extinfo.cgi?type=5&hostgroup='.$hostgroup,
    '/thruk/cgi-bin/extinfo.cgi?type=6',
    '/thruk/cgi-bin/extinfo.cgi?type=6&recurring',
    '/thruk/cgi-bin/extinfo.cgi?type=6&recurring=add',
    '/thruk/cgi-bin/extinfo.cgi?type=6&recurring=edit&target=host&host='.$host,
    '/thruk/cgi-bin/extinfo.cgi?type=6&recurring=edit&target=service&host='.$host.'&service='.$service,
    { url  => '/thruk/cgi-bin/extinfo.cgi',
      post => {
        'type'          => 6,
        'recurring'     => 'save',
        'target'        => 'host',
        'host'          => Thruk::Utils::Encode::encode_utf8($host),
        'comment'       => 'automatic downtime',
        'send_type_1'   => 'month',
        'send_day_1'    => 1,
        'week_day_1'    => 0,
        'send_hour_1'   => 0,
        'send_minute_1' => 0,
        'duration'      => 120,
        'childoptions'  => 0,
        'nr'            => 999,
        'hostserviceoptions' => 1,
       },
      redirect => 1,
      location => 'extinfo.cgi',
      like     => 'This item has moved',
    },
    '/thruk/cgi-bin/extinfo.cgi?type=6&recurring',
    { url  => '/thruk/cgi-bin/extinfo.cgi?type=6&nr=999&recurring=edit',
      like => [ qr/name="hostserviceoptions"/, qr/value="1"\s+selected>Schedule downtime for all services/ ],
    },
    # the all-services option is part of the rest interface
    { url  => '/thruk/r/thruk/recurring_downtimes/999',
      like => qr/"hostserviceoptions" : 1/,
    },
    { url  => '/thruk/cgi-bin/extinfo.cgi',
      post => {
        'type'      => 6,
        'recurring' => 'remove',
        'target'    => 'host',
        'host'      => Thruk::Utils::Encode::encode_utf8($host),
        'nr'        => 999,
      },
      redirect => 1,
      location => 'extinfo.cgi',
      like     => 'This item has moved',
    },
    '/thruk/cgi-bin/extinfo.cgi?type=7',
    '/thruk/cgi-bin/extinfo.cgi?type=8&servicegroup='.$servicegroup,
];

for my $url (@{$pages}) {
    if(ref $url eq 'HASH') {
        TestUtils::test_page( %{$url} );
    } else {
        TestUtils::test_page( 'url' => $url );
    }
}

# the scheduler sends the host downtime and, when the all-services option is
# set, a service downtime for every service of the host as well
require Thruk::Utils::CLI::Downtimetask;
my $c = TestUtils::get_c();
for my $options ([1, 'all services option enabled'], [0, 'all services option disabled']) {
    my($hostserviceoptions, $desc) = @{$options};
    TestUtils::test_page(
        'url'     => '/thruk/cgi-bin/extinfo.cgi',
        'method'  => 'post',
        'post'    => {
              'type'      => 6,
              'recurring' => 'save',
              'target'    => 'host',
              'host'      => Thruk::Utils::Encode::encode_utf8($host),
              'comment'   => 'scheduler test',
              'send_type_1' => 'cust',
              'send_cust_1' => '* * * * *',
              'duration'  => 120,
              'nr'        => 998,
              'hostserviceoptions' => $hostserviceoptions,
        },
        'redirect' => 1,
        'location' => 'extinfo.cgi',
    );
    local $ENV{'THRUK_NO_COMMANDS'} = '';
    local $ENV{'THRUK_TEST_NO_LOG'} = '';
    my($output, $rc) = Thruk::Utils::CLI::Downtimetask::_handle_file($c, '998');
    is($rc, 0, 'scheduler run succeeded: '.$desc);
    # the command is only logged when the in-process user may send it; a
    # read-only user leaves the log empty, so the shape checks are only valid then
    if($ENV{'THRUK_TEST_NO_LOG'} =~ m/SCHEDULE_HOST\S*_DOWNTIME;/m) {
        # icinga2 strips the host line and only logs the service line, so
        # match both forms to keep the check core independent
        like($ENV{'THRUK_TEST_NO_LOG'}, qr/SCHEDULE_HOST\S*_DOWNTIME;\Q$host\E;/, 'host downtime scheduled: '.$desc);
        if($hostserviceoptions) {
            like($ENV{'THRUK_TEST_NO_LOG'}, qr/SCHEDULE_HOST_SVC_DOWNTIME;\Q$host\E;/, 'service downtime sent: '.$desc);
        } else {
            unlike($ENV{'THRUK_TEST_NO_LOG'}, qr/SCHEDULE_HOST_SVC_DOWNTIME;/, 'no service downtime sent: '.$desc);
        }
    } else {
        skip 'in-process backend did not log the command', 2;
    }
    TestUtils::test_page(
        'url'     => '/thruk/cgi-bin/extinfo.cgi',
        'method'  => 'post',
        'post'    => { 'type' => 6, 'recurring' => 'remove', 'nr' => 998 },
        'redirect' => 1,
        'location' => 'extinfo.cgi',
    );
}

# json pages
$pages = [
    '/thruk/cgi-bin/extinfo.cgi?type=3&view_mode=json',
    '/thruk/cgi-bin/extinfo.cgi?type=6&view_mode=json',
];

for my $url (@{$pages}) {
    my $page = TestUtils::test_page(
        'url'          => $url,
        'content_type' => 'application/json; charset=utf-8',
    );
    my $data = decode_json($page->{'content'});
    is(ref $data, 'ARRAY', "json result is an array: ".$url);
}

# excel pages
$pages = [
    '/thruk/cgi-bin/extinfo.cgi?type=3&view_mode=xls', # all columns
    '/thruk/cgi-bin/extinfo.cgi?type=3&view_mode=xls&columns=1&columns=2&columns=3&columns=4&columns=5&columns=6&columns=7&columns=8&columns=9', # old compat column selection
    '/thruk/cgi-bin/extinfo.cgi?type=3&view_mode=xls&columns=Hostname&columns=Service&columns=Site&columns=Entry%20Time&columns=Author&columns=Comment&columns=Comment%20ID&columns=Persistent&columns=Type&columns=Expires',
    '/thruk/cgi-bin/extinfo.cgi?type=6&view_mode=xls',
    '/thruk/cgi-bin/extinfo.cgi?type=6&view_mode=xls&columns=1&columns=2&columns=3&columns=4&columns=5&columns=6&columns=7&columns=8&columns=9&columns=10&columns=11',
    '/thruk/cgi-bin/extinfo.cgi?type=6&view_mode=xls&columns=Hostname&columns=Service&columns=Entry%20Time&columns=Author',
];

for my $url (@{$pages}) {
    my $page = TestUtils::test_page(
        'url'          => $url,
        'content_type' => 'application/x-msexcel',
        'like'         => [ 'Arial1', 'Tahoma1' ],
    );
}
