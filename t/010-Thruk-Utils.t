#!/usr/bin/env perl

use warnings;
use strict;
use Data::Dumper qw/Dumper/;
use Encode qw/is_utf8/;
use File::Temp qw/tempdir/;
use Test::More;
use utf8;

use Thruk::Base ();
use Thruk::Config 'noautoload';
use Thruk::Context ();
use Thruk::Utils::Encode ();
use Thruk::Utils::Filter ();
use Thruk::Utils::IO ();

BEGIN {
    plan skip_all => 'internal test only' if defined $ENV{'PLACK_TEST_EXTERNALSERVER_URI'};
    plan tests => 152;

    use lib('t');
    require TestUtils;
    import TestUtils;
}

undef $ENV{'THRUK_MODE'}; # do not die on backend errors

use_ok('Thruk');
use_ok('Thruk::Utils');
use_ok('Thruk::Utils::External');
use_ok('Thruk::Backend::Manager');
use_ok("Thruk::Controller::rest_v1");

subtest 'single filename ids' => sub {
    for my $id ('0', 'new', 'test.json', 'test..json', '2026-11-07-user_1.json') {
        ok(!Thruk::Base::check_for_nasty_filename($id), 'accepts '.$id);
    }
    for my $id (undef, '', [], {}, '.', '..', '.hidden', '/absolute', 'a/x.json',
                'a/../../secret.key', "a\n/../../secret.key", "bad\x00.json",
                'a[b]', 'a{b}', 'a$b', 'a`b', 'a&b', 'a|b', 'a<b', 'a;b') {
        ok(Thruk::Base::check_for_nasty_filename($id), 'rejects invalid id');
    }
    done_testing();
};

#########################
# sort
my $befor = [
  {a => 0, b => 'b', c => 2},
  {a => 3, b => 'a', c => 10},
  {a => 2, b => 'c', c => 7},
  {a => 0, b => 'c', c => 11},
];
my $sorted_by_a_exp = [
  {a => 0, b => 'b', c => 2},
  {a => 0, b => 'c', c => 11},
  {a => 2, b => 'c', c => 7},
  {a => 3, b => 'a', c => 10},
];
my $sorted_by_b_exp = [
  {a => 3, b => 'a', c => 10},
  {a => 0, b => 'b', c => 2},
  {a => 2, b => 'c', c => 7},
  {a => 0, b => 'c', c => 11},
];
my $sorted_by_c_exp = [
  {a => 0, b => 'b', c => 2},
  {a => 2, b => 'c', c => 7},
  {a => 3, b => 'a', c => 10},
  {a => 0, b => 'c', c => 11},
];
my $sorted_by_ba_exp = [
  {a => 3, b => 'a', c => 10},
  {a => 0, b => 'b', c => 2},
  {a => 0, b => 'c', c => 11},
  {a => 2, b => 'c', c => 7},
];
my $sorted_by_abc_exp = [
  {a => 0, b => 'b', c => 2},
  {a => 0, b => 'c', c => 11},
  {a => 2, b => 'c', c => 7},
  {a => 3, b => 'a', c => 10},
];
#########################
# initialize backend manager
use_ok 'Thruk::Backend::Pool';
my $p = Thruk::Backend::Pool->new();
isa_ok($p, 'Thruk::Backend::Pool');
use_ok 'Thruk::Backend::Manager';
my $b = Thruk::Backend::Manager->new($p);
isa_ok($b, 'Thruk::Backend::Manager');

my $c = TestUtils::get_c();
{
    no warnings qw/once redefine/;
    local *Thruk::Backend::Manager::get_services = sub {
        return [{ action_url_expanded => '', notes_url_expanded => '' }];
    };
    local *Thruk::Utils::get_fake_session = sub { die "unexpected graph export\n"; };
    my $image = eval { Thruk::Utils::get_perf_image($c, { host => 'test', service => 'check' }) };
    is($image, '', 'skip graph export for a service without a graph URL') or diag $@;
}

subtest 'report selfcheck uses stored cron schedules' => sub {
    require Thruk::Utils::SelfCheck;
    my $dir = tempdir(CLEANUP => 1);
    local $c->config->{'var_path'} = $dir;
    mkdir "$dir/reports" or die $!;
    my $file = "$dir/reports/2.rpt";
    my $report = { name => 'scheduled report', template => 'sla_report.tt', send_types => [{ type => 'cust', cust => '' }] };
    Thruk::Utils::IO::json_store($file, $report);
    my($rc) = Thruk::Utils::SelfCheck->self_check($c, 'reports');
    is($rc, 0, 'empty custom schedule is skipped');
    push @{$report->{'send_types'}}, { type => 'cust', cust => '5 1 *' };
    Thruk::Utils::IO::json_store($file, $report);
    my($status, $msg, $details) = Thruk::Utils::SelfCheck->self_check($c, 'reports');
    is($status, 2, 'invalid custom schedule makes selfcheck critical');
    is($msg, 'CRITICAL - reports', 'summary identifies the failed check');
    is($details, "Reports:\n  - $file: invalid cron schedule: expected five time fields\n\n", 'details show the file and reason without Perl diagnostics');
};

