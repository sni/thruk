use warnings;
use strict;
use Test::More;

plan skip_all => 'Author test. Set $ENV{TEST_AUTHOR} to a true value to run.' unless $ENV{TEST_AUTHOR};

my $filter = $ARGV[0];

my @paths = glob('./lib ./plugins/plugins-available/*/lib ./templates ./plugins/plugins-available/*/templates t/*.t t/*/*/*.t');
open(my $ph, '-|', 'find', @paths, '-type', 'f', '-print0') or die('find failed: '.$!);
while(defined(my $file = do { local $/ = "\0"; <$ph> })) {
    chop($file);
    next if $filter && $file !~ m%$filter%mx;
    open(my $fh, '<', $file) or die("open $file: $!");
    my $clean = 1;
    while(my $line = <$fh>) {
        chomp($line);
        next unless $line =~ m/\s\z/mx;
        diag("trailing whitespace in $file line $.: $line");
        $clean = 0;
    }
    close($fh) or die("close $file: $!");
    ok($clean, $file);
}
close($ph) or die("find failed: $?");
done_testing();
