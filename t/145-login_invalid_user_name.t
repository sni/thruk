use warnings;
use strict;
use Test::More;

# skip the delay of refused logins
BEGIN { *CORE::GLOBAL::sleep = sub { return 1; }; }

use_ok('Thruk::Context');
use_ok('Thruk::Controller::login');

# regression: the login form has to reject invalid user names before it uses
# or logs them, a line break in the name would create a separate log entry
my $c = bless { config => {}, stash => { url_prefix => '/thruk/' } }, 'Thruk::Context';
my @logged;
no warnings qw/redefine once/;
local *Thruk::Controller::login::_error = sub { my($fmt, @args) = @_; push @logged, sprintf($fmt, @args); return; };
local *Thruk::Context::detach_error = sub { return $_[1]->{'code'}; };
local *Thruk::Utils::get_user_data = sub { die("user data requested for invalid user name"); };

for my $name ("test.lock", "test.lock\nforged audit line", "test\nforged audit line") {
    @logged = ();
    my $code = Thruk::Controller::login::_handle_basic_login($c, $name, 'password', '/thruk/', '/thruk/', '');
    is($code, 400, "login is refused: $name");
    is(scalar @logged, 1, "refused login is logged once: $name");
    like($logged[0], qr/\Alogin\ attempt\ with\ invalid\ user\ name:\ test[^\x00-\x1f\x7f]*\z/mx, "log entry has one line and no control characters: $name");
}

done_testing();