#########################
my $app = $c->app;
{
    my $c = Thruk::Context->new($app, {'PATH_INFO' => '/dummy-internal/'.__FILE__.':'.__LINE__});
    isa_ok($c, 'Thruk::Context');
    my $res1 = $c->sub_request('/r/thruk');
    is(ref $res1, 'HASH', 'got hash from sub_request');
    is($res1->{'rest_version'}, 1, 'got hash from sub_request with content') || diag(Dumper($res1));

    my $res2 = $c->sub_request('/r/thruk/reports');
    is(ref $res2, 'ARRAY', 'got array from sub_request') || diag(Dumper($res2));

    my $res3 = $c->sub_request('/r/thruk/sessions?columns=username&limit=1');
    is(ref $res3, 'ARRAY', 'got array from sub_request');
    is(scalar @{$res3}, 1, 'sending url parameters worked');
    is(scalar keys %{$res3->[0]}, 1, 'sending url parameters worked') || diag(Dumper($res3));
};

#########################
{
    $c->req->parameters({}); # reset parameters
    is_deeply($c->req->parameters, {}, 'no parameters initially');
    is_deeply([$c->req->parameter_keys()], [], 'no parameters initially');

    $c->req->parameters(['a' => '1', 'b' => '2', 'c' => '3']); # reset parameters
    is_deeply($c->req->parameters, {'a' => '1', 'b' => '2', 'c' => '3'}, 'parameters ok');
    is_deeply([$c->req->parameter_keys()], ['a', 'b', 'c'], 'parameter keys ok');
    $c->req->parameters->{'d'} = '4';
    delete $c->req->parameters->{'a'};
    $c->req->parameters->{'b'} = '';
    is_deeply($c->req->parameters, {'b' => '', 'c' => '3', 'd' => '4'}, 'parameters ok');
    is_deeply([$c->req->parameter_keys()], ['b', 'c', 'd'], 'parameter keys ok');
};

#########################
my $sorted_by_a = $b->sort_result($befor, { 'ASC' => 'a' });
is_deeply($sorted_by_a, $sorted_by_a_exp, 'sort by colum a');

my $sorted_by_b = $b->sort_result($befor, { 'ASC' => 'b'});
is_deeply($sorted_by_b, $sorted_by_b_exp, 'sort by colum b');

my $sorted_by_c = $b->sort_result($befor, { 'ASC' => 'c'});
is_deeply($sorted_by_c, $sorted_by_c_exp, 'sort by colum c');

my $sorted_by_ba = $b->sort_result($befor, { 'ASC' => ['b', 'a'] });
is_deeply($sorted_by_ba, $sorted_by_ba_exp, 'sort by colum b,a');

my $sorted_by_ba_reverse = $b->sort_result($befor, { 'DESC' => ['b', 'a'] });
my @sorted_by_ba_exp_reverse = reverse @{$sorted_by_ba_exp};
is_deeply($sorted_by_ba_reverse, \@sorted_by_ba_exp_reverse, 'sort by colum b,a reverse');

my $sorted_by_abc = $b->sort_result($befor, { 'ASC' => ['a','b','c'] });
is_deeply($sorted_by_abc, $sorted_by_abc_exp, 'sort by colum a,b,c');

#########################
# check sorting with case
my $befor_case = [
  {a => 'aAaZ', b => 1},
  {a => 'aaAY', b => 1},
  {a => 'aaaX', b => 1},
];
my $sorted_case = $b->sort_result($befor_case, { 'ASC' => ['a','b'] });
is_deeply($befor_case, $sorted_case, 'sort by colum case a,b');

{
    my $data = [ {a => 1}, {a => 2} ];
    # sort keys are data and not evaluated as code (GHSA-rjfp-vvx9-76vh)
    my $metachar = '$a->{a};system("id")';
    my $err = '';
    eval { $b->sort_result([ { $metachar => 1 }, { $metachar => 2 } ], { 'ASC' => $metachar }); 1 } or $err = $@;
    is($err, '', 'sort_result treats a metacharacter sort key as data');
    # reference keys are still rejected
    $err = '';
    eval { $b->sort_result($data, { 'ASC' => { a => 1 } }); 1 } or $err = $@;
    like($err, qr/invalid sort key/, 'sort_result rejects a reference sort key');
}

