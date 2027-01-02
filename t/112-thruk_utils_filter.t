use warnings;
use strict;
use Test::More;
use utf8;

plan tests => 60;

BEGIN {
    use lib('t');
    require TestUtils;
    import TestUtils;
}

use_ok('Thruk::Utils::Filter');

###########################################################
{
    my $txt = 'pl=4.5%;10;20;0;100';
    ok(1, "parsing: ".$txt);
    my($data, $has_parents, $has_warn, $has_crit, $has_min, $has_max) = Thruk::Utils::Filter::split_perfdata($txt);
    is($has_parents, 0, "no parents");
    is($has_warn, 1, "has warnings");
    is($has_crit, 1, "has crit");
    is($has_min, 1, "has min");
    is($has_max, 1, "has max");
    is(scalar @{$data}, 1, "found 1 perf label");
    is($data->[0]->{'name'}, 'pl', "parsed name");
    is($data->[0]->{'value'}, '4.5', "parsed value");
    is($data->[0]->{'unit'}, '%', "parsed unit");
};

###########################################################
{
    my $txt = 'beans=100;50:;:100;0;100 caches=90;50:;:100;0;100';
    ok(1, "parsing: ".$txt);
    my($data, $has_parents, $has_warn, $has_crit, $has_min, $has_max) = Thruk::Utils::Filter::split_perfdata($txt);
    is($has_parents, 0, "no parents");
    is($has_warn, 1, "has warnings");
    is($has_crit, 1, "has crit");
    is($has_min, 1, "has min");
    is($has_max, 1, "has max");
    is(scalar @{$data}, 2, "found 2 perf label");
    is($data->[0]->{'name'}, 'beans', "parsed name");
    is($data->[0]->{'value'}, '100', "parsed value");
    is($data->[0]->{'unit'}, '', "parsed unit");
};

###########################################################
{
    my $txt = '::1rtmin=0.123ms;;;;';
    ok(1, "parsing: ".$txt);
    my($data, $has_parents, $has_warn, $has_crit, $has_min, $has_max) = Thruk::Utils::Filter::split_perfdata($txt);
    is($has_parents, 1, "has parents");
    is($has_warn, 0, "has warnings");
    is($has_crit, 0, "has crit");
    is($has_min, 0, "has min");
    is($has_max, 0, "has max");
    is(scalar @{$data}, 1, "found 1 perf label");
    is($data->[0]->{'name'}, 'rtmin', "parsed name");
    is($data->[0]->{'value'}, '0.123', "parsed value");
    is($data->[0]->{'unit'}, 'ms', "parsed unit");
};

###########################################################
{
    my $txt = 'rta=U;;;;';
    ok(1, "parsing: ".$txt);
    my($data, $has_parents, $has_warn, $has_crit, $has_min, $has_max) = Thruk::Utils::Filter::split_perfdata($txt);
    is($has_parents, 0, "no parents");
    is($has_warn, 0, "has warnings");
    is($has_crit, 0, "has crit");
    is($has_min, 0, "has min");
    is($has_max, 0, "has max");
    is(scalar @{$data}, 1, "found 1 perf label");
    is($data->[0]->{'name'}, 'rta', "parsed name");
    is($data->[0]->{'value'}, 'U', "parsed value");
    is($data->[0]->{'unit'}, '', "parsed unit");
};

###########################################################
{
    my $txt = 'a used=2;:2;:10;1;4 b used=3;:2;:10;1;4c used=4;:2;:10;1;4 [additional information goes here=0] d used=5;:2;:10;1;4 [alternative_command] ';
    ok(1, "parsing: ".$txt);
    my($data, $has_parents, $has_warn, $has_crit, $has_min, $has_max) = Thruk::Utils::Filter::split_perfdata($txt);
    is($has_parents, 0, "no parents");
    is($has_warn, 1, "has warnings");
    is($has_crit, 1, "has crit");
    is($has_min, 1, "has min");
    is($has_max, 1, "has max");
    is(scalar @{$data}, 4, "found 2 perf label");

    my $exp  = [
        {"name" => "a used", "orig" => "a used=2;:2;:10;1;4", "value" => 2, "unit" => "", warn => ":2", crit => ":10", parent => "", "min" => 1, "max" => 4},
        {"name" => "b used", "orig" => "b used=3;:2;:10;1;4", "value" => 3, "unit" => "", warn => ":2", crit => ":10", parent => "", "min" => 1, "max" => 4},
        {"name" => "c used", "orig" => "c used=4;:2;:10;1;4", "value" => 4, "unit" => "", warn => ":2", crit => ":10", parent => "", "min" => 1, "max" => 4},
        {"name" => "d used", "orig" => "d used=5;:2;:10;1;4", "value" => 5, "unit" => "", warn => ":2", crit => ":10", parent => "", "min" => 1, "max" => 4},
    ];

    is_deeply($data, $exp, "parsed perf data is ok");
};

