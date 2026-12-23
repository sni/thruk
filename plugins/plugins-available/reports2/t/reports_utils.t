use warnings;
use strict;
use Test::More;

BEGIN {
    plan skip_all => 'internal test only' if defined $ENV{'PLACK_TEST_EXTERNALSERVER_URI'};
    plan tests => 102;
}

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

use_ok('Thruk::Authentication::User');
use_ok('Thruk::Utils::IO');
use_ok('Thruk::Utils::Reports');
use_ok("Thruk::Utils::Reports::Render");
TestUtils::get_c();

###########################################################
# _replace_link
my($baseurl,$a,$b,$url,$d,$e) = ('http://test.local/thruk/cgi-bin/', '', '',  '', '', '');

$url = '#';
is(Thruk::Utils::Reports::Render::_replace_link($baseurl,$a,$b,$url,$d,$e), "#", "_replace_link($url)");

$url = 'avail.cgi';
is(Thruk::Utils::Reports::Render::_replace_link($baseurl,$a,$b,$url,$d,$e), "http://test.local/thruk/cgi-bin/avail.cgi", "_replace_link($url)");

$url = '/index.html';
is(Thruk::Utils::Reports::Render::_replace_link($baseurl,$a,$b,$url,$d,$e), "http://test.local/index.html", "_replace_link($url)");


###########################################################
# page_splice
my $data  = [0..33];
my $paged = Thruk::Utils::Reports::Render::page_splice($data, 7, 3);
is(scalar @{$paged}, 3, "page_splice() pages size");
is(scalar @{$paged->[0]}, 7, "page_splice() slice size");

$paged = Thruk::Utils::Reports::Render::page_splice($data, 7, 20);
is(scalar @{$paged}, 5, "page_splice() pages size");
is(scalar @{$paged->[0]}, 7, "page_splice() slice size");
is(scalar @{$paged->[4]}, 6, "page_splice() slice size");

###########################################################
# _absolutize_url
my $urls = [
    [ 'http://test.com',                'test.html',            'http://test.com/test.html' ],
    [ 'http://test.com/',               'test.html',            'http://test.com/test.html' ],
    [ '',                               '/thruk/test.html',     '/thruk/test.html' ],
    [ 'http://test.com/blah/',          '../test.html',         'http://test.com/test.html' ],
    [ 'http://test.com/blah/',          '/test.html',           'http://test.com/test.html' ],
    [ 'http://test.com/css/style.css',  '../images/test.png',   'http://test.com/images/test.png' ],
    [ 'http://test.com/css/style.css',  '/test.png',            'http://test.com/test.png' ],
    [ 'http://test.com',                'http://test2.com/',    'http://test2.com/' ],
];
for my $url (@{$urls}) {
    is(Thruk::Utils::Reports::Render::_absolutize_url($url->[0], $url->[1]), $url->[2], '_absolutize_url('.($url->[0]||'').', '.$url->[1].') -> '.$url->[2]);
}

