#!/usr/bin/env perl

use warnings;
use strict;
use Test::More;
use utf8;

BEGIN {
    plan skip_all => 'internal test only' if defined $ENV{'PLACK_TEST_EXTERNALSERVER_URI'};
    plan tests => 10;

    use lib('t');
    require TestUtils;
    import TestUtils;
}

use_ok('Thruk::Utils::APIKeys');
use_ok('Thruk::Authentication::User');
use_ok('Thruk::Utils');
use_ok('Thruk::Request');

#########################
my $c = TestUtils::get_c();

#########################
subtest 'derived credentials preserve role restrictions' => sub {
    my $username = 'derived-credentials-test';
    local $c->{'config'} = { %{$c->config}, authorized_for_admin => [$username] };
    local $c->{'stash'} = { %{$c->stash}, remote_user => $username };
    local $c->{'session'};
    require Thruk::Backend::Provider::HTTP;
    my $backend = Thruk::Backend::Provider::HTTP->new({ options => { peer => 'http://localhost/thruk' } }, $c->config);

    for my $restriction (undef, ['authorized_for_all_hosts'], []) {
        local $c->{'user'} = Thruk::Authentication::User->new($c, $username);
        $c->user->set_dynamic_attributes($c, 1, $restriction);
        my $expected_roles = [ @{$c->user->{'roles'}} ];

        for my $params ({}, { roles => ['authorized_for_system_commands'], restrict_only => 1 }) {
            my($privatekey, undef, $file) = Thruk::Utils::APIKeys::create_key_by_params($c, $params);
            my $key = Thruk::Utils::APIKeys::get_key_by_private_key($c->config, $privatekey);
            is_deeply($key->{'roles'}, $restriction, 'child key inherits the role ceiling');
            unlink($file);
        }

        my($sessionid, $sessiondata) = Thruk::Utils::get_fake_session($c);
        is_deeply($sessiondata->{'roles_restriction'}, $restriction, 'session retains the role ceiling');
        local $c->{'req'} = Thruk::Request->new({ HTTP_COOKIE => 'thruk_auth='.$sessionid });
        $c->{'user'} = undef;
        my $user = $c->authenticate(apikey => '', skip_db_access => 1);
        is_deeply($user->{'roles'}, $expected_roles, 'cookie authentication preserves effective roles');

        # The HTTP backend writes the session as the internal superuser.
        my $remote_args;
        {
            no warnings 'redefine';
            local *Thruk::Backend::Provider::HTTP::_req = sub { $remote_args = $_[2]; return; };
            $backend->propagate_session_file($c);
        }
        shift @{$remote_args};
        $c->{'user'} = Thruk::Authentication::User->new($c, $username, undef, 1, 1);
        my($remoteid, $remotedata) = Thruk::Utils::get_fake_session($c, @{$remote_args});
        $c->{'req'} = Thruk::Request->new({ HTTP_COOKIE => 'thruk_auth='.$remoteid });
        $c->{'user'} = undef;
        $user = $c->authenticate(apikey => '', skip_db_access => 1);
        is_deeply($user->{'roles'}, $expected_roles, 'session propagated to http backend preserves effective roles');
        unlink($remotedata->{'file'});
        unlink($sessiondata->{'file'});
    }

    # a superuser api key used without a user name is an internal user, its role ceiling applies too
    for my $restriction (['authorized_for_all_hosts'], []) {
        local $c->{'user'} = Thruk::Authentication::User->new($c, '(api)', undef, 1, 1);
        $c->user->set_dynamic_attributes($c, 1, $restriction);

        my($privatekey, undef, $file) = Thruk::Utils::APIKeys::create_key_by_params($c, {});
        my $key = Thruk::Utils::APIKeys::get_key_by_private_key($c->config, $privatekey);
        is_deeply($key->{'roles'}, $restriction, 'child key of internal user inherits the role ceiling');
        unlink($file);

        my($sessionid, $sessiondata) = Thruk::Utils::get_fake_session($c, undef, $username);
        is_deeply($sessiondata->{'roles_restriction'}, $restriction, 'session of internal user retains the role ceiling');
        local $c->{'req'} = Thruk::Request->new({ HTTP_COOKIE => 'thruk_auth='.$sessionid });
        $c->{'user'} = undef;
        my $user = $c->authenticate(apikey => '', skip_db_access => 1);
        is_deeply($user->{'roles'}, $restriction, 'session of internal user stays inside the role ceiling');
        unlink($sessiondata->{'file'});
    }
    done_testing();
};

#########################
subtest 'api keys with force_user stay bound to that user' => sub {
    my $username = 'force-user-test';
    local $c->{'stash'} = { %{$c->stash} };
    local $c->{'session'};
    local $c->{'req'} = Thruk::Request->new({ HTTP_X_THRUK_AUTH_USER => 'other' });

    for my $force_user ($username, undef) {
        my($privatekey, undef, $file) = Thruk::Utils::APIKeys::create_key($c, 'test', 'comment', undef, 1, $force_user);
        local $c->{'user'} = undef;
        my $user = $c->authenticate(apikey => $privatekey, skip_db_access => 1, keep_session => 1);
        is($user->{'username'}, ($force_user // 'other'), 'user name comes from force_user first, then from the header');
        is($user->{'superuser'}, ($force_user ? 0 : 1), 'superuser flag is set without force_user only');
        unlink($c->{'session'}->{'file'}) if $c->{'session'};

        my(undef, $sessiondata) = Thruk::Utils::get_fake_session($c, undef, 'thrukadmin');
        is($sessiondata->{'username'}, ($force_user // 'thrukadmin'), 'session for another user is created without force_user only');
        unlink($sessiondata->{'file'}, $file, $file.'.stats');
    }
    done_testing();
};

#########################
{
    my($username, $comment, $roles, $system) = ('test', 'comment', [], 0);
    my($privatekey, $hashed_key, $file) = Thruk::Utils::APIKeys::create_key($c, $username, $comment, $roles, $system);
    ok(-f $file, 'api key created');
    my $apikey = Thruk::Utils::APIKeys::get_key_by_private_key($c->config, $privatekey);
    is($apikey->{'user'}, $username, "got api key user");
    is($apikey->{'comment'}, $comment, "got api key comment");
    is($apikey->{'file'}, $file, "got api key file");
    unlink($file);
}

#########################