# sort keys stay data and must not be evaluated as code (GHSA-rjfp-vvx9-76vh)
{
    my $evil = '@{[die q(THRUK_SORT_EVAL_REACHED)]}';
    my $data = [ { $evil => 2, b => 2 }, { $evil => 1, b => 1 } ];

    my $err = '';
    eval { Thruk::Utils::sort_rows($data, [{ key => $evil, order => 'asc', numeric => 1 }]); 1 } or $err = $@;
    is($err, '', 'sort_rows does not evaluate a perl-interpolating sort key');
    my $sorted = Thruk::Utils::sort_rows($data, [{ key => $evil, order => 'asc', numeric => 1 }]);
    is_deeply([ map { $_->{$evil} } @{$sorted} ], [1, 2], 'sort_rows sorts a perl-interpolating key as data (asc)');
    $sorted = Thruk::Utils::sort_rows($data, [{ key => $evil, order => 'desc', numeric => 1 }]);
    is_deeply([ map { $_->{$evil} } @{$sorted} ], [2, 1], 'sort_rows sorts a perl-interpolating key as data (desc)');

    # the REST _apply_sort entry point must also treat such keys as data
    my($res, $c) = ctx_request('/thruk/main.html');
    $c->req->parameters({'sort' => $evil});
    my $rows = [ { $evil => 2 }, { $evil => 1 } ];
    my $err2 = '';
    eval { $rows = Thruk::Controller::rest_v1::_apply_sort($c, $rows); 1 } or $err2 = $@;
    is($err2, '', 'REST _apply_sort does not evaluate a perl-interpolating sort key');
    is_deeply([ map { $_->{$evil} } @{$rows} ], [1, 2], 'REST _apply_sort sorts a perl-interpolating key as data');
}

#########################
# sort by custom variable (cust__ sort key, resolves the value the table displays)
my $custvar_rows = sub {
    my($host_values) = @_;
    return [
        { host_name => 'h1', description => 's1',
          host_custom_variable_names => ['IMPACT'], host_custom_variable_values => [$host_values->[0]] },
        { host_name => 'h2', description => 's2',
          host_custom_variable_names => ['IMPACT'], host_custom_variable_values => [$host_values->[1]] },
        { host_name => 'h3', description => 's3',
          host_custom_variable_names => ['IMPACT'], host_custom_variable_values => [$host_values->[2]] },
    ];
};
my $custvar_asc = $b->sort_result($custvar_rows->(['a', 'b', 'a']), { 'ASC' => 'cust__IMPACT' });
is_deeply([ map { $_->{'host_name'} } @{$custvar_asc} ], [ 'h1', 'h3', 'h2' ], 'sort by custom variable ascending');
my $custvar_desc = $b->sort_result($custvar_rows->(['a', 'b', 'a']), { 'DESC' => 'cust__IMPACT' });
is_deeply([ map { $_->{'host_name'} } @{$custvar_desc} ], [ 'h2', 'h1', 'h3' ], 'sort by custom variable descending');

# the service value takes precedence over the host value. an explicit 0 or an
# empty service value does not fall back to the host value
my $custvar_mix = [
    { host_name => 'h1', description => 's1',
      custom_variable_names => ['IMPACT'], custom_variable_values => ['x'],
      host_custom_variable_names => ['IMPACT'], host_custom_variable_values => ['a'] },
    { host_name => 'h2', description => 's2',
      host_custom_variable_names => ['IMPACT'], host_custom_variable_values => ['b'] },
    { host_name => 'h3', description => 's3',
      custom_variable_names => ['IMPACT'], custom_variable_values => ['0'],
      host_custom_variable_names => ['IMPACT'], host_custom_variable_values => ['z'] },
    { host_name => 'h4', description => 's4',
      custom_variable_names => ['IMPACT'], custom_variable_values => [''],
      host_custom_variable_names => ['IMPACT'], host_custom_variable_values => ['y'] },
];
my $custvar_mix_asc = $b->sort_result($custvar_mix, { 'ASC' => 'cust__IMPACT' });
is_deeply([ map { $_->{'host_name'} } @{$custvar_mix_asc} ], [ 'h4', 'h3', 'h2', 'h1' ], 'service value wins, explicit 0 and empty value do not fall back');
my $custvar_mix_desc = $b->sort_result($custvar_mix, { 'DESC' => 'cust__IMPACT' });
is_deeply([ map { $_->{'host_name'} } @{$custvar_mix_desc} ], [ 'h1', 'h2', 'h3', 'h4' ], 'custom variable sort keeps precedence in descending order');

# a variable name with a leading underscore keeps it in the sort key
my $custvar_ul = $b->sort_result([
        { host_name => 'h1', description => 's1',
          host_custom_variable_names => ['_IMPACT'], host_custom_variable_values => ['b'] },
        { host_name => 'h2', description => 's2',
          host_custom_variable_names => ['_IMPACT'], host_custom_variable_values => ['a'] },
    ], { 'ASC' => 'cust___IMPACT' });
