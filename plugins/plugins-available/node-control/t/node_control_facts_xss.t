use warnings;
use strict;
use HTML::Entities;
use Test::More;

BEGIN {
    plan tests => 36;
    use lib('t');
    require TestUtils;
    import TestUtils;
}

use_ok('Thruk::Views::ToolkitRenderer');

my $c = TestUtils::get_c();

# node-control renders facts gathered from managed nodes (the virtualization
# type, the cpu core count, the omd versions, the os name and version, the os
# update lists, the per-service omd status, the gather errors). Those values
# are reported by the node and are not covered by the federation allow-list,
# so a malicious node could store cross-site scripting that runs in the
# central administrator's session when the admin-only page is viewed.
# Render the real template fragments with malicious values and check that each
# payload stays inert in its output context (html text, title attribute,
# single-quoted javascript string).
my $tt   = 'plugins/plugins-available/node-control/templates/node_control.tt';
my $ttc  = do { local $/; open(my $fh, '<', $tt) or die "$tt: $!"; <$fh> };
my $omd  = 'plugins/plugins-available/node-control/templates/node_control_omd_status.tt';
my $omdc = do { local $/; open(my $fh, '<', $omd) or die "$omd: $!"; <$fh> };

my $payload    = q{<script>alert(1)</script>};
my $attr_break = q{x'"><img src=z onerror=alert(1)>};
my $js_break   = q{o'brien's "dev};

sub render_frag {
    my($c, $frag, $stash) = @_;
    my $html = '';
    Thruk::Views::ToolkitRenderer::render($c, \$frag, { %{$c->stash}, %$stash }, \$html);
    return $html;
}

# Simulate the browser: html-decode the attribute, then unescape the
# single-quoted javascript string it holds. Returns the data the javascript
# receives, so a value that broke out of the string would not round-trip.
sub js_data {
    my($rendered, $attr_re, $data_re) = @_;
    my($attr) = $rendered =~ $attr_re;
    return undef unless defined $attr;
    my $js   = HTML::Entities::decode($attr);
    my($data) = $js =~ $data_re;
    return undef unless defined $data;
    $data =~ s/\\'/'/g;
    $data =~ s/\\"/"/g;
    return $data;
}

############################################################
# virt column: machine_type is element text
my($virt_cell) = $ttc =~ m{(<td[^>]*title="show facts">.*?</td>)}s;
ok($virt_cell, 'extracted the machine_type cell from the template');
my $html = render_frag($c, $virt_cell, { s => { machine_type => $payload, peer_key => 'k1' } });
like($html,   qr/title="show facts">&lt;script&gt;alert\(1\)&lt;\/script&gt;<\/td>/, 'machine_type payload is html-escaped');
unlike($html, qr/<script>alert\(1\)/, 'rendered cell has no active machine_type script tag');

############################################################
# omd column: the omd_versions tooltip entries are encoded individually and
# the &#013; separators are preserved
my($omd_td) = $ttc =~ m{(<td[^>]*data-version="v:.*?</td>)}s;
ok($omd_td, 'extracted the omd version cell from the template');
$html = render_frag($c, $omd_td, {
    s => { omd_version => '2.10', omd_versions => [ '2.11-labs-edition '.$attr_break, '2.12 '.$payload ] },
    omd_default_version => '2.13',
});
like($html,   qr/available:&#013;2\.11 x&#39;&quot;&gt;&lt;img src=z onerror=alert\(1\)&gt;&#013;2\.12 &lt;script&gt;alert\(1\)&lt;\/script&gt;/,
    'omd_versions tooltip entries are encoded and the &#013; separators are preserved');
unlike($html, qr/x'"/, 'no raw quote in the omd_versions tooltip');
unlike($html, qr/<img/, 'no active img tag in the omd_versions tooltip');

############################################################
# status column: the failed service name is element text
my($failed) = $ttc =~ m{(<div class="badge WARNING">[^<]*?failed\.0[^<]*?</div>)}s;
ok($failed, 'extracted the failed service badge from the template');
$html = render_frag($c, $failed, { failed => [ $payload ] });
like($html,   qr/<div class="badge WARNING">&lt;script&gt;alert\(1\)&lt;\/script&gt;<\/div>/, 'failed service name is html-escaped');
unlike($html, qr/<script>/, 'no active script tag in the failed service badge');

############################################################
# os column: the text and the title are html-encoded, the onclick filter uses
# escape_js so the value cannot end the single-quoted javascript string
my($os_td) = $ttc =~ m{(<td[^>]*data-os="o:.*?</span>)}s;
ok($os_td, 'extracted the os cell from the template');
$html = render_frag($c, $os_td, { s => { os_name => "Debian $js_break", os_version => "11 $payload", peer_key => 'k1' } });
like($html,   qr/setTableSearchFilter\('o:Debian o\\&#39;brien/, 'os filter uses escape_js (backslash-escaped quote)');
is(js_data($html, qr/onclick="([^"]*)"/, qr/^setTableSearchFilter\('((?:\\.|[^'\\])*)'\)$/),
   "o:Debian $js_break 11 $payload:", 'os filter passes the raw value to setTableSearchFilter');
like($html,   qr/<span>Debian o&#39;brien&#39;s &quot;dev 11 &lt;script&gt;alert\(1\)&lt;\/script&gt;<\/span>/,
    'os text is html-escaped');
like($html,   qr/title="filter by os: Debian o&#39;brien&#39;s &quot;dev 11 &lt;script&gt;alert\(1\)&lt;\/script&gt;"/,
    'os title attribute is html-escaped');

############################################################
# cpu column: cpu_cores is element text
my($cpu) = $ttc =~ m{(<span class='absolute top-0 left-0' style='margin-left: 3px;' title=".*?">.*?cpu_cores.*?</span>)}s;
ok($cpu, 'extracted the cpu cell from the template');
$html = render_frag($c, $cpu, { s => { cpu_perc => 0.5, cpu_cores => "8 $payload" } });
like($html,   qr/8 &lt;script&gt;alert\(1\)&lt;\/script&gt; Cores/, 'cpu_cores is html-escaped');
unlike($html, qr/<script>/, 'no active script tag in the cpu cell');

############################################################
# error row: the multiline gather errors are encoded and the line breaks are
# preserved
my($err_row) = $ttc =~ m{(<td colspan="\[% columns\.size - 2 %\]" class="textALERT.*?error_lines\.join\("\\n" _ ts\) \| html\s*%\]</td>)}s;
ok($err_row, 'extracted the expanded error row from the template');
$html = render_frag($c, $err_row, {
    columns => [1, 2, 3],
    s => { last_error_ts => 1700000000, peer_key => 'k1' },
    error_lines => [ "line1 $payload", "line2 $attr_break" ],
});
like($html,   qr/line1 &lt;script&gt;alert\(1\)&lt;\/script&gt;\n\[.*?\] line2 x&#39;&quot;&gt;&lt;img src=z onerror=alert\(1\)&gt;</,
    'multiline error is encoded and the line breaks are preserved');
unlike($html, qr/<script>|<img/, 'no active script or img tag in the error row');

############################################################
# cleanup button: the omd_cleanable tooltip entries are encoded individually
# and the &#013; separators are preserved
my($clean) = $ttc =~ m{(<a href="#" class="js-cleanup-btn .*?run omd cleanup to remove:.*?</i></a>)}s;
ok($clean, 'extracted the cleanup button from the template');
$html = render_frag($c, $clean, {
    s => { omd_cleanable => [ "pkg1 $payload", "pkg2 $attr_break" ], host_name => 'host', peer_key => 'k1' },
    skip_confirm => 1,
});
like($html,   qr/run omd cleanup to remove:&#013;pkg1 &lt;script&gt;alert\(1\)&lt;\/script&gt;&#013;pkg2 x&#39;&quot;&gt;&lt;img src=z onerror=alert\(1\)&gt;"/,
    'cleanup tooltip entries are encoded and the &#013; separators are preserved');
unlike($html, qr/x'"/, 'no raw quote in the cleanup tooltip');
unlike($html, qr/<img/, 'no active img tag in the cleanup tooltip');

############################################################
# os update button: the tooltip join is encoded and the 250 char truncation is
# preserved
my($upd_btn) = $ttc =~ m{(<button[^>]*js-os-update-btn[^>]*>)}s;
ok($upd_btn, 'extracted the os update button from the template');
$html = render_frag($c, $upd_btn, { s => { os_updates => [ 'safe-pkg', $payload ], os_sec_updating => '', peer_key => 'k1' }, show_os_updates => 1 });
like($html,   qr/title="There are 2 updates available: safe-pkg, &lt;script&gt;alert\(1\)&lt;\/script&gt;"/,
    'os update tooltip entries are html-escaped');
$html = render_frag($c, $upd_btn, { s => { os_updates => [ 'A' x 300, $payload ], os_sec_updating => '', peer_key => 'k1' }, show_os_updates => 1 });
like($html,   qr/title="There are 2 updates available: A{250}"/, 'truncated tooltip shows 250 chars');
unlike($html, qr/<script>|&lt;script&gt;/, 'truncated tooltip does not leak the payload');

############################################################
# omd status dialog: all three per-service controls place the service name in
# a single-quoted javascript string, so a malicious name cannot break out of
# it
my $raw_svc = "svc $js_break $payload";
for my $act (qw(omd_start omd_stop omd_restart)) {
    my $needle = "escape_js(service) %]', action: '$act";
    my $i = index($omdc, $needle);
    ok($i >= 0, "found the $act handler in the omd_status template");
    my $start = rindex($omdc, '<button', $i);
    my $end   = index($omdc, '</button>', $i) + length('</button>');
    my $frag  = substr($omdc, $start, $end - $start);
# locate the per-service buttons by the template placeholder in the service
# value and the action label. The value placeholder and the action label must
# sit in the same tag (no '>' between them), so the ALL row with its static
# service name is skipped and the selection does not depend on how the service
# value is encoded
my $raw_svc = "svc $js_break $payload";
my %btn = (
    omd_start   => qr{(<button[^>]*service: '\[%[^>]*action: 'omd_start'[^>]*>.*?</button>)}s,
    omd_stop    => qr{(<button[^>]*service: '\[%[^>]*action: 'omd_stop'[^>]*>.*?</button>)}s,
    omd_restart => qr{(<button[^>]*service: '\[%[^>]*action: 'omd_restart'[^>]*>.*?</button>)}s,
);
for my $act (qw(omd_start omd_stop omd_restart)) {
    my($frag) = $omdc =~ $btn{$act};
    ok($frag, "found the $act button in the omd_status template");
>>>>>>> 2e4d90c595 (node-control: escape node-reported facts before rendering)
    # status 1: start and restart stay enabled, stop renders disabled
    my $h = render_frag($c, $frag, { s => { peer_key => 'k1' }, service => $raw_svc, status => 1 });
    is(js_data($h, qr/onclick="([^"]*)"/, qr/service: '((?:\\.|[^'\\])*)'/), $raw_svc,
       "$act service name round-trips as data");
}
