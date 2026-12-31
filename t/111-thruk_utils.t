use warnings;
use strict;
use Test::More;

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

plan tests => 35;

use Thruk::Base ();
use_ok('Thruk::Utils');
use_ok('Thruk::Utils::Filter');
use_ok('Thruk::Views::ToolkitRenderer');

subtest 'wildcard matching' => sub {
    plan tests => 10;
    ok(Thruk::Base::wildcard_match('prod', 'prod'), 'exact match');
    ok(!Thruk::Base::wildcard_match('production', 'prod'), 'exact match required without a wildcard');
    ok(!Thruk::Base::wildcard_match('myprod', 'prod*'), 'prefix is anchored');
    ok(!Thruk::Base::wildcard_match('prod1', '*prod'), 'suffix is anchored');
    ok(Thruk::Base::wildcard_match('prod', 'pro*d'), 'wildcard can match nothing');
    ok(Thruk::Base::wildcard_match('a.b[1] #', 'a.*[1] #'), 'punctuation and spaces are literal');
    ok(!Thruk::Base::wildcard_match('axb', 'a.*b'), 'dot is literal');
    ok(Thruk::Base::wildcard_match('abcabc', '**a*b**abc'), 'ordered fragments and repeated stars');
    ok(!Thruk::Base::wildcard_match('abc', 'ab*bc'), 'fragments cannot overlap');
    ok(Thruk::Base::wildcard_match('', '**'), 'wildcards match the empty string');
};

################################################################################