is_deeply([ map { $_->{'host_name'} } @{$custvar_ul} ], [ 'h2', 'h1' ], 'sort key keeps a leading underscore of the variable name');

# the controller builds the sort key. it must produce a cust__ key the sorter
# resolves, so the controller key and the sorter agree end to end
require Thruk::Controller::status;
my $custvar_cols = [
    { title => 'Host',   'field' => 'host_name', 'checked' => 1, sortby => 1 },
    { title => 'Impact', 'field' => 'cust_IMPACT', 'checked' => 1 },
];
my $custvar_sortoptions = {};
Thruk::Controller::status::_add_column_sort_options($custvar_sortoptions, $custvar_cols);
is_deeply($custvar_sortoptions->{10}->[0], ['cust__IMPACT'], 'controller generates the cust__ sort key');
my $custvar_ctrl_asc = $b->sort_result($custvar_rows->(['a', 'b', 'a']), { 'ASC' => $custvar_sortoptions->{10}->[0][0] });
is_deeply([ map { $_->{'host_name'} } @{$custvar_ctrl_asc} ], [ 'h1', 'h3', 'h2' ], 'controller key sorts ascending');
my $custvar_ctrl_desc = $b->sort_result($custvar_rows->(['a', 'b', 'a']), { 'DESC' => $custvar_sortoptions->{10}->[0][0] });
is_deeply([ map { $_->{'host_name'} } @{$custvar_ctrl_desc} ], [ 'h2', 'h1', 'h3' ], 'controller key sorts descending');

# a double-underscore variable name keeps the underscore in the controller key
my $custvar_dbl_cols = [
    { title => 'Impact', 'field' => 'cust__IMPACT', 'checked' => 1 },
];
my $custvar_dbl_opts = {};
Thruk::Controller::status::_add_column_sort_options($custvar_dbl_opts, $custvar_dbl_cols);
is_deeply($custvar_dbl_opts->{10}->[0][0], 'cust___IMPACT', 'controller key keeps a leading underscore of the variable name');

#########################
# the performance map sorts by number, even if the first service does not have the selected value
subtest 'performance map sorts performance data by number' => sub {
    my($res, $c) = ctx_request('/thruk/main.html');
    no warnings qw/once redefine/;
    local *Thruk::Utils::Status::do_filter = sub { return ([], []); };
    local *Thruk::Backend::Manager::get_services = sub {
        return [
            { host_name => 'h1', description => 'load', perf_data => 'load1=0.5' },
            { host_name => 'h2', description => 'disk', perf_data => 'used=900000000B time=9.5s' },
            { host_name => 'h3', description => 'disk', perf_data => 'used=1500000000B time=12.5s' },
            { host_name => 'h4', description => 'disk', perf_data => 'used=2000B time=9.9e-05s' },
        ];
    };
    for my $case (['used', 1, 'h1 h4 h2 h3'], ['used', 2, 'h3 h2 h4 h1'], ['time', 1, 'h1 h4 h2 h3']) {
        my($key, $type, $exp) = @{$case};
        $c->req->parameters({ sortoption => $key, sorttype => $type });
        Thruk::Controller::status::_process_perfmap_page($c);
        is(join(' ', map { $_->{'host_name'} } @{$c->stash->{'data'}}), $exp, 'sorted by '.$key.', type '.$type);
    }
    done_testing();
};

#########################
SKIP: {
    skip 'external tests', 16 if Thruk::Base->config->{'no_external_job_forks'};

    my($res, $c) = ctx_request('/thruk/main.html');
    my $contactgroups = $c->db->get_contactgroups_by_contact('thrukadmin');
    is(ref $contactgroups, 'HASH', 'get_contactgroups_by_contact(thrukadmin)');

    $contactgroups = $c->db->get_contactgroups_by_contact('nonexistant');
    is_deeply($contactgroups, {}, 'get_contactgroups_by_contact(nonexistant)');

    #########################
    use_ok('XML::Parser');

    my $escaped = Thruk::Utils::Filter::escape_xml("& <br> üöä?");
    my $p1 = XML::Parser->new();
    eval {
        $p1->parse('<data>'.$escaped.'</data>');
    };
    is("$@", "", "no XML::Parser errors");

    #########################
    # external cmd
    Thruk::Utils::External::cmd($c, { cmd => "sleep 1; echo 'test'; echo \"err\" >&2;", background => 1 });
    my $id = $c->stash->{'job_id'};
    isnt($id, undef, "got an id: ".$id);

    # wait for completion
    for(1..5) {
        last unless Thruk::Utils::External::is_running($c, $id);
        sleep(1);
    }

    is(Thruk::Utils::External::is_running($c, $id), 0, "job finished") or BAIL_OUT("$0: job did not finish");
    my($out, $err, $time, $dir) = Thruk::Utils::External::get_result($c, $id);

    is($out,  "test\n", "got result");
    is($err,  "err\n",  "got error");
    isnt($dir, undef,   "got dir");
    ok($time >=1,       "runtime >= 1 (".$time."s)") or diag(`ls -la $dir && cat $dir/*`);

    #########################
    # external perl
    Thruk::Utils::External::perl($c, { expr => "print STDERR 'blah'; print 'blub';", background => 1 });
    $id = $c->stash->{'job_id'};
    isnt($id, undef, "got an id");

    # wait for completion
    for(1..5) {
        last unless Thruk::Utils::External::is_running($c, $id);
        sleep(1);
    }

    is(Thruk::Utils::External::is_running($c, $id), 0, "job finished");
    ($out, $err, $time, $dir) = Thruk::Utils::External::get_result($c, $id);

    is($out,     "blub",  "got result for job: ".$id);
    is($err,     "blah",  "got error for job: ".$id);
    ok($time <=3,         "runtime <= 3seconds, (".$time.")");
    isnt($dir,   undef,   "got dir");
};

