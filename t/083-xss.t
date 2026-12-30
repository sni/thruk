use warnings;
use strict;

use lib 't';
use HTML::Entities ();
use Test::More;
use TestUtils;

use Thruk::Base ();
use Thruk::Controller::status ();
use Thruk::Request ();
use Thruk::Utils::IO ();
use Thruk::Utils::Trends ();
use Thruk::Views::ToolkitRenderer ();

my $filter = $ARGV[0];
my $ctx = TestUtils::get_c();
my $payload = q{<img src="x" onerror='alert(1)'>&};
my $escaped = q{&lt;img src=&quot;x&quot; onerror=&#39;alert(1)&#39;&gt;&amp;};

sub render_fragment {
    my($template, $pattern, $stash) = @_;
    my($fragment) = $template =~ $pattern or die "Cannot extract $pattern";
    my $html = '';
    Thruk::Views::ToolkitRenderer::render($ctx, \$fragment, { %{$ctx->stash}, %$stash }, \$html);
    return $html;
}

if(!$filter) {
    subtest 'setcookie redirects stay local' => sub {
        require Thruk::Controller::user;
        my $req = Thruk::Request->new({ QUERY_STRING => 'setcookie', SERVER_NAME => 'localhost', 'psgi.url_scheme' => 'http' });
        my $c = bless { req => $req, stash => { url_prefix => '/thruk/' } }, 'Thruk::Context';
        no warnings qw/redefine once/;
        local *Thruk::Context::redirect_to = sub { return $_[1]; };
        $req->parameters({ referer => '//example.invalid/' });
        is(Thruk::Controller::user::index($c), '/thruk/', 'external target falls back');
        $req->parameters({ referer => '/thruk/status.cgi', style => 'grid' });
        is(Thruk::Controller::user::index($c), '/thruk/status.cgi?style=grid', 'local target keeps query parameters');
    };

    subtest 'bookmark changes use the shared CSRF policy' => sub {
        local $ENV{'THRUK_MODE'} = 'FASTCGI';
        my $req = Thruk::Request->new({ REQUEST_METHOD => 'GET', REMOTE_ADDR => '192.0.2.1' });
        my $c = bless { req => $req, env => $req->env, config => { csrf_allowed_hosts => [] }, stash => {}, session => { private_key => 'dummy', csrf_token => 'test-token' } }, 'Thruk::Context';
        no warnings qw/redefine once/;
        local *Thruk::Context::detach = sub { return; };
        local *Thruk::Context::error = sub { return; };
        local *Thruk::Utils::get_user_data = sub { return {}; };
        my $saved;
        local *Thruk::Utils::store_user_data = sub { $saved = $_[1]; return 1; };
        local *Thruk::Utils::set_message = sub { return; };
        local *Thruk::Context::redirect_to = sub { return $_[1]; };

        my %form = (addb => 'add bookmark', newname => 'Hosts', section => 'Views', bookmark => 'status.cgi');
        $req->parameters({ %form, CSRFtoken => 'test-token' });
        ok(!Thruk::Controller::status::_process_bookmarks($c), 'reject GET even with a token');
        $req->env->{'REQUEST_METHOD'} = 'POST';
        $req->parameters({ %form });
        ok(!Thruk::Controller::status::_process_bookmarks($c), 'reject POST without a token');
        $req->parameters({ %form, CSRFtoken => 'wrong' });
        ok(!Thruk::Controller::status::_process_bookmarks($c), 'reject incorrect token');
        ok(!defined $saved, 'rejected requests did not write user data');
        $req->parameters({ %form, CSRFtoken => 'test-token', bookmark => 'javascript:alert(1)' });
        Thruk::Controller::status::_process_bookmarks($c);
        is_deeply($saved->{bookmarks}, {}, 'executable bookmark is not saved');
        $req->parameters({ %form, CSRFtoken => 'test-token' });
        Thruk::Controller::status::_process_bookmarks($c);
        is($saved->{'bookmarks'}->{'Views'}->[0]->[0], 'Hosts', 'valid POST saves the bookmark');
        {
            local $c->config->{'csrf_allowed_hosts'} = ['192.0.2.1'];
            $req->parameters({ %form, newname => 'Trusted' });
            Thruk::Controller::status::_process_bookmarks($c);
            is($saved->{'bookmarks'}->{'Views'}->[0]->[0], 'Trusted', 'configured trusted host can save without a token');
        }
        for my $target ('//example.invalid/', '/\\example.invalid/', 'https:/example.invalid/', "/page\n", 'status.cgi?style=grid', '/site/thruk/') {
            $req->parameters({ CSRFtoken => 'test-token', referer => $target });
            my $expected = $target =~ /^(?:status\.cgi|\/site\/)/ ? $target : 'status.cgi';
            is(Thruk::Controller::status::_process_bookmarks($c), $expected, "bookmark redirect: $target");
        }
    };

    # GHSA-w5pf-vr4p-h335
    my %cases = (
        'javascript:alert(1)'                       => 0,
        'JAVASCRIPT:alert(1)'                       => 0,
        "  javascript:alert(1)"                     => 0,
        "\x09javascript:alert(1)"                   => 0,
        "java\nscript:alert(1)"                     => 0,
        "\x09java\x0dscript:alert(1)"               => 0,
        " \tdata:text/html,<script>alert(1)</scr\x00ipt>" => 0,
        'data:text/html,<script>alert(1)</script>'  => 0,
        'vbscript:msgbox(1)'                        => 0,
        'file:///etc/passwd'                        => 0,
        '/thruk/cgi-bin/status.cgi?style=overview'  => 1,
        'https://example.com/a?b=1'                 => 1,
        'http://example.com'                        => 1,
        '#anchor'                                   => 1,
    );
    for my $u (sort keys %cases) {
        is(Thruk::Utils::Filter::is_safe_bookmark_url($u), $cases{$u},
            "is_safe_bookmark_url('$u')");
    }

    subtest 'bookmark links' => sub {
        my $link = { name => 'Hosts', href => "status.cgi?$payload", target => '' };
        my $nav = [{ name => 'Views', links => [{ %$link, links => [$link] }] }];
        my $html = render_fragment(Thruk::Utils::IO::read('templates/side.tt'), qr/(.*)/s,
            { navigation => $nav, menu_states => {} });
        is(() = $html =~ /href="status.cgi\?\Q$escaped\E"/g, 2, 'link and sublink URLs are escaped');
    };

    subtest 'availability outages' => sub {
        my $tt = Thruk::Utils::IO::read('templates/avail_outages.tt');
        my $cell = qr{(<td[^>]*>[^<]*log_line_plugin_output[^<]*</td>)};
        my $stash = { l => { plugin_output => $payload } };
        my $html = render_fragment($tt, $cell, $stash);
        like($html, qr/>\Q$escaped\E</, 'plugin output is escaped by default');
        unlike($html, qr/\Q$payload\E/, 'no active image');
        $stash->{escape_html_tags} = 0;
        like(render_fragment($tt, $cell, $stash), qr/>\Q$payload\E</, 'opt-out allows HTML');
    };

    subtest 'trends image map' => sub {
        local $ctx->stash->{start} = 100;
        local $ctx->stash->{end} = 200;
        local $ctx->stash->{logs} = [{ start => 100, end => 200, class => 'UP', type => 'HOST ALERT', plugin_output => $payload }];
        my $map = Thruk::Utils::Trends::create_image($ctx, Thruk::Utils::Trends::IMAGE_MAP_MODE());
        is($map->[0]->{$_}, $escaped, "$_ is escaped") for qw(plugin_output real_plugin_output);
        my $tt = Thruk::Utils::IO::read('templates/trends_report.tt');
        my $details = qr/(var details = .*?)function hideDetail/s;
        my $html = render_fragment($tt, $details, { image_map => $map });
        like($html, qr/\Q$escaped\E/, 'details contain escaped output');
        unlike($html, qr/html_entity_decode|<img/, 'default keeps output escaped');
        $html = render_fragment($tt, $details, { image_map => $map, escape_html_tags => 0 });
        like($html, qr/html_entity_decode\(details\[nr\]\.plugin_output\)/, 'opt-out restores HTML');
    };
}

my $plugins = 'plugins/plugins-available';
if(!$filter || "$plugins/reports2" =~ /$filter/) {
    subtest 'reports2 plugin output' => sub {
        my $dir = "$plugins/reports2/templates/reports";
        for my $file (qw(comp/sla_outage_details comp/sla_outages_latest comp/sla_outages_worst sla_host_outage sla_service_outage)) {
            my $tt = Thruk::Utils::IO::read("$dir/$file.tt");
            my $html = render_fragment($tt, qr{(<div[^>]*>[^<]*log_line_plugin_output[^<]*</div>)},
                { o => { plugin_output => $payload } });
            like($html, qr/>\Q$escaped\E</, "$file escapes plugin output");
        }
        my $tt = Thruk::Utils::IO::read("$dir/eventlog.tt");
        my $html = render_fragment($tt, qr{(\[% options = message;.*?</div>)}s,
            { message => "host;svc;CRITICAL;HARD;1;$payload", has_type => 0 });
        like($html, qr/host;svc;CRITICAL;HARD;1;\Q$escaped\E/, 'event log escapes plugin output');
    };
}

if(!$filter || "$plugins/node-control" =~ /$filter/) {
    subtest 'node-control facts' => sub {
        my $dir = "$plugins/node-control/templates";
        my $tt = Thruk::Utils::IO::read("$dir/node_control.tt");
        my $s = {
            peer_key => 'k1', machine_type => $payload, cpu_cores => $payload,
            os_name => "O'Brien", os_version => $payload, os_updates => ['pkg', $payload], os_sec_updating => '',
            os_security => [$payload], os_updating => '',
            omd_version => '2.10', omd_versions => ['2.11-labs-edition', $payload],
            omd_cleanable => ['pkg', $payload], last_error_ts => 1700000000,
        };
        my $stash = {
            s => $s, failed => [$payload], omd_default_version => '2.13',
            show_os_updates => 1, columns => [1,2,3], error_lines => [$payload, $payload],
        };
        my $cell = sub { return render_fragment($tt, shift, $stash); };
        # Some Template Toolkit versions leave apostrophes unchanged in the html filter.
        my $quote = qr/'|&#39;/;
        my $html = qr/&lt;img src=&quot;x&quot; onerror=${quote}alert\(1\)$quote&gt;&amp;/;
        like($cell->(qr{(<td[^>]*>[^<]*machine_type[^<]*</td>)}), qr/>$html</, 'machine type');
        like($cell->(qr{(<div[^>]*>[^<]*failed\.0[^<]*</div>)}), qr/>$html</, 'failed service');
        like($cell->(qr/(\[% IF s\.cpu_cores.*?%\])/), qr/$html Cores/, 'CPU cores');
        like($cell->(qr{(<td[^>]*data-version=.*?</td>)}s), qr/available:&#013;2\.11&#013;$html"/, 'OMD versions');
        like($cell->(qr{(<i[^>]*omd_cleanable[^>]*>)}), qr/pkg&#013;$html"/, 'cleanup list');
        like($cell->(qr{(<td[^>]*>\[%[^<]*error_lines\.join[^<]*</td>)}), qr/$html\n\[.*?\] $html</, 'multiline errors');

        my $updates = qr/(<button[^>]*js-os-update-btn[^>]*>)/;
        like($cell->($updates), qr/pkg, $html"/, 'OS updates');
        like($cell->(qr/(<button[^>]*js-os-sec-update-btn[^>]*>)/), qr/updates available: $html"/, 'OS security updates');
        $s->{os_updates} = ['A' x 300, $payload];
        like($cell->($updates), qr/updates available: A{250}"/, 'update list stops at 250 characters');

        my $os = $cell->(qr{(<td[^>]*data-os=.*?</span>)}s);
        like($os, qr{<span>O${quote}Brien $html</span>}, 'OS text');
        like($os, qr/title="filter by os: O${quote}Brien $html"/, 'OS title');
        is(handler_value($os, qr/setTableSearchFilter\('((?:\\.|[^'\\])*)'\)/),
            "o:O'Brien $payload:", 'OS filter receives the original value');

        $tt = Thruk::Utils::IO::read("$dir/node_control_omd_status.tt");
        $stash->{service} = $payload;
        $stash->{status} = 1;
        for my $action (qw(omd_start omd_stop omd_restart)) {
            my $button = $cell->(qr/(<button[^>]*service: '\[%[^>]*action: '$action'[^>]*>)/);
            is(handler_value($button, qr/service: '((?:\\.|[^'\\])*)'/), $payload, "$action receives the original service name");
        }
    };
}

# Browsers decode HTML entities before parsing the JavaScript string.
sub handler_value {
    my($html, $pattern) = @_;
    my($handler) = $html =~ /onclick="([^"]*)"/ or return undef;
    my($value) = HTML::Entities::decode($handler) =~ $pattern or return undef;
    $value =~ s/\\(['"])/$1/g;
    return $value;
}

if(!$filter || "$plugins/panorama" =~ /$filter/) {
    subtest 'panorama tooltip' => sub {
        my $dir = "./$plugins/panorama/root/js";
        my $js = "$dir/panorama_js_panlet_icon_tooltip.js";
        if(system('node --version > /dev/null 2>&1') != 0) {
            my $source = Thruk::Utils::IO::read($js);
            unlike($source, qr/\+d\[(?:prefix\+'name'|'description'|'host_name')\]\+/, 'no raw tooltip values');
            like($source, qr/Ext\.String\.htmlEncode/, 'tooltip uses HTML encoding');
            return;
        }
        my $test = <<'JS';
const assert = require('assert');
const noop = () => {};
let html;
global.document = {};
global.escape_html_tags = true;
global.Ext = {onReady: noop, String: {htmlEncode: v => v.replace(/</g, '&lt;').replace(/>/g, '&gt;')}};
global.TP = {
    iconSettingsWindow: true,
    iconTip: {
        panel: {xdata: {general: {incl_hst: true, incl_svc: true}}},
        detailsTarget: {update: value => html = value, doLayout: noop},
        alignToSettingsWindow: noop, syncShadow: noop,
    },
};
require(process.argv[1] + '/panorama_js_grid_renderer.js');
require(process.argv[2]);
TP.create_host_object_from_service = noop;
TP.render_host_icons = TP.render_service_icons = () => '';
TP.render_host_status = TP.render_service_status = () => 'OK';
TP.renderTipDetails([{host_name: '<host>', description: '<service>',
                      host_plugin_output: '<host-output>', plugin_output: '<service-output>'}]);
for (const field of ['host', 'service', 'host-output', 'service-output']) {
    assert(html.includes('&lt;' + field + '&gt;'), field);
    assert(!html.includes('<' + field + '>'), field);
}
JS
        is(system('node', '-e', $test, $dir, $js), 0, 'host and service details are escaped');
    };
}

my $whitelist_vars = Thruk::Base::array2hash([qw/
    theme url_prefix logo_path_prefix filebranch thrukversion fileversion extjs_version
     date.now pd referer cs j js jsfiles page pages class statusclass statusClass rowclass hostclass serviceclass s_status_text
    loopclass body_class param.breakdown url defaults.$key.link
    c.config.useragentcompat c.stash.last_graph_type c.config.notes_url_target
    c.config.action_url_target avgClass log.class rowclasses show_sitepanel extrabodyclass b.cls
    remote_thruk_url bug_email_rcpt main target prio pnp_url strip_trailing_slash(pnp_url) c.config.extra_version_link
    histou_frame_url histou_url c.stash.help_topic n.annotation peer_key passive_icon svcbg
    get_user_token(c) object.get_id() object.get_id object.get_type() svc.get_id()
    obj_id start end servicelink l.url plugin.url r.link link action_url n.node_url
    c.config.use_feature_core_scheduling prefix paneprefix style counter
    sites.up sites.disabled sites.down pb_options.lineheight desc refresh_rate
    h.current_notification_number s.current_notification_number how_far_back audiofile
    param_name state_color last_col
    crit.text crit.value icon pic pnpdata onchange row_id width
    day monthday hour hours min key helpkey colprefix columns_name
    has_bp bp.fullid r.fullid hex rd.file b.basefile
    host_health_pic service_health_pic health_perc service_perc
    a.t1 a.t2 nr id first_remaining tblID start_with backlink type typename ctype
    s_status f d i j x s key size head_height image_width state hoststate status image_height
    div_id graph_url index loop_index filterprefix center extra_classes
    c.config.jquery_ui c.config.start_page c.config.home_link c.config.home_link_target
    host_health_cls service_health_cls host_perc opt_class ok_pct w_pct u_pct c_pct p_pct
    s.cpu_perc perc plugin_name plugin_editor_path shinken_features_path l.0 l.1
    prev_host_empty color add_request_backend soff son hon hoff on off skip_confirm
    idx
    colparam
/]);
my $whitelist_regex = [
    qr/^\w+\.(id|nr)$/,
    qr/^\w+\.href$/,
    qr/^\w+\.peer_key$/,
    qr/^\w+\.width$/,
    qr/^\w+\.height$/,
    qr/^\w+\.notes_url$/,
    qr/^\w+\.notes_url_expanded$/,
    qr/^\w+\.action_url$/,
    qr/^\w+\.comment_count$/,
    qr/^\w+\.keys\.size$/,
    qr/^\w+\.action_url_expaned$/,
    qr/^date.now[\s\d\+\*\-]+$/,
    qr/^loop\.\w+/,
    qr/\.size/,
    qr/^a\.(x|y)\d*$/,
    qr/^action_icon\(/,
    qr/cpu_perc/,
    qr/^c\.config/,
];
if($ENV{TEST_AUTHOR}) {
    my @dirs = glob("./templates ./plugins/plugins-available/*/templates ./themes/themes-available/*/templates");
    for my $dir (@dirs) {
        for my $file (@{Thruk::Utils::IO::find_files($dir, '\.tt$')}) {
            check_templates($file);
        }
    }
    @dirs = glob("./lib ./plugins/plugins-available/*/lib");
    for my $file (Thruk::Utils::IO::all_perl_files(@dirs) ) {
        check_libs($file);
    }
}
done_testing();

sub check_templates {
    my($file) = @_;
    return if($filter && $file !~ m%$filter%mx);
    return if($file =~ m%templates/excel%mx);
    return if($file =~ m%templates/.*csv.*%mx);
    my $content = Thruk::Utils::IO::read($file);
    my $failed = 0;
    my $escaped_keys = {};

    while($content =~ m/<form[^>]*post[^>]*>.*?<\/form>/gsmxi) {
        my $tag = substr($content, $-[0], $+[0]-$-[0]);

        next if $file =~ m%/_blocks\.tt$%mx;
        next if $file =~ m%/login\.tt$%mx;
        next if $file =~ m%/_status_column_select\.tt$%mx;
        next if $tag =~ m%/login\.cgi%mx;

        my $linenr = 1 + substr($content,0,$-[0]) =~ y/\n//;
        if($tag !~ m/CSRFtoken/mx) {
            fail("$file uses post form without csrf token starting on line $linenr");
        }
    }

    # extract all tags
    $content =~ s/\[%\+?\s*(ELSIF|IF|UNLESS|FOREACH)\s*([^;%]*?)\s*;/[% /gmx;
    $content =~ s/\[%\+?\s*(ELSIF|IF|UNLESS|FOREACH)\s*([^;%]*?)\s*\+?%\]//gmx;
    while($content =~ m%(<[^>]+>)%gms) {
        my $tag = substr($content, $-[0], $+[0]-$-[0]);
        my $linenr = 1 + substr($content,0,$-[0]) =~ y/\n//;
        next if substr($tag,0,2) eq '</';
        next if $tag !~ m/\[%/gmx;
        # extract attributes from this tag
        my $str = $tag; # not copying the string seems to miss some matches
        $str =~ s/\s*ELSE\s*;\s*//gmx;
        $str =~ s/\s*;\s*END\s*//gmx;
        my @attributes = $str =~ m%([\w\-]+)=("[^"]*"|'[^']*')%sgmx;
        while(my ($key,$value) = splice(@attributes,0,2)) {
            next unless $value =~ m/\[%/mx;
            my @tt = $value =~ m/\[%[^%]*%\]/sgmx;
            my $escaped = 0;
            for my $var (@tt) {
                $var =~ s/^\[%\+?\s*(.*?)\s*\+?%\]/$1/gmx;
                $var =~ s/\d+\s+[\+\-*\%]+\s+//gmx;
                next if defined $whitelist_vars->{$var};
                my $found = 0;
                for my $r (@{$whitelist_regex}) {
                    if($var =~ $r) {
                        $found++;
                        last;
                    }
                }
                next if $found;
                next if $var eq '';
                next if $var eq 'END';
                next if $var eq 'ELSE';
                next if $var =~ m/\w+\s*=\s*/gmx;

                if($key =~ m/^(href|src)$/mx) {
                    if($var =~ m/
                                     \|\s*uri
                                #   |\|\s*html # must not use html in urls, does not escape plus properly
                                    |escape_html\(
                                    |full_uri\(
                                    |short_uri\(
                                    |uri_with\(
                                    |base_url\(
                                    /mx) {
                        $escaped = 1;
                        my $escaped_var = $var;
                        $escaped_var =~ s/\s*\|.*$//gmx;
                        for(1..3) { $escaped_var =~ s/[\w_]+\(([^\)]+)\)/$1/gmx; }
                        $escaped_keys->{$escaped_var} = $linenr;
                        next;
                    }

                    # special case is src/href as one string, this one can use html filter instead of uri as well
                    if($value =~ m/\|\s*html/mx && $value =~ m/^"\[%.*?%\]"$/mx) {
                        next;
                    }

                    fail(sprintf("%s:%d uses variable '%s' without uri/html filter in: %s=%s", $file, $linenr, $var, $key, $value));
                    $failed++;
                }
                else {
                    if($var =~ m/
                                    \|\s*html
                                    |escape_html\(
                                    |\|\s*escape_html\s*$
                                    |full_uri\(
                                    |short_uri\(
                                    |uri_with\(
                                    |base_url\(
                                    |escape_js\(
                                    |name2id\(
                                    |encode_json_obj\(
                                    |json_encode\(
                                    |date_format\(
                                    |format_date\(
                                    |hoststate2text\(
                                    /mx) {
                        $escaped = 1;
                        my $escaped_var = $var;
                        $escaped_var =~ s/\s*\|.*$//gmx;
                        for(1..3) { $escaped_var =~ s/[\w_]+\((\s*[^\)]+\s*)\)/$1/gmx; }
                        $escaped_keys->{$escaped_var} = $linenr;
                        next;
                    }
                    next if $var =~ m/\.size$/mx;
                    fail(sprintf("%s:%d uses variable '%s' without html filter in: %s=%s", $file, $linenr, $var, $key, $value));
                    $failed++;
                }
            }
            if($escaped && $value =~ m/^'/mx && $value !~ m/(encode_json_obj|json_encode)\(/mx) {
                fail(sprintf("%s:%d uses single quotes but html/uri filter only escapes double quotes in: %s=%s", $file, $linenr, $key, $value));
                $failed++;
                #diag($tag);
            }
        }
    }
    # check if escaped keys are used elsewhere
    while($content =~ m%(\[\%.*?\%\])%gms) {
        my $tag = substr($content, $-[0], $+[0]-$-[0]);
        my $linenr = 1 + substr($content,0,$-[0]) =~ y/\n//;
        my $var = $tag;
        $var =~ s/^\[%\+?\s*(.*?)\s*\+?%\]$/$1/gmx;
        if(defined $escaped_keys->{$var}) {
            next if $var eq 'cust.1';
            next if $var eq 'referer';
            next if $var =~ m/^PROCESS/mx;
            next if($var eq 'plugin_output' && $file =~ m/(_status_detail_table|_status_hostdetail_table)\.tt/mx);
            fail(sprintf("%s:%d uses unescaped variable which is used escaped elsewhere in the same file (line %d) in: %s", $file, $linenr, $escaped_keys->{$var}, $tag));
            $failed++;
        }
    }

    if(!$failed) {
        ok(1, $file." seems to be ok");
    }
}

sub check_libs {
    my($file) = @_;
    my $content = Thruk::Utils::IO::read($file);
    my $failed = 0;

    return if($filter && $file !~ m%$filter%mx);

    # do not put json encoded structures into stash, instead use json_encode() from within the template
    while($content =~ m%(\$c->stash[^\n]*encode[^\n]*)%gms) {
        my $match = substr($content, $-[0], $+[0]-$-[0]);
        my $linenr = 1 + substr($content,0,$-[0]) =~ y/\n//;
        next if $match =~ m/Thruk::Utils::Filter::json_encode/gmx;
        fail(sprintf("%s:%d puts encoded structure into stash, better use encoding function from within the template or Thruk::Utils::Filter::json_encode directly: %s", $file, $linenr, $match));
        $failed++;
    }

    if(!$failed) {
        ok(1, $file." seems to be ok");
    }
}
