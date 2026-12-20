use warnings;
use strict;
use Test::More;

# The offset, sort and header options of a livestatus query are written as
# header lines. With a line break in them a caller could add headers of its
# own or, behind an empty line, a second request. Header names like Or / Negate
# need no line break to change the authorization filter. All of this has to be
# refused before anything is sent.

use_ok('Monitoring::Livestatus');

my $ml    = Monitoring::Livestatus->new(peer => 'test.sock');
my $query = "GET hosts\nColumns: name\nFilter: contacts >= test";
my $cmd   = "COMMAND [1700000000] DISABLE_NOTIFICATIONS";

my $rejected = {
    'line break in header value' => { header => { 'WaitObject' => "test\nKeepAlive: on\n\n".$cmd } },
    'line break in header name'  => { header => { "WaitTimeout: 1\nKeepAlive: on\n\n".$cmd."\n\nGET hosts\nWaitTimeout" => 1 } },
    'carriage return in header'  => { header => { 'WaitObject' => "test\rNegate:" } },
    'line break in sort'         => { sort   => [ 'name asc', "state desc\nKeepAlive: on\n\n".$cmd ] },
    'line break in offset'       => { offset => "0\nNegate:" },
    'negate header'              => { header => { 'WaitTimeout' => 1000, 'Negate' => '' } },
};
for my $name (sort keys %{$rejected}) {
    for my $statement ($query, $cmd) {
        eval { $ml->do($statement, $rejected->{$name}); };
        like($@, qr/^ERROR\ 400/mx, $name.': invalid header error');
    }
}

# regular options are not refused, the query only fails when it tries to open the missing socket
my $options = {
    header => { 'WaitTimeout' => 1000, 'WaitTrigger' => 'all', 'WaitCondition' => 'state = 0', 'WaitObject' => 'test host' },
    sort   => [ 'name asc', 'custom_variables TEST desc' ],
    offset => 10,
};
eval { $ml->do($query, $options); };
like($@, qr/failed\ to\ open\ socket/mx, 'valid options are accepted');

done_testing();