#########################

is(Thruk::Utils::version_compare('1.0',         '1.0'),     1, 'version_compare: 1.0 vs. 1.0');
is(Thruk::Utils::version_compare('1.0.0',       '1.0'),     1, 'version_compare: 1.0.0 vs. 1.0');
is(Thruk::Utils::version_compare('1.0',         '1.0.0'),   1, 'version_compare: 1.0 vs. 1.0.0');
is(Thruk::Utils::version_compare('1.0.0',       '1.0.1'),   0, 'version_compare: 1.0.0 vs. 1.0.1');
is(Thruk::Utils::version_compare('1.0.1',       '1.0.0'),   1, 'version_compare: 1.0.1 vs. 1.0.0');
is(Thruk::Utils::version_compare('1.0.0',       '1.0.1b1'), 0, 'version_compare: 1.0.0 vs. 1.0.1b1');
is(Thruk::Utils::version_compare('1.0.1b1',     '1.0.1b2'), 0, 'version_compare: 1.0.1b1 vs. 1.0.1b2');
is(Thruk::Utils::version_compare('2.0-shinken', '1.1.3'),   1, 'version_compare: 2.0-shinken vs. 1.1.3');
is(Thruk::Utils::version_compare('2.4.2',       '2.2.2'),   1, 'version_compare: 2.4.2 vs. 2.2.2');

#########################
{
my $str      = '$USER1$/test -a $ARG1$ -b $ARG2$ -c $HOSTNAME$';
my $macros   = {'$USER1$' => '/opt', '$ARG1$' => 'a', '$HOSTNAME$' => 'host' };
my($replaced,$rc) = $b->_get_replaced_string($str, $macros);
my $expected = '/opt/test -a a -b  -c host';
is($rc, 1, 'macro replacement with empty args succeeds');
is($replaced, $expected, 'macro replacement with empty args string');
};

#########################
# test recursive macros which should not be replaced
{
my $str      = 'x$ARG1$x';
my $macros   = {'$ARG1$' => '$HOST$ $ARG2$ $ARG3$', '$HOST$' => 'x'};
my($replaced,$rc) = $b->_get_replaced_string($str, $macros);
my $expected = 'xx $ARG2$ $ARG3$x';
is($rc, 1, 'macro replacement with empty args succeeds');
is($replaced, $expected, 'macro replacement with empty args string');
};

#########################
# a doubled dollar is an escaped dollar sign, no macro starts there
{
my $str      = 'x$ARG1$x $$HOST$$ $$$HOST$';
my $macros   = {'$ARG1$' => q{'$$HOST$$'}, '$HOST$' => 'x'};
my($replaced,$rc) = $b->_get_replaced_string($str, $macros);
my $expected = q{x'$$HOST$$'x $$HOST$$ $$x};
is($rc, 1, 'macro replacement with escaped dollar succeeds');
is($replaced, $expected, 'macro replacement with escaped dollar string');
};

#########################
# utf8 encoding
my $teststring = 'test';
my $encoded    = $teststring;
$encoded       = Thruk::Utils::Encode::ensure_utf8($encoded);
is($encoded, $teststring, 'ensure utf8 test');
ok(is_utf8($encoded), 'is_utf8 test');

$teststring = 'testä';
$encoded    = $teststring;
$encoded    = Thruk::Utils::Encode::ensure_utf8($encoded);
is($encoded, 'test'.chr(228), 'ensure utf8 testae');
ok(is_utf8($encoded), 'is_utf8 testae');

