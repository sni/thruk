use warnings;
use strict;
use Test::More;

BEGIN {
    my $tests = 11;
    plan tests => $tests;
}

###########################################################
# test modules
unshift @INC, 'plugins/plugins-available/omd/lib';

SKIP: {
    skip 'external tests', 1 if defined $ENV{'PLACK_TEST_EXTERNALSERVER_URI'};

    use_ok('Thruk::Base');
    use_ok('Thruk::OMD::Top::Parser::LinuxTop');
};

my $data_folder = $0;
$data_folder =~ s/\/[^\/]*$//mx;
$data_folder = $data_folder.'/data';
if($ARGV[0] && -d $ARGV[0]) {
    $data_folder = $ARGV[0].'/t/data';
}

ok(-d $data_folder) || BAIL_OUT("cannot test, datafolder error: $data_folder - $!");

###########################################################
test_file($data_folder.'/1421945063.debian6.txt', {
            'num'       => '149',
            'load1'     => '3.68',
            'load5'     => '3.34',
            'load15'    => '2.87',
            'cpu_us'    => '3.6',
            'cpu_sy'    => '3.1',
            'cpu_ni'    => '0.0',
            'cpu_id'    => '90.1',
            'cpu_wa'    => '2.9',
            'cpu_hi'    => '0.1',
            'cpu_si'    => '0.2',
            'cpu_st'    => '0.0',
            'mem'       => 1002,
            'mem_used'  => 987,
            'buffers'   => 2,
            'cached'    => 486,
            'swap'      => 2294,
            'swap_used' => 85,
            'procs'     => { 'other' => { 'cpu' => '103', 'num' => 3, 'mem' => '0.5', 'res' => 3, 'virt' => 44 } },
});

test_file($data_folder.'/1421945063.ubuntu14-04.txt', {
            'num'       => '404',
            'load1'     => '0.26',
            'load5'     => '0.35',
            'load15'    => '0.40',
            'cpu_us'    => '3.3',
            'cpu_sy'    => '1.3',
            'cpu_ni'    => '0.0',
            'cpu_id'    => '94.7',
            'cpu_wa'    => '0.6',
            'cpu_hi'    => '0.0',
            'cpu_si'    => '0.0',
            'cpu_st'    => '0.0',
            'mem_used'  => 7420,
            'mem'       => 7975,
            'buffers'   => 21,
            'cached'    => 555,
            'swap'      => 19338,
            'swap_used' => 784,
            'procs'     => { 'other' => { 'cpu' => '48.8', 'num' => 3, 'mem' => '6.6', 'res' => 527, 'virt' => 2840 } },
});

test_file($data_folder.'/1421945063.rhel7.txt', {
            'num'       => '216',
            'load1'     => '0.55',
            'load5'     => '1.10',
            'load15'    => '0.91',
            'cpu_us'    => '4.1',
            'cpu_sy'    => '1.2',
            'cpu_ni'    => '0.0',
            'cpu_id'    => '94.3',
            'cpu_wa'    => '0.1',
            'cpu_hi'    => '0.0',
            'cpu_si'    => '0.3',
            'cpu_st'    => '0.0',
            'mem_used'  => 2541,
            'mem'       => 7806,
            'buffers'   => 1984,
            'swap'      => 2047,
            'swap_used' => 596,
            'procs'     => { 'other' => { 'cpu' => '156', 'num' => 9, 'mem' => '17.1', 'res' => 1336, 'virt' => 3654 } },
});

test_file($data_folder.'/1660200901.debian11.txt', {
            'num'       => '347',
            'load1'     => '14.34',
            'load5'     => '6.41',
            'load15'    => '2.56',
            'cpu_us'    => '57.6',
            'cpu_sy'    => '8.6',
            'cpu_ni'    => '0.0',
            'cpu_id'    => '8.6',
            'cpu_wa'    => '25.2',
            'cpu_hi'    => '0.0',
            'cpu_si'    => '0.0',
            'cpu_st'    => '0.0',
            'mem_used'  => 10501,
            'mem'       => 64307,
            'buffers'   => 28536,
            'swap'      => 77080,
            'swap_used' => 471,
            'procs'     => { 'other' => { 'cpu' => '7.3', 'num' => 134, 'mem' => '8.1', 'res' => 34, 'virt' => 253 } },
});

# broken process line must be skipped, not fatal
{
    my $badfile = '/tmp/1797332643.log';
    my $gz      = $badfile.'.gz';
    open(my $fh, '>', $badfile) or BAIL_OUT("cannot write $badfile: $!");
    print $fh "top - 13:34:28 up 227 days, 22:05,  2 users,  load average: 3.68, 3.34, 2.87\n";
    print $fh "Tasks: 149 total,   2 running, 147 sleeping,   0 stopped,   0 zombie\n";
    print $fh "Cpu(s):  3.6%us,  3.1%sy,  0.0%ni, 90.1%id,  2.9%wa,  0.1%hi,  0.2%si,  0.0%st\n";
    print $fh "Mem:   1026752k total,  1010732k used,    16020k free,     2716k buffers\n";
    print $fh "Swap:  2350072k total,    87980k used, 2262092k free,   497788k cached\n";
    print $fh "\n";
    print $fh "  PID USER      PR  NI  VIRT  RES  SHR S %CPU %MEM    TIME+  COMMAND\n";
    print $fh " 7020 build     20   0  4228  596  400 R   93  0.1   0:02.36 gzip\n";
    print $fh "2422857 root    refox-esr -contentproc -isForBrowser -prefsHandle 0:60526 -prefMapHandle 1:385580 -parentPid 9296 -crashHelperPid 9305\n";
    close($fh);
    `gzip -f $badfile`;
    # also mix in a file which zcat cannot read
    my $badfile2 = '/tmp/1797332644.log';
    open(my $fh2, '>', $badfile2) or BAIL_OUT("cannot write $badfile2: $!");
    print $fh2 "top - 13:35:28 up 227 days, 22:05,  2 users,  load average: 1.00, 1.00, 1.00\n";
    print $fh2 "Tasks: 2 total,   1 running, 1 sleeping,   0 stopped,   0 zombie\n";
    close($fh2);
    `gzip -f $badfile2`;
    `head -c 15 $badfile2.gz > ${badfile2}.gz.cut && mv ${badfile2}.gz.cut $badfile2.gz`;
    my($d, $bad, $unreadable) = Thruk::OMD::Top::Parser::LinuxTop::_extract_top_data(undef, [$gz, $badfile2.'.gz']);
    ok($d && keys %{$d} == 1, 'broken line skipped without dying');
    my $data = $d->{(keys %{$d})[0]};
    is($data->{'procs'}{'other'}{'num'}, 1, 'only valid line counted');
    is($bad->{'unknown'} // 0, 1, 'broken line reported per file');
    is($unreadable->{$badfile2.'.gz'} // 0, 1, 'unreadable file reported');
    unlink($gz, $badfile2.'.gz');
}

###########################################################
sub test_file {
    my($file, $expected) = @_;
    my $basefile = Thruk::Base::basename($file);
    `cat $file | gzip > /tmp/$basefile.gz`;
    my($d) = Thruk::OMD::Top::Parser::LinuxTop::_extract_top_data(undef, ['/tmp/'.$basefile.'.gz']);
    unlink('/tmp/'.$basefile.'.gz');
    my $data = $d->{(keys %{$d})[0]};
    delete $data->{'time'};
    is_deeply($data, $expected, $file);
}

###########################################################
# fake menu package
package Thruk::Utils::Menu;
use warnings;
use strict;

sub insert_item {};
