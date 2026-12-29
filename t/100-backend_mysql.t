use warnings;
use strict;
use Data::Dumper;
use Test::More tests => 84;

$Data::Dumper::Sortkeys = 1;

use_ok('Thruk::Backend::Provider::Mysql');

my $m = Thruk::Backend::Provider::Mysql->new({options => {peer => 'mysql://test:test@host:3306/dbname', peer_key => 'abcd'}});
isa_ok($m, 'Thruk::Backend::Provider::Mysql');
$m->{'mysql'} = bless {}, 'TestMysqlDBH';

#####################################################################
# test some connection examples
my $connection_strings = [
    'mysql://test:test@host:3306/dbname' => {
        'dbhost' => 'host',
        'dbport' => '3306',
        'dbname' => 'dbname',
        'dbuser' => 'test',
        'dbpass' => 'test',
    },
    'mysql://test@host:3306/dbname' => {
        'dbhost' => 'host',
        'dbport' => '3306',
        'dbname' => 'dbname',
        'dbuser' => 'test',
        'dbpass' => '',
    },
    'mysql://test:test@host/dbname' => {
        'dbhost' => 'host',
        'dbport' => '',
        'dbname' => 'dbname',
        'dbuser' => 'test',
        'dbpass' => 'test',
    },
    'mysql://test@host/dbname' => {
        'dbhost' => 'host',
        'dbport' => '',
        'dbname' => 'dbname',
        'dbuser' => 'test',
        'dbpass' => '',
    },
    'mysql://test:test@/tmp/mysql.sock/dbname' => {
        'dbhost' => 'localhost',
        'dbsock' => '/tmp/mysql.sock',
        'dbport' => '',
        'dbname' => 'dbname',
        'dbuser' => 'test',
        'dbpass' => 'test',
    },
    'mysql://test@/tmp/mysql.sock/dbname' => {
        'dbsock' => '/tmp/mysql.sock',
        'dbhost' => 'localhost',
        'dbport' => '',
        'dbname' => 'dbname',
        'dbuser' => 'test',
        'dbpass' => '',
    }
];
my $x = 0;
while($x < scalar @{$connection_strings}) {
    my $con = $connection_strings->[$x];
    my $exp = $connection_strings->[$x+1];
    ok($con, $con);
    my $m   = Thruk::Backend::Provider::Mysql->new({options => {peer => $con, peer_key => 'abcd'}});
    isa_ok($m, 'Thruk::Backend::Provider::Mysql');
    for my $key (sort keys %{$exp}) {
        is($m->{$key}, $exp->{$key}, $key.' config');
    }
    $x = $x + 2;
}

#####################################################################
test_filter(
    'empty list',
    [],  # input
    "",  # expected
);

#####################################################################
test_filter(
    'simple match',
    [{ 'name' => 'test' }],  # input
    " WHERE name = <quoted:test>",  # expected
);

#####################################################################
test_filter(
    'cascaded match',
    [{ 'name' => { '=' => 'test' }}], # input
    " WHERE name = <quoted:test>",    # expected
);

#####################################################################
test_filter(
    'regular expression',
    [{ 'name' => { '~~' => 'no_worker' } }],  # input
    " WHERE name RLIKE <quoted:no_worker>",    # expected
);

#####################################################################
test_filter(
    'regular expression II',
    [{ type => { '~' => '^(HOST|SERVICE) ALERT$' } }],  # input
    " WHERE type RLIKE <quoted:^(HOST|SERVICE) ALERT\$>", # expected
);

#####################################################################
test_filter(
    'negate regular expression',
    [{ 'name' => { '!~~' => 'no_worker' } }],    # input
    " WHERE name NOT RLIKE <quoted:no_worker>",  # expected
);

#####################################################################
test_filter(
    'in list',
    [[{ '-or' => { 'groups' => { '>=' => [ 'no_worker' ] } } }]],
    " WHERE groups = <quoted:no_worker>",
);