###########################################################
{
    my $txt = "'offset'=4.2e-05ms;-3e2:3E2;\@6e-05:1;1e-9;2e+1 'rate'=-5E-6 'size'=3EB;5";
    my($data) = Thruk::Utils::Filter::split_perfdata($txt);
    my $exp  = [
        {"name" => "offset", "orig" => "'offset'=4.2e-05ms;-3e2:3E2;\@6e-05:1;1e-9;2e+1", "value" => 4.2e-05, "unit" => "ms", warn => "-3e2:3E2", crit => "\@6e-05:1", parent => "", "min" => 1e-9, "max" => 20},
        {"name" => "rate", "orig" => "'rate'=-5E-6", "value" => -5e-06, "unit" => "", warn => "", crit => "", parent => "", "min" => "", "max" => ""},
        {"name" => "size", "orig" => "'size'=3EB;5", "value" => 3, "unit" => "EB", warn => 5, crit => "", parent => "", "min" => "", "max" => ""},
    ];
    is_deeply($data, $exp, "parsed perf data with exponents");
    is(Thruk::Utils::Filter::format_perf_number($data->[0]->{'value'}, 'ms', 1), '4.2e-05ms', "small numbers keep their unit");
    is(Thruk::Utils::Filter::format_perf_number(1.5e+18, 'ns', 1), '1.5e+18ns', "large numbers keep their decimals");
};

###########################################################
{
    # the result is html escaped text, existing escapes are escaped again
    is(Thruk::Utils::Filter::escape_js(q{<b>a&b</b>}), q{&lt;b&gt;a&amp;b&lt;/b&gt;}, "escape_js escapes html");
    is(Thruk::Utils::Filter::escape_js(q{&lt;img src=x&gt; &quot;}), q{&amp;lt;img src=x&amp;gt; &amp;quot;}, "escape_js does not revert existing escapes");
    # quotes and backslashes have a backslash in front, because event handler attributes decode the entities
    is(Thruk::Utils::Filter::escape_js(q{load'-alert(1)-'}), q{load\&#39;-alert(1)-\&#39;}, "escape_js escapes single quotes");
    is(Thruk::Utils::Filter::escape_js(q{a"b}), q{a\&quot;b}, "escape_js escapes double quotes");
    is(Thruk::Utils::Filter::escape_js(q{disk C:\\}), q{disk C:\&#92;}, "escape_js escapes backslashes");
};

###########################################################
{
    is(Thruk::Utils::Filter::_replace_dollars('$1-$2-$3-$4', '$2', '$3', 'c'), '$2-$3-c-$4', "replaced text is not expanded again");

    my $c = TestUtils::get_c();
    local $c->config->{'copy_paste_link'} = ['(run command: )(.*?)( \\))'];
    my $button = '<button class="inline iconOnly px-1 copy_button" onclick="copyCode(event, \'%s\'); return false;"><i class="uil uil-copy" title="Copy to clipboard"></i></button>';
    is(Thruk::Utils::Filter::replace_copy_paste(Thruk::Utils::Filter::escape_html(q{OK (run command: echo "it's" > c:\\tmp )})),
        'OK (run command: echo &quot;it&#39;s&quot; &gt; c:\\tmp '.sprintf($button, 'echo &amp;quot;it&amp;#39;s&amp;quot; &amp;gt; c:\\&#92;tmp').' )',
        "replace_copy_paste adds copy button");
    is(Thruk::Utils::Filter::replace_copy_paste(Thruk::Utils::Filter::escape_html(q{CRITICAL (run command: $3<img src=x onerror=alert(1)> )})),
        'CRITICAL (run command: $3&lt;img src=x onerror=alert(1)&gt; '.sprintf($button, '$3&amp;lt;img src=x onerror=alert(1)&amp;gt;').' )',
        "replace_copy_paste keeps plugin output escaped");
};

###########################################################