$teststring ='test€';
$encoded    = $teststring;
$encoded    = Thruk::Utils::Encode::ensure_utf8($encoded);
is($encoded, "test\x{20ac}", 'ensure utf8 testeuro');
ok(is_utf8($encoded), 'is_utf8 testeuro');

$teststring = "test\x{20ac}";
$encoded    = $teststring;
$encoded    = Thruk::Utils::Encode::ensure_utf8($encoded);
is($encoded, "test\x{20ac}", 'ensure utf8 test20ac');
ok(is_utf8($encoded), 'is_utf8 test20ac');

#########################
my $uri;
my($res, $context) = TestUtils::ctx_request('/thruk/main.html');
$c = $context;
$uri = Thruk::Utils::Filter::uri_with($c, {});
is($uri, 'main.html', 'uri_with without params');

$uri = Thruk::Utils::Filter::uri_with($c, { a => 1, b => 2, c => 3});
is($uri, 'main.html?a=1&amp;b=2&amp;c=3', 'uri_with with 3 params');

$uri = Thruk::Utils::Filter::uri_with($c, { a => 1, b => undef, c => 'undef'});
is($uri, 'main.html?a=1', 'uri_with with undef params');

($res, $context) = TestUtils::ctx_request('/thruk/main.html?a=1&b=2&c=3&a=4');
$c = $context;

my $param_exp = {a=>[1,4], b => 2, c => 3};
is_deeply($c->req->parameters, $param_exp, 'got array parameters');

$param_exp = {a=>[1,4], b => 2, c => 3};
is_deeply($c->req->query_parameters, $param_exp, 'got array query parameters');

$uri = Thruk::Utils::Filter::uri_with($c, {});
is($uri, 'main.html?a=1&amp;b=2&amp;c=3&amp;a=4', 'uri_with with existing params');

$uri = Thruk::Utils::Filter::full_uri($c);
is($uri, '/thruk/main.html?a=1&amp;b=2&amp;c=3&amp;a=4', 'full_uri with existing params');

$uri = Thruk::Utils::Filter::short_uri($c);
is($uri, 'main.html?a=1&amp;b=2&amp;c=3&amp;a=4', 'short_uri with existing params');

$uri = Thruk::Utils::Filter::uri_with($c, { d => 5 });
is($uri, 'main.html?a=1&amp;b=2&amp;c=3&amp;a=4&amp;d=5', 'uri_with with added params');

$uri = Thruk::Utils::Filter::uri_with($c, { b => 5 });
is($uri, 'main.html?a=1&amp;b=5&amp;c=3&amp;a=4', 'uri_with with replaced params');

#########################
my $args = Thruk::Utils::Filter::as_url_arg('blah=&blub"');
is($args, 'blah%3D%26blub%22', 'as_url_arg');

#########################
Thruk::Utils::set_message($c, 'fail_message', "test_error");

my $exp_cookie = {'value' => 'fail_message~~test_error', 'path' => '/thruk/', 'samesite' => 'lax', 'httponly' => 0 };
is_deeply($c->res->{'cookies'}->{'thruk_message'}, $exp_cookie, 'get_message cookie');

my @msg = Thruk::Utils::Filter::get_message($c);
my $exp = ['fail_message', 'test_error', 0];
is_deeply(\@msg, $exp, 'get_message');

is($c->res->{'cookies'}->{'thruk_message'}, undef, 'get_message cookie after');

#########################
my $locations = [
    ["http://localhost/thruk",              "localhost:80"],
    ["https://localhost/thruk",             "localhost:443"],
    ["http://localhost:80/thruk",           "localhost:80"],
    ["https://localhost:80/thruk",          "localhost:80"],
    ["http://localhost:81/thruk",           "localhost:81"],
    ["https://localhost:81/thruk",          "localhost:81"],
    ["http://some.other.host/thruk",        "some.other.host:80"],
    ["http://some.other.host:8000/thruk",   "some.other.host:8000"],
];
for my $l (@{$locations}) {
    is(Thruk::Utils::CookieAuth::get_netloc($l->[0]), $l->[1], "get_netloc for ".$l->[0]." is ".$l->[1]);
}

#########################
# wildcard expansion
is('',          Thruk::Utils::convert_wildcards_to_regex(''), 'empty wildcard');
is('.*',        Thruk::Utils::convert_wildcards_to_regex('*'), 'simple wildcard');
is('.*',        Thruk::Utils::convert_wildcards_to_regex('.*'), 'regex wildcard');
is('a*',        Thruk::Utils::convert_wildcards_to_regex('a*'), 'letter wildcard');
is('a+',        Thruk::Utils::convert_wildcards_to_regex('a+'), 'normal regex 1');
is('^a(b|c)d*', Thruk::Utils::convert_wildcards_to_regex('^a(b|c)d*'), 'normal regex 2');