###########################################################
# check_report_url
{
    my $c = TestUtils::get_c();
    local $c->{config}->{omd_local_site_url}     = 'http://127.0.0.1:8388/omd';
    local $c->{config}->{report_allow_url_hosts} = ['example.com'];
    my($hostname, $fqdn) = Thruk::Utils::IO::get_host_names();
    ok($fqdn, "get_host_names() returned a fqdn: $fqdn");
    ok($hostname, "get_host_names() returned a hostname: $hostname");

    # allowed urls
    for my $url (
        '/thruk/cgi-bin/status.cgi',            # relative thruk url
        'status.cgi?style=hostdetail',          # relative cgi url
        'http://127.0.0.1:8388/omd/status.cgi', # omd_local_site_url host
        "http://$hostname/status.cgi",          # machines own hostname
        "http://$fqdn/status.cgi",              # machines own fqdn
        'http://example.com/status.cgi',        # in report_allow_url_hosts
        'http://sub.example.com/status.cgi',    # subdomain of allowed host
    ) {
        ok(defined eval { Thruk::Utils::Reports::Render::check_report_url($c, $url); 1 }, "check_report_url('$url') allowed");
    }

    # report_save() validates the url of report_from_url reports
    local $c->{config}->{report_allow_url_hosts} = ['example.com'];
    my %base = (
        'name'     => 'test url report',
        'template' => 'report_from_url.tt',
        'params'   => {},
    );
    $base{'params'}{'url'} = 'http://evil.com/status.cgi';
    is(Thruk::Utils::Reports::report_save($c, 'new', \%base), undef, 'report_save() rejects disallowed url');
    like($c->stash->{'thruk_message_raw'}, qr/not allowed/, 'report_save() sets error message for disallowed url');
    $base{'params'}{'url'} = 'http://example.com/status.cgi';
    my $saved = Thruk::Utils::Reports::report_save($c, 'new', \%base);
    ok($saved, 'report_save() accepts allowed url');
    unlink($c->{config}->{var_path}.'/reports/'.$saved->{nr}.'.rpt') if ref($saved) && $saved->{nr};

    # disallowed urls (ssrf targets)
    for my $url (
        'http://127.0.0.1:8080/internal-secret',  # omd host, wrong port
        'http://localhost/internal-secret',
        'http://0.0.0.0/',
        'http://10.0.0.1/',
        'http://172.16.0.1/',
        'http://192.168.1.1/',
        'http://169.254.169.254/latest/meta-data/',
        'http://100.64.0.1/',
        'http://[::1]/',
        'http://[fd12::1]/',
        'http://[fe80::1]/',
        'http://[2001:db8::1]/',
        'http://'.$fqdn.'.local.evil.com/',     # fqdn lookalike suffix
        'http://evil.com/',                     # not in allowlist
        'http://example.evil.com/',             # lookalike suffix
        'ftp://example.com/',                   # unsupported scheme
        'http://example.com:x@127.0.0.1/',      # allowed host used as user name
        'http://[example.com]@127.0.0.1/',
        'http://127.0.0.1:8388@evil.com/',      # omd host and port used as credentials
        "http://127.0.0.1/\nhttp://[example.com]/", # allowed host only in the second line
        'http://127.0.0.1%3a.example.com/',     # escaped character in the host
        'http://127.0.0.1\\.example.com/',      # browsers read a backslash as path separator
        'http:/127.0.0.1/',                     # single slash, no host
    ) {
        my $err;
        eval { Thruk::Utils::Reports::Render::check_report_url($c, $url) };
        chomp($err = $@);
        ok($err, "check_report_url('$url') rejected: $err");
    }
}

###########################################################
# _append_url_options
{
    my $c = TestUtils::get_c();
    $c->stash->{'param'} = {};
    is(Thruk::Utils::Reports::Render::_append_url_options($c, '/thruk/cgi-bin/status.cgi'),
        '/thruk/cgi-bin/status.cgi', '_append_url_options() without params leaves url unchanged');
    $c->stash->{'param'}->{'theme'}   = 'Dark';
    $c->stash->{'param'}->{'minimal'} = 'yes';
    $c->stash->{'param'}->{'nav'}     = 'no';
    is(Thruk::Utils::Reports::Render::_append_url_options($c, '/thruk/cgi-bin/status.cgi'),
        '/thruk/cgi-bin/status.cgi&theme=Dark&minimal=1&nav=0', '_append_url_options() appends theme, minimal and nav');
    $c->stash->{'param'}->{'nav'} = 'yes';
    is(Thruk::Utils::Reports::Render::_append_url_options($c, '/thruk/cgi-bin/status.cgi'),
        '/thruk/cgi-bin/status.cgi&theme=Dark&minimal=1&nav=1', '_append_url_options() nav=yes');
    delete $c->stash->{'param'}->{'minimal'};
    $c->stash->{'param'}->{'nav'} = 'Yes';
    is(Thruk::Utils::Reports::Render::_append_url_options($c, '/thruk/cgi-bin/status.cgi'),
        '/thruk/cgi-bin/status.cgi&theme=Dark&nav=1', '_append_url_options() nav case-insensitive');
    $c->stash->{'param'}->{'minimal'} = 'no';
    $c->stash->{'param'}->{'nav'}     = 'no';
    is(Thruk::Utils::Reports::Render::_append_url_options($c, '/thruk/cgi-bin/status.cgi'),
        '/thruk/cgi-bin/status.cgi&theme=Dark&nav=0', '_append_url_options() minimal=no not appended');
    # absolute urls get the options too (direct pdf path, #1464)
    $c->stash->{'param'}->{'minimal'} = 'yes';
    is(Thruk::Utils::Reports::Render::_append_url_options($c, 'https://test.local/thruk/cgi-bin/status.cgi'),
        'https://test.local/thruk/cgi-bin/status.cgi&theme=Dark&minimal=1&nav=0', '_append_url_options() appends to absolute urls');
    $c->stash->{'param'} = {};
}

