use warnings;
use strict;
use Test::More;

# Regression test for the externally-controlled sprintf format-string denial of service.
#
# The REST fmt() column function (Thruk::Controller::rest_v1) and the CLI rest
# output/url macros (Thruk::Utils::CLI::Rest::_replace_output) pass a user-supplied
# format string straight to sprintf(). A field width or precision with a huge value
# (e.g. %2000000000s) or a dynamic '*' makes sprintf allocate gigabytes and the worker
# is OOM-killed. Thruk::Utils::check_sprintf_format() must reject such formats while
# leaving ordinary formats untouched.

BEGIN { use_ok('Thruk::Utils'); }

can_ok('Thruk::Utils', 'check_sprintf_format');

# safe formats must be accepted (the guard must not break legitimate usage, including
# size/length modifiers, flags, explicit argument indexes, and literal text that happens to
# contain the letter 'v' or a trailing '%')
for my $ok ('%s', '%d', '%20s', '%-10.3f', '%05d', '%x', '%%', 'host %s = %d', '%1000s', '%.1000f',
            'rev %s done', '%s rev', '100%% %s', '%ld', '%lld', '%lu', '%08.2f', '%#x', '%+d', '% d',
            '%3$s', '%b') {
    ok(Thruk::Utils::check_sprintf_format($ok), "safe format accepted: $ok");
}

# dangerous formats must be rejected: a large width or precision, a dynamic '*' width/precision,
# an argument-indexed ('N$') width, the vector ('v') flag, and a large width hidden behind a
# size/length modifier ('l','h','ll','q','V'). The argument-indexed, vector and size-modifier
# forms all bypass a naive width-only check, so the guard must fail closed.
for my $bad ('%2000000000s', '%.5000f', '%*s', '%.*f', '%1001s', '%01000000d', 'x%9000000000s',
             '%2$2000000000s', '%1$2000000000s', '%0*2$s', '%v2000000000d', '%*vd',
             '% 2000000000s', '%.2000000000f', '%9999999999ld', '%9999999999hd', '%9999999999lld',
             '%9999999999qd', '%9999999999Vd', '%2000000000ld', '%vd', '%2$9999999999lld',
             '%n', '%hhn', '%ln',
             # vector flag combined with a large width and a trailing bare '.' precision: this
             # must not be mis-parsed as a plain '%v' with the width left unchecked.
             '%v2000000000.d', '%-v2000000000.d', '%0v2000000000.d', '%v*.d', 'x%v*.dGg.') {
    ok(!Thruk::Utils::check_sprintf_format($bad), "dangerous format rejected: $bad");
}

# a bare '.' precision (precision 0, which Perl accepts) must not break parsing of benign formats
for my $ok2 ('%.f', '%5.d', '%-8.s') {
    ok(Thruk::Utils::check_sprintf_format($ok2), "bare-dot precision accepted: $ok2");
}

# a very long format is rejected: many sub-1000 conversions would otherwise add up to a huge
# aggregate allocation, and a long run of flag/width-ambiguous characters must not be able to
# turn the guard itself into a backtracking CPU denial of service.
ok(!Thruk::Utils::check_sprintf_format('%999d' x 100000), "over-length aggregate format rejected");
{
    my $zeros = '%' . ('0' x 20000);
    my $t0 = time();
    my $verdict = Thruk::Utils::check_sprintf_format($zeros);
    ok(!$verdict, "long flag/width-ambiguous run rejected (no backtracking DoS)");
    ok(time() - $t0 < 2, "guard stays fast on a long crafted run (linear, not quadratic)");
}

# a non-ASCII digit must not pose as a width (the guard validates, it does not lean on Perl)
ok(!Thruk::Utils::check_sprintf_format("%\x{661}\x{662}\x{660}\x{660}s"), "unicode-digit width rejected");

# an undefined format is harmless
ok(Thruk::Utils::check_sprintf_format(undef), "undef format is accepted");

done_testing();