#####################################################################
test_filter(
    'in list 2',
    [[{ '-or' => { 'groups' => { '>=' => [ 'g1', 'g2' ] } } }]],
    " WHERE (groups = <quoted:g1> OR groups = <quoted:g2>)",
);

#####################################################################
test_filter(
    'not in list',
    [ { 'groups' => { '!>=' => 'no_worker' } } ],
    " WHERE groups != <quoted:no_worker>",
);

#####################################################################
test_filter(
    'list or',
    [{ '-or' => [ 'host_name', { '=' => 'child' },
                  'host_alias', { '=' => 'child' },
                  'host_address', { '=' => 'child' }
                ]
    }],
    " WHERE (host_name = <quoted:child> OR host_alias = <quoted:child> OR host_address = <quoted:child>)",
);

#####################################################################
test_filter(
    'list or',
    [{ '-and' => [ 'last_state_change', { '!=' => 0 },
                   'last_state_change', { '>=' => 1336941620 }
                 ]
    }],
    " WHERE (last_state_change != 0 AND last_state_change >= 1336941620)",
);

#####################################################################
test_filter(
    'simple and',
    [ { 'description' => 'service', 'host_name' => 'host' } ],
    " WHERE (description = <quoted:service> AND host_name = <quoted:host>)",
);

#####################################################################
test_filter(
    'advanced list',
    [{ 'host_name' => 'child' },
     { 'host_alias' => 'child' },
     { 'host_address' => 'child'}
    ],
    " WHERE (host_name = <quoted:child> AND host_alias = <quoted:child> AND host_address = <quoted:child>)",
);

#####################################################################
test_filter(
    'scalar list',
    [ 'name', 'child' ],
    " WHERE name = <quoted:child>",
);

#####################################################################
test_filter(
    'in list',
    [ { 'groups' => { '>=' => 'test' } } ],
    " WHERE groups IN (<quoted:test>)",
);

#####################################################################
test_filter(
    'hash list',
    [{ '-or' => [ { 'service_description' => { '!=' => undef } }, { 'service_description' => undef } ] }, 'service_description', undef ],
    " WHERE ((service_description IS NOT NULL OR service_description IS NULL) AND service_description IS NULL)"
);

#####################################################################
test_filter(
    'scalar list',
    [ 'type', undef ],
    " WHERE type IS NULL",
);

#####################################################################
test_filter(
    'scalar list',
    [ { 'type' => { '!=' => undef } } ],
    " WHERE type IS NOT NULL",
);

#####################################################################
test_filter(
    'hash list',
    { '-and' => { 'state' => 1, 'has_been_checked' => 1 } },
    ' WHERE (has_been_checked = 1 AND state = 1)'
);

#####################################################################
test_filter(
    'undef in list',
    { '-and' => [ { 'type' => 'SERVICE ALERT' }, undef ] },
    " WHERE type = <quoted:SERVICE ALERT>"
);

#####################################################################
test_filter(
    'tripple filter',
    { '-and' => [ { 'type' => 'SERVICE ALERT' }, { 'service_description' => { '!=' => undef },   'state' => 1 } ] },
    " WHERE (type = <quoted:SERVICE ALERT> AND (service_description IS NOT NULL AND state = 1))"
);

#####################################################################
test_filter(
    'joined lists',
    { '-or' => [
                 [
                   { 'type' => 'HOST ALERT' },
                   { 'state_type' => { '=' => 'HARD' } }
                 ],
                 [
                   { 'type' => 'INITIAL HOST STATE' },
                   { 'state_type' => { '=' => 'HARD' } }
                 ],
               ]
    },
   " WHERE ((type = <quoted:HOST ALERT> AND state_type = <quoted:HARD>) OR (type = <quoted:INITIAL HOST STATE> AND state_type = <quoted:HARD>))"
);

#####################################################################
test_filter(
    'time filter',
    [{ '-and' => [
        { 'time' => { '>=' => 1524053699 } },
        { 'time' => { '<' => 1524140099 } }
      ]
    }],
    " WHERE (time >= 1524053699 AND time < 1524140099)",
);

