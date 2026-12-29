package Thruk::Utils::CLI::Secret;

=head1 NAME

Thruk::Utils::CLI::Secret - Secret key CLI module

=head1 DESCRIPTION

Manage the installation secret key (secret.key).

=head1 SYNOPSIS

  Usage: thruk [globaloptions] secret <cmd>

=head1 OPTIONS

=over 4

=item B<help>

    print help and exit

=item B<cmd>

    available commands are:

    - rotate                 replace the secret key with a new one

=back

=cut

use warnings;
use strict;

use Thruk::Utils::CLI ();
use Thruk::Utils::Log qw/:all/;

our $skip_backends = 1;

##############################################

=head1 METHODS

=head2 cmd

    cmd([ $options ])

=cut
sub cmd {
    my($c, $action, $commandoptions) = @_;
    $c->stats->profile(begin => "_cmd_secret($action)");

    # rotating the key invalidates every credential based on the old key,
    # remote callers (remote.cgi, api keys) must not be allowed to do that
    if(($ENV{'THRUK_CLI_SRC'} // '') ne 'CLI') {
        $c->stats->profile(end => "_cmd_secret($action)");
        return("ERROR - secret rotate is only allowed from the local command line.\n", 1);
    }

    my $mode = shift @{$commandoptions} // '';
    if($mode ne 'rotate') {
        $c->stats->profile(end => "_cmd_secret($action)");
        return(Thruk::Utils::CLI::get_submodule_help(__PACKAGE__));
    }

    my $output = "";
    my $rc     = 0;
    my $key    = eval { require Thruk; Thruk::write_secret_key(1) };
    if(!$key) {
        _error("failed to rotate secret key: $@");
        $output = "ERROR - failed to rotate secret key.\n";
        $rc     = 1;
    } else {
        my $var_path = $c->config->{'var_path'};
        $output = sprintf("OK - secret key replaced in %s.\nclients using the old key must be updated with the new key.\n", $var_path.'/secret.key');
    }
    $c->stats->profile(end => "_cmd_secret($action)");
    return($output, $rc);
}

##############################################

=head1 EXAMPLES

Rotate the installation secret key

  %> thruk secret rotate

=cut

##############################################

1;
