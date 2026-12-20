use warnings;
use strict;
use Test::More;

use Thruk::Utils::IO ();

plan skip_all => 'internal test only' if defined $ENV{'PLACK_TEST_EXTERNALSERVER_URI'};

# Apache applies every rewrite rule outside of the thruk_auth chain to the
# requested url too. Such a rule has to be restricted to the thruk url,
# or a client could request /loginok/<user>/... directly and have it taken
# for the result of the thruk_auth lookup.
my @files = glob("support/thruk_cookie_auth.include* support/thruk_cookie_auth.example*");
is(scalar @files, 4, "found all cookie auth rule files");
for my $file (@files) {
    my($rules, $chained, @conds) = (0, 0);
    for my $line (Thruk::Utils::IO::read_as_list($file)) {
        if($line =~ m/^\s*RewriteCond\s+(\S+)\s+(\S+)/mx) {
            push @conds, $1." ".$2;
            next;
        }
        next unless $line =~ m/^\s*RewriteRule\s+(\S+)\s+\S+\s+\[(.*)\]/mx;
        my($pattern, $flags) = ($1, $2);
        my $limited = ($pattern =~ m%^\^(?:\@HTMLURL\@|/thruk)%mx || grep(m%^\%\{REQUEST_URI\}\ \^(?:\@HTMLURL\@|/thruk)$%mx, @conds)) ? 1 : 0;
        ok($chained || $limited, $file.": RewriteRule ".$pattern." is part of the chain or restricted to the thruk url");
        $chained = $flags =~ m/(?:^|,)C(?:,|$)/mx ? 1 : 0;
        @conds   = ();
        $rules++;
    }
    ok($rules >= 5, $file.": rewrite rules have been parsed");
}

done_testing();