#####################################################################
test_filter(
    'undef list filter',
    [undef, [
        { 'time' => { '>=' => 1524053699 } },
        { 'time' => { '<' => 1524140099 } }
      ]
    ],
    " WHERE (time >= 1524053699 AND time < 1524140099)",
);

#####################################################################
test_filter(
    'undef hash filter',
    [undef,
     { 'time' => { '>=' => 1524053699 } },
    ],
    " WHERE time >= 1524053699",
);

#####################################################################
test_filter(
    'all hosts filter',
    [{ '-and' => [
        { 'host_name'   => { '~~' => '.*' } },
        { 'description' => 'http' }
    ]}],
    " WHERE (host_name RLIKE <quoted:.*> AND description = <quoted:http>)",
);

#####################################################################
$m->{'query_meta'} = {
    'prefix'      => 'test',
    'host_lookup' => { 'localhost' => 1 },
};
test_filter(
    'host id filter',
    [{ '-and' => [
        { 'host_name'   => { '=' => 'localhost' } },
        { 'description' => 'http' }
    ]}],
    " WHERE (l.host_id = 1 AND description = <quoted:http>)",
);
test_filter(
    'host id filter2',
    [{ '-and' => [
        { 'host_name'   => 'localhost' },
        { 'description' => 'http' }
    ]}],
    " WHERE (l.host_id = 1 AND description = <quoted:http>)",
);
test_filter(
    'host id filter3',
    [{ 'host_name' => 'localhost' }],
    " WHERE l.host_id = 1",
);

#####################################################################
test_filter(
    'backslash before quote',
    [{ 'message' => "\\' OR 1=1 -- " }],
    " WHERE message = <quoted:\\' OR 1=1 -- >",
);
test_filter(
    'backslash before quote in regular expression',
    [{ 'message' => { '~' => "\\' OR 1=1 -- " } }],
    " WHERE message RLIKE <quoted:\\' OR 1=1 -- >",
);
test_filter(
    'numeric line is not a number',
    [{ 'message' => "1\nOR 1=1" }],
    " WHERE message = <quoted:1\nOR 1=1>",
);

#####################################################################
# only values are quoted: sql text as column, operator or bare string must be refused
test_filter_error(
    'sql in column name',
    [{ 'class' => 1 }, { "time = 0) UNION SELECT 1 -- " => 'x' }],
);
test_filter_error(
    'sql in column name from scalar list',
    [{ 'class' => [ '= 1 OR 2 = 2) -- ', 'x' ] }],
);
test_filter_error(
    'unknown operator',
    [{ 'message' => { '= 1 OR 1 = 1 -- ' => 1 } }],
);
test_filter_error(
    'list as operator',
    [{ 'sleep' => { '-or' => [ { 'class' => 1 }, { 'class' => 2 } ] } }],
);
test_filter_error(
    'sql in null check',
    [{ 'IS NULL' => '1 = 1 OR type' }],
);
test_filter_error(
    'plain string',
    [[ '1 = 1 OR 1 = 1' ]],
);

#####################################################################
# SUBS
sub test_filter {
    my($name, $inp, $out) = @_;
    my($tst) = $m->_get_filter($inp);
    is_deeply($tst, $out, 'filter: '.$name) or diag("input:\n".Dumper($inp)."\nexpected:\n".Dumper($out)."\ngot:\n".Dumper($tst));
}

sub test_filter_error {
    my($name, $inp) = @_;
    my($tst) = eval { $m->_get_filter($inp) };
    like($@, qr/invalid\ logcache\ filter/mx, 'filter rejected: '.$name) or diag("input:\n".Dumper($inp)."\ngot:\n".Dumper($tst));
}

# Mark values passed to DBI without imitating its escaping rules.
sub TestMysqlDBH::quote {
    my(undef, $val) = @_;
    return "<quoted:$val>";
}