#########################
my $absolute_urls = [
    [ 'https://127.0.0.1:60443/demo/thruk/', '/demo/thruk/cgi-bin/extinfo.cgi',  'https://127.0.0.1:60443/demo/thruk/cgi-bin/extinfo.cgi'],
    [ 'https://127.0.0.1:60443/demo/thruk/', '/demo/pnp4nagios/index.php/popup', 'https://127.0.0.1:60443/demo/pnp4nagios/index.php/popup' ],
    [ '/thruk/cgi-bin/status.cgi?host=all',  '/demo/logos/linux40.png',          '/demo/logos/linux40.png' ],
];
for my $urls (@{$absolute_urls}) {
    local $ENV{'OMD_ROOT'} = '/omd/sites/demo';
    local $ENV{'OMD_SITE'} = 'demo';
    my $got = Thruk::Utils::absolute_url($urls->[0], $urls->[1],1);
    is($got, $urls-> [2], "absolute_url from ".$urls->[0]." and ".$urls->[1])
}

#########################
# test custom variables
{
    my $show_custom_vars = ["A*"];
    is(Thruk::Utils::check_custom_var_list("_ABC", $show_custom_vars),     1, "check_custom_var_list I");
    is(Thruk::Utils::check_custom_var_list("_DEF", $show_custom_vars), undef, "check_custom_var_list II");
    is(Thruk::Utils::check_custom_var_list("_HOSTABD", $show_custom_vars), undef, "check_custom_var_list III");
    is(Thruk::Utils::check_custom_var_list("_HOSTDEF", $show_custom_vars), undef, "check_custom_var_list III");
};

{
    my $show_custom_vars = ["*"];
    is(Thruk::Utils::check_custom_var_list("_ABC", $show_custom_vars),     1, "check_custom_var_list IV");
    is(Thruk::Utils::check_custom_var_list("_DEF", $show_custom_vars),     1, "check_custom_var_list V");
    is(Thruk::Utils::check_custom_var_list("_HOSTABD", $show_custom_vars), undef, "check_custom_var_list VI");
    is(Thruk::Utils::check_custom_var_list("_HOSTDEF", $show_custom_vars), undef, "check_custom_var_list VII");
};

{
    my $show_custom_vars = ["A*", "HOST*"];
    is(Thruk::Utils::check_custom_var_list("_ABC", $show_custom_vars),     1, "check_custom_var_list VIII");
    is(Thruk::Utils::check_custom_var_list("_DEF", $show_custom_vars),undef , "check_custom_var_list IIX");
    is(Thruk::Utils::check_custom_var_list("_HOSTABD", $show_custom_vars), 1, "check_custom_var_list IX");
    is(Thruk::Utils::check_custom_var_list("_HOSTDEF", $show_custom_vars), 1, "check_custom_var_list X");
};

#########################
# test array functions
my $chunks = Thruk::Utils::array_chunk([1..100], 5);
is(scalar @{$chunks}, 5, "array_chunk returns 5 chunks");
is(scalar @{$chunks->[0]}, 20, "array_chunk returns evenly sized chunks");

$chunks = Thruk::Utils::array_chunk([1..100], 150);
is(scalar @{$chunks}, 100, "array_chunk returns 100 chunks");
is(scalar @{$chunks->[0]}, 1, "array_chunk returns evenly sized chunks");

$chunks = Thruk::Utils::array_chunk_fixed_size([1..100], 50);
is(scalar @{$chunks}, 2, "array_chunk_fixed_size returns 2 chunks");
is(scalar @{$chunks->[0]}, 50, "array_chunk_fixed_size returns fixed sized chunks");

$chunks = Thruk::Utils::array_chunk_fixed_size([1..100], 3);
is(scalar @{$chunks}, 34, "array_chunk_fixed_size returns 34 chunks");
is(scalar @{$chunks->[0]}, 3, "array_chunk_fixed_size returns fixed sized chunks");
is(scalar @{$chunks->[33]}, 1, "array_chunk_fixed_size returns fixed sized chunks");

#########################
{
    local $ENV{'THRUK_CONFIG'} = 't/data/number_lists';
    my $config = Thruk::Config::set_config_env();
    $app->{config} = $config;
    my $c = Thruk::Context->new($app, {'PATH_INFO' => '/dummy-internal/'.__FILE__.':'.__LINE__});
    is(Thruk::Utils::command_disabled($c, 0), 1, "0 is disabled");
    is(Thruk::Utils::command_disabled($c, 3), 1, "3 is disabled");
    is(Thruk::Utils::command_disabled($c, 5), 0, "5 is enabled");
    is(Thruk::Utils::command_disabled($c, -1), 0, "commands without number are enabled");

    # a command without number counts as 999
    local $config->{'command_disabled'} = ['0-6,8-95,97-999'];
    $c = Thruk::Context->new($app, {'PATH_INFO' => '/dummy-internal/'.__FILE__.':'.__LINE__});
    is(Thruk::Utils::command_disabled($c, 7), 0, "7 is enabled");
    is(Thruk::Utils::command_disabled($c, -1), 1, "commands without number are disabled by 999");

    local $config->{'command_disabled'} = [];
    local $config->{'command_enabled'}  = ['55,56'];
    $c = Thruk::Context->new($app, {'PATH_INFO' => '/dummy-internal/'.__FILE__.':'.__LINE__});
    is(Thruk::Utils::command_disabled($c, 55), 0, "55 is enabled");
    is(Thruk::Utils::command_disabled($c, 78), 1, "78 is not enabled");
    is(Thruk::Utils::command_disabled($c, -1), 1, "commands without number are not enabled");
};