my $c        = TestUtils::get_c();
subtest 'host action and notes link HTML' => sub {
    my $url = q{/pnp4nagios/graph' class='tips' rel='/popup};
    my $template = '[% PROCESS _blocks.tt; PROCESS _status_host_attributes %]';
    my $host = { (map { $_ => 0 } qw/is_executing notifications_enabled check_type active_checks_enabled accept_passive_checks is_flapping acknowledged scheduled_downtime_depth icon_image_expanded/),
                 name => 'test', peer_key => 'test', action_url_expanded => $url, notes_url_expanded => $url };
    my $stash = { %{$c->stash}, host => $host, hostprefix => '', paneprefix => '', loop_index => 0, host_comment_count => 0, with_status => 0 };
    my $render = sub {
        my $html = '';
        Thruk::Views::ToolkitRenderer::render($c, \$template, $stash, \$html);
        return $html;
    };
    my $raw = "href='$url'";
    my $escaped = "href='".Thruk::Utils::Filter::escape_html($url)."'";
    my $html = $render->();
    is(() = $html =~ /\Q$escaped\E/g, 2, 'both links escaped by default');
    {
        local $c->config->{'escape_action_url_html'} = 0;
        like($render->(), qr/\Q$raw\E.*?Show Performance Chart.*?\Q$escaped\E/s, 'legacy PNP attributes only on action link');
    }
    {
        local $c->config->{'escape_notes_url_html'} = 0;
        like($render->(), qr/\Q$escaped\E.*?Show Performance Chart.*?\Q$raw\E/s, 'notes opt-out is independent');
    }
    for my $base ('/grafana/d/', '/histou.js?') {
        my $link = Thruk::Utils::get_action_url($c, 2, 1, $base."O'Brien", {});
        unlike($link, qr/O'Brien/, 'quotes escaped in graph and popup URLs');
        like($link, qr/' class='histou_tips' rel='/, 'generated popup attributes preserved');
    }
    for my $case (['/mon/pnp4nagios/index.php', '_HOST_'], ['http://192.168.1.2/site/pnp4nagios/index.php', "Disk O'Brien+"]) {
        my ($base, $service) = @{$case};
        my $query = "?host=server&srv=$service";
        $host->{action_url_expanded} = "$base/graph$query' class='tips' rel='$base/popup$query";
        my $srv = $service eq '_HOST_' ? '_HOST_' : 'Disk%20O%27Brien%2B';
        my $attrs = "href='$base/graph?host=server&amp;srv=$srv&amp;theme=smoothness' class='tips' rel='$base/popup?host=server&amp;srv=$srv'";
        like($render->(), qr/\Q$attrs\E/, "stock PNP graph and SSI popup for $service");
        # plain graph URL without the legacy tips/rel attributes gets the same popup link
        $host->{action_url_expanded} = "$base/graph$query";
        like($render->(), qr/\Q$attrs\E/, "plain PNP graph URL recognized for $service");
    }
    $host->{action_url_expanded} .= "' title='other";
    unlike($render->(), qr/' class='tips' rel='/, 'extra backend attributes are not recognized as a stock popup');
};
subtest 'extinfo host and service notes HTML' => sub {
    my $payload = "<script>window.__THRUK_XSS__=1</script>";
    my $template = q{
        [% IF host.notes_expanded %]<div class="body">
          [% c.config.escape_notes_html ? escape_html(host.notes_expanded) : host.notes_expanded %]
        </div>[% END %]
        [% IF service.notes_expanded %]<div class="body">
          [% c.config.escape_notes_html ? escape_html(service.notes_expanded) : service.notes_expanded %]
        </div>[% END %]
    };
    my $stash = { %{$c->stash},
        host      => { name => 'test', peer_key => 'test', notes_expanded => $payload },
        service   => { name => 'test', peer_key => 'test', notes_expanded => $payload } };
    my $render = sub {
        my $html = '';
        Thruk::Views::ToolkitRenderer::render($c, \$template, $stash, \$html);
        return $html;
    };
    my $escaped = '&lt;script&gt;window.__THRUK_XSS__=1&lt;/script&gt;';
    my $html = $render->();
    is(() = $html =~ /\Q$escaped\E/g, 2, 'notes escaped by default');
    unlike($html, qr/<script>window/, 'no raw script tag rendered');
    {
        local $c->config->{'escape_notes_html'} = 0;
        like($render->(), qr/<script>window\.__THRUK_XSS__=1<\/script>/s, 'opt-out renders raw notes');
    }
};
$c->db->{'sections_depth'} = 0; # avoid some warnings
my $backends = ["abcd", "1234"];
my $hash     = Thruk::Utils::backends_list_to_hash($c, $backends);
my $expect   = { 'backends' => [ { 'abcd' => undef }, { '1234' => undef } ] };
is_deeply($hash, $expect, "got hash");

my $list     = Thruk::Utils::backends_hash_to_list($c, $hash);
is_deeply($list, $backends, "got same list of backends");

################################################################################
# issue #964: graph_replace must not rewrite the graph server address
{
    my $host = { host_name => 'example.com' };
    my $svc  = { host_name => 'example.com', description => "Disk O'Brien" };
    local $c->config->{'graph_word'}    = '/dashboard/';
    local $c->config->{'graph_replace'} = ['s/[^\\w\-]/_/gmx'];
    is(Thruk::Utils::get_action_url($c, 1, 0, 'https://graph.example.com/dashboard/example.com', $host),
       'https://graph.example.com/dashboard/example_com', 'host name replaced in path, server address untouched');
    is(Thruk::Utils::get_action_url($c, 1, 0, 'https://graph.example.com/dashboard/Disk O\'Brien.example.com', $svc),
       'https://graph.example.com/dashboard/Disk_O_Brien.example_com', 'service name replaced in path, server address untouched');
    is(Thruk::Utils::get_action_url($c, 1, 0, 'https://graph.example.com/dashboard/?target=example.com', $host),
       'https://graph.example.com/dashboard/?target=example_com', 'host name replaced in query string');
    is(Thruk::Utils::get_action_url($c, 1, 0, '//graph.example.com/dashboard/example.com', $host),
       '//graph.example.com/dashboard/example_com', 'protocol-relative url keeps its authority');
    is(Thruk::Utils::get_action_url($c, 1, 0, 'example.com/dashboard/example.com', $host),
       'example_com/dashboard/example_com', 'relative url is still replaced');
    is(Thruk::Utils::get_action_url($c, 1, 0, 'https://other.example.com/dashboard/example.com', $host),
       'https://other.example.com/dashboard/example_com', 'authority with different host untouched');
    is(Thruk::Utils::get_action_url($c, 1, 0, 'https://graph.example.com', $host),
       'https://graph.example.com', 'url without path keeps its server address');
    local $c->config->{'graph_word'} = '/render/';
    is(Thruk::Utils::get_action_url($c, 1, 0, 'https://graph.example.com/dashboard/example.com', $host),
       'https://graph.example.com/dashboard/example.com', 'url outside graph_word unchanged');
    is(Thruk::Utils::get_action_url($c, 2, 0, 'https://graph.example.com/render/?target=example.com', $host),
       'https://graph.example.com/render/?target=example_com', 'substitution runs before escaping');
}

################################################################################

my $res;
$res = Thruk::Utils::Filter::duration(7, 6);
is($res, "7s", "duration is ok");

$res = Thruk::Utils::Filter::duration(107, 6);
is($res, "1m 47s", "duration is ok");

$res = Thruk::Utils::Filter::duration(712, 6);
is($res, "11m 52s", "duration is ok");

$res = Thruk::Utils::Filter::duration(-712, 6);
is($res, "-11m 52s", "duration is ok");

$res = Thruk::Utils::Filter::duration(1.212, 6);
is($res, "1.2s", "duration is ok");

$res = Thruk::Utils::Filter::duration(0.212, 6);
is($res, "212ms", "duration is ok");

$res = Thruk::Utils::Filter::duration(0.212, 4);
is($res, "0s", "duration is ok");

$res = Thruk::Utils::Filter::duration(-0.212, 4);
is($res, "0s", "duration is ok");

################################################################################
{
    my $page = <<'EOHTML';
<html><body>
<div class="p2">PNP4Nagios Version 0.6.42</div>
<div class="p4">
<h3>Please check the documentation for information about the following error.</h3>
<p>XML file &quot;/omd/sites/dev/var/pnp4nagios/perfdata/omd-dev/.xml&quot; not found. &lt;a href=&quot;http://docs.pnp4nagios.org/faq/6&quot;&gt;Read FAQ online&lt;/a&gt;</p>
<p>Please check the pnp4nagios documentation and make sure the perfdata files exist and are readable by the webserver user.</p>
<h3>file [line]:</h3>
<p><tt>application/models/data.php <strong>[314]:</strong></tt></p>
<p><a href="javascript:history.back()">back</a></p>
</div>
</body></html>
EOHTML
    my $res = Thruk::Utils::_short_export_error($page);
    like($res, qr{XML file "/omd/sites/dev/var/pnp4nagios/perfdata/omd-dev/\.xml" not found\.}, "pnp framework error message is extracted");
    unlike($res, qr{<[^>]+>}, "no html tags left in error message");
    like($res, qr{\.\.\.$}, "long error message is truncated");
    cmp_ok(length($res), '<=', 303, "truncated error message fits into 303 chars");

    $res = Thruk::Utils::_short_export_error("ERROR: NOT_AUTHORIZED\nYou are not authorized to view this Image");
    is($res, "ERROR: NOT_AUTHORIZED; You are not authorized to view this Image", "multiple lines are joined with semicolon");
    is(Thruk::Utils::_short_export_error("a &amp; b"), "a & b", "html entities are decoded");
    is(Thruk::Utils::_short_export_error(""), "", "empty data returns empty string");
    is(Thruk::Utils::_short_export_error("\x89PNG\r\n\x1a\n\0\0"), "", "binary data returns empty string");
}

################################################################################
{
    # -or combined
    my $f = (Thruk::Utils::combine_filter(
        '-or', [
            {'description' => 'h1' },
            {'description' => 'h2' },
        ],
    ));
    is_deeply($f,  { '-or' => [ { 'description' => 'h1' }, { 'description' => 'h2' } ] }, "got expected filter");

    # strip unused filter from -or
    $f = (Thruk::Utils::combine_filter(
        '-or', [
            {'description' => '' }, # match nothing
            {'description' => 'test' },
        ],
    ));
    is_deeply($f, {'description' => 'test'}, "got expected filter");
};

################################################################################