###########################################################
# a report keeps the role limits of the users who saved it
{
    my $c = TestUtils::get_c();
    local $c->{config}->{authorized_for_reports} = ['*'];
    local $c->{'user'} = $c->{'user'};
    local $c->{'session'};
    my $set_restriction = sub {
        my($restriction) = @_;
        $c->{'user'} = Thruk::Authentication::User->new($c, $c->stash->{'remote_user'});
        $c->user->set_dynamic_attributes($c, 1, $restriction);
    };
    my %base = (
        'name'              => 'test role limited report',
        'template'          => 'report_from_url.tt',
        'params'            => {}, # without url generate_report() returns as soon as the user is set
        'roles_restriction' => ['authorized_for_admin'],
    );

    &{$set_restriction}(undef);
    my $saved = Thruk::Utils::Reports::report_save($c, 'new', {%base});
    ok(!defined $saved->{'roles_restriction'}, 'report_save() does not take roles_restriction from report data');
    unlink($c->{config}->{var_path}.'/reports/'.$saved->{nr}.'.rpt') if ref($saved) && $saved->{nr};

    &{$set_restriction}(['authorized_for_all_hosts', 'authorized_for_reports']);
    $saved = Thruk::Utils::Reports::report_save($c, 'new', {%base});
    my $nr = $saved->{'nr'};
    is_deeply($saved->{'roles_restriction'}, ['authorized_for_all_hosts', 'authorized_for_reports'], 'report_save() stores roles_restriction of a restricted user');

    &{$set_restriction}(undef);
    $saved = Thruk::Utils::Reports::report_save($c, $nr, {%base});
    is_deeply($saved->{'roles_restriction'}, ['authorized_for_all_hosts', 'authorized_for_reports'], 'report_save() keeps roles_restriction if an unrestricted user saves');

    &{$set_restriction}(['authorized_for_admin', 'authorized_for_reports']);
    $saved = Thruk::Utils::Reports::report_save($c, $nr, {%base});
    is_deeply($saved->{'roles_restriction'}, ['authorized_for_reports'], 'report_save() only narrows roles_restriction');

    # the owner context of a running report has the stored role limit, also in serial runs like: thruk report "<nr>|<nr2>"
    &{$set_restriction}(undef);
    my $unrestricted = Thruk::Utils::Reports::report_save($c, 'new', {%base});
    {
        local $ENV{'THRUK_MODE'} = 'CLI'; # errors return here, other modes redirect to the error page
        local $ENV{'THRUK_TEST_NO_LOG'} = ''; # the missing url raises an expected [ERROR]
        Thruk::Utils::Reports::generate_report($c, $nr);
        is($c->user->{'username'}, $saved->{'user'}, 'generate_report() switches to the report owner');
        is_deeply($c->user->{'roles'}, ['authorized_for_reports'], 'generate_report() limits the owner to the stored roles');
        Thruk::Utils::Reports::generate_report($c, $unrestricted->{'nr'});
        ok(!defined $c->user->{'roles_restriction'}, 'generate_report() does not keep the role limit of the report before');
    }

    for my $report_nr ($nr, $unrestricted->{'nr'}) {
        unlink($c->{config}->{var_path}.'/reports/'.$report_nr.'.rpt');
        unlink($c->{config}->{var_path}.'/reports/'.$report_nr.'.log');
    }
}

###########################################################
# _read_static_content_file
{
    my @res = Thruk::Utils::Reports::Render::_read_static_content_file(undef, undef, '/thruk/themes/Light/images/favicon-32x32.png');
    is($res[0], 200, "_read_static_content_file() returns theme image");

    # a '..' component must not lead out of the static content folders
    for my $url (
        '/thruk/../../thruk.conf',
        '/thruk/themes/./../../thruk.conf',
        '/thruk/themes/Light/..?.png',
    ) {
        @res = Thruk::Utils::Reports::Render::_read_static_content_file(undef, undef, $url);
        is($res[0], 404, "_read_static_content_file('$url') rejected");
    }
}

###########################################################
# report number validation (GHSA-gj73-37mj-q268)
{
    my $c = TestUtils::get_c();
    for my $nr ("1\n\$(id)", "1\r\n", "1\$(id)", "x") {
        ok(!Thruk::Utils::Reports::report_save($c, $nr, { name => 't', template => 'sla_host.tt', params => {} }), 'report_save() refuses invalid number');
        ok(!-e $c->{config}->{var_path}.'/reports/'.$nr.'.rpt', 'no report file for invalid number');
    }
    my $cmd = Thruk::Utils::Reports::_get_report_cmd($c, ["5", "1\n\$(id)"]);
    unlike($cmd, qr/\$\(id\)/, '_get_report_cmd() contains no injected shell');
    like($cmd, qr/report\ "5"/, '_get_report_cmd() keeps valid number');
    like($cmd, qr/reports\/5\.log/, '_get_report_cmd() log named after first valid number');
    $cmd = Thruk::Utils::Reports::_get_report_cmd($c, ["01"]);
    like($cmd, qr/report\ "01"/, '_get_report_cmd() keeps leading zero');
    ok(!eval { Thruk::Utils::Reports::_get_report_cmd($c, ["1\n\$(id)"]); 1 }, '_get_report_cmd() refuses without a valid number');
}

