use warnings;
use strict;
use Test::More;

plan skip_all => 'Author test. Set $ENV{TEST_AUTHOR} to a true value to run.' unless $ENV{TEST_AUTHOR};

my $filter = $ARGV[0];

my $found = 0;
open(my $ph, '-|', 'bash -c "find ./lib ./t ./plugins/plugins-available/*/{lib,t} -type f" 2>/dev/null | grep -v results/') or die('find failed: '.$!);
while(<$ph>) {
    my $line = $_;
    chomp($line);
    check_json_xs($line);
}
ok($found >= ($filter ? 1 : 400), "checked $found total files.");
done_testing();


sub check_json_xs {
    my($file) = @_;
    return if($filter && $file !~ m%$filter%mx);
    return if $file =~ m|v1.88.tab|gmx;
    $found++;
    open(my $fh, '<', $file) or die("cannot open $file: $!");
    while(my $line = <$fh>) {
        if(index($line, 'JSON::XS') >= 0 && index($line, 'Cpanel::JSON::XS') < 0) {
            fail($file." uses JSON::XS instead of Cpanel::JSON::XS");
            return;
        }
    }
    pass($file);
    return;
}