#########################
subtest 'cron entries from param validate cron fields' => sub {
    # field values reach the cron file via get_cron_time_entry() without
    # further validation; anything that is not a plain cron component must
    # be refused before it can break out into a second, complete crontab
    # entry (command execution)
    my $params = {
        'send_type_1'     => 'day',
        'send_hour_1'     => '3',
        'send_minute_1'   => '* * * * * /usr/bin/id > /tmp/x',
        'send_cust_1'     => '0 1 * * 1',
    };
    my $entries = eval { Thruk::Utils::get_cron_entries_from_param($params) };
    ok($@, 'shell metacharacters in send_minute are refused');
    like($@, qr/send_minute_1/, 'error names the field');

    $params->{'send_minute_1'} = '15'."\r\n";
    delete $params->{'send_cust_1'};
    $entries = eval { Thruk::Utils::get_cron_entries_from_param($params) };
    ok($@, 'CR/LF in send_minute are refused');

    $params->{'send_minute_1'} = '15';
    $params->{'week_day_1'}    = ['1', '3;id'];
    $entries = eval { Thruk::Utils::get_cron_entries_from_param($params) };
    ok($@, 'shell metacharacters in week_day are refused');
    like($@, qr/week_day_1/, 'error names the field');

    my $ok_params = {
        'send_type_1'     => 'day',
        'send_hour_1'     => '3',
        'send_minute_1'   => '0',
        'week_day_1'      => ['1', '3'],
        'send_type_2'     => 'cust',
        'send_cust_2'     => '0 1 * * 1',
        'send_type_3'     => 'cust',
        'send_cust_3'     => '',
        'send_type_4'     => 'week',
        'week_day_4'      => '',
    };
    $entries = Thruk::Utils::get_cron_entries_from_param($ok_params);
    is(scalar @{$entries}, 2, 'normal entries are kept');
    ok(!defined Thruk::Utils::get_cron_time_entry({ type => 'week', week_day => '' }), 'weekly schedule with no weekdays is skipped');
    like(Thruk::Utils::get_cron_time_entry({ type => 'week', hour => 9, minute => 0, week_day => '0' }),
         qr/^\s*0\s+9\s+\*\s+\*\s+0$/, 'Sunday alone is a valid selection');
    ok(!defined Thruk::Utils::get_cron_time_entry({ type => 'cust', cust => '' }), 'empty stored custom schedule is skipped');
    is(Thruk::Utils::get_cron_time_entry($entries->[0]), " 0  3  *  *  *", 'day entry expands');
    is(Thruk::Utils::get_cron_time_entry($entries->[1]), '0 1 * * 1', 'cust entry expands');
    for my $minute ('0 1', "0\t1") {
        eval { Thruk::Utils::get_cron_time_entry({ type => 'day', minute => $minute, hour => '3' }, '/reports/7.rpt') };
        like($@, qr{^/reports/7\.rpt: invalid cron schedule: expected five time fields}, 'extra schedule field identifies the source file');
    }
    eval { Thruk::Utils::get_cron_time_entry({ type => 'cust', cust => '@daily 1 2 3 4' }) };
    like($@, qr/invalid character/, 'cron shorthand is not a time field');
    like(Thruk::Utils::get_cron_time_entry({ type => 'monthday', minute => 0, hour => 3, month_day => '1st_Monday' }),
         qr/^\s*0\s+3\s+\*\s+\*\s+1\s+\[/, 'monthly day check follows the five time fields');
    done_testing();
};

#########################
my $testparams = {
  'credential' => 'secret',
  "options" => {
    'credential' => 'secret'
  },
  'CSRFtoken' => "secret",
  "test" => { 'credential' => 'secret' },
  'data' => '{"credential": "secret", ', # json encoded string
};
my $dump       = Thruk::Utils::dump_params($testparams);
unlike($dump, "/secret/", "dump contains no secrets");

$dump          = Thruk::Utils::dump_params($testparams, undef, 0);
unlike($dump, "/secret/", "dump contains no secrets");