###########################################################
# _is_authorized_for_report
{
    # a non-admin user and a private report of somebody else: cli mode grants access for the local command line only
    my $c = TestUtils::get_c();
    no warnings qw/redefine once/;
    local *Thruk::Context::check_user_roles = sub { return 0; };
    local $c->stash->{'remote_user'} = 'other';
    local $ENV{'THRUK_MODE'} = 'CLI';
    my $report = { 'nr' => 1, 'user' => 'owner', 'permissions' => [] };
    for my $origin ('CLI', 'FCGI', 'INTERNAL', undef) {
        local $ENV{'THRUK_CLI_SRC'} = $origin;
        is(Thruk::Utils::Reports::_is_authorized_for_report($c, $report), ($origin && $origin eq 'CLI') ? 1 : undef, '_is_authorized_for_report() foreign report, cli origin: '.($origin // 'unset'));
    }
}

###########################################################
# _replace_img / _replace_css_img: the error for a html "image" must not contain the response or the session cookie of its request
{
    require HTTP::Request;
    require HTTP::Response;
    my $response = HTTP::Response->new(200, 'OK', ['Content-Type' => 'text/html'], '<html>secret content</html>');
    $response->request(HTTP::Request->new('GET', 'http://127.0.0.1:8388/omd/thruk/cgi-bin/void.cgi', ['Cookie' => 'thruk_auth=secretsession_1;']));
    no warnings qw(redefine once);
    local *Thruk::Utils::Reports::Render::_read_static_content_file = sub {
        return(200, { code => 200, result => $response->content, headers => { 'Content-Type' => 'text/html' } }, $response);
    };
    my $img = 'http://127.0.0.1:8388/omd/thruk/cgi-bin/void.cgi';
    for my $test (
        ['_replace_img',     sub { Thruk::Utils::Reports::Render::_replace_img('/thruk/cgi-bin/bp.cgi', undef, '<img src=', "'", $img, "'", '>') }],
        ['_replace_css_img', sub { Thruk::Utils::Reports::Render::_replace_css_img('/thruk/cgi-bin/bp.cgi', undef, '/thruk/themes/test.css', 'url(', $img.'/x.png', ')') }],
    ) {
        my($name, $code) = @{$test};
        eval { &{$code}(); };
        my $err = $@;
        like($err, qr/wrong\ datatype/mx, $name."() dies on html content");
        unlike($err, qr/thruk_auth|secretsession/mx, $name."() error has no session cookie");
        unlike($err, qr/secret\ content/mx, $name."() error has no response content");
    }
}

###########################################################
# report_show
{
    my $c      = TestUtils::get_c();
    my $report = Thruk::Utils::Reports::report_save($c, 'new', {
        'name'     => 'test url report',
        'template' => 'report_from_url.tt',
        'params'   => { 'url' => '/thruk/r/thruk/reports' },
    });
    ok($report, 'report_save() saved url report');
    my $nr   = $report->{nr};
    my $file = $c->{config}->{var_path}.'/reports/'.$nr;

    # html=1 on a json url report has to be the json download, not a html page (xss)
    Thruk::Utils::IO::write($file.'.dat', '[{ "name" : "<script>alert(1)</script>" }]');
    Thruk::Utils::IO::json_lock_patch($file.'.rpt', { var => { ctype => 'application/json', attachment => 'url_report.dat' } }, { pretty => 1 });
    local $c->req->parameters->{'html'} = 1;
    ok(Thruk::Utils::Reports::report_show($c, $nr), 'report_show() returned json report');
    is($c->stash->{'text'}, undef, 'report_show() does not put json report data into the html preview');
    is($c->res->content_type, 'application/json', 'report_show() keeps content type of json report');
    like($c->res->headers->header('Content-Disposition'), qr/^attachment;/mx, 'report_show() sends json report as attachment');

    # reports with a html file still have their preview
    Thruk::Utils::IO::write($file.'.html', "<html>\n<body>\ntest report\n</body>\n</html>\n");
    Thruk::Utils::IO::json_lock_patch($file.'.rpt', { var => { ctype => 'html2pdf', attachment => undef } }, { pretty => 1 });
    ok(Thruk::Utils::Reports::report_show($c, $nr), 'report_show() returned html preview');
    like($c->stash->{'text'}, qr/<body\ class="preview">\s+test\ report/mx, 'report_show() shows html preview of html report');

    unlink($file.'.rpt', $file.'.dat', $file.'.html');
}
