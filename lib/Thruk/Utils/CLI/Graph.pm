package Thruk::Utils::CLI::Graph;

=head1 NAME

Thruk::Utils::CLI::Graph - Graph CLI module

=head1 DESCRIPTION

The graph command exports pnp/grafana graphs

=head1 SYNOPSIS

  Usage: thruk [globaloptions] graph <options>

=head1 OPTIONS

=over 4

=item B<help>

    print help and exit

=item B<format>

    Output format, can be either 'png' or 'base64'. Default is png.

=item B<width>

    Width of the exported image in px. Default to 800.

=item B<height>

    Height of the exported image in px. Default to 300.

=item B<host>

    Hostname to export graph for

=item B<service>

    Service description to export graph for. If empty host graph will be exported.

=item B<start>

    Start timestamp used when collecting performance data. Defaults to yesterday.

=item B<end>

    End timestamp used when collecting performance data. Defaults to now.

=item B<source>

    Grafana panelId. Defaults to 1.

=item B<output>

    Write output to file, default is printing to stdout. Only available
    from the local command line.

=item B<if-exists>

    Do not fail and do not print a warning if no action or notes url is
    set for the host or service, so no image can be exported.

=item B<timeout>

    Fail after timeout seconds

=back

=cut

use warnings;
use strict;
use Cpanel::JSON::XS ();
use Getopt::Long ();

use Thruk::Utils ();
use Thruk::Utils::CLI ();
use Thruk::Utils::Crypt ();
use Thruk::Utils::Log qw/:all/;

##############################################

=head1 METHODS

=head2 cmd

    cmd([ $options ])

=cut
sub cmd {
    my($c, $action, $commandoptions, undef, $src) = @_;
    $c->stats->profile(begin => "_cmd_graph($action)");
    my $now = time();
    if(!defined $c->stash->{'remote_user'}) {
        $c->stash->{'remote_user'} = 'cli';
    }

    # parse options
    my $opt = {};
    Getopt::Long::Configure('no_ignore_case');
    Getopt::Long::Configure('bundling');
    Getopt::Long::Configure('pass_through');
    Getopt::Long::GetOptionsFromArray($commandoptions,
       "s|start=s"          => \$opt->{'start'},
         "end=s"            => \$opt->{'end'},
         "format=s"         => \$opt->{'format'},
         "host=s"           => \$opt->{'host'},
         "service=s"        => \$opt->{'service'},
         "width=i"          => \$opt->{'width'},
         "height=i"         => \$opt->{'height'},
         "source=i"         => \$opt->{'source'},
         "timeout=i"         =>\$opt->{'timeout'},
         "o|output=s"       => \$opt->{'output'},
          "if-exists"        => \$opt->{'if_exists'},
    ) or do {
        return(Thruk::Utils::CLI::get_submodule_help(__PACKAGE__));
    };
    return(Thruk::Utils::CLI::get_submodule_help(__PACKAGE__)) unless $opt->{'host'};

    # output files are a local shell feature, requests coming in via http must not write them
    if($opt->{'output'} && $opt->{'output'} ne '-' && (!$src || $src ne 'local')) {
        return("ERROR: the output option is only available from the local command line.", 1);
    }

    my $start  = ($opt->{'start'} || $now-86400);
    my $end    = ($opt->{'end'}   || $now);
    my $timeout= ($opt->{'timeout'} || Thruk::Base->config->{'cli_graph_timeout'} || 30);

    $start = Thruk::Utils::parse_date($c, $start);
    $end   = Thruk::Utils::parse_date($c, $end);

    # round to nearest 10 seconds which makes caching more effective
    $start = $start - $start % 10;
    $end   = $end   - $end   % 10;

    my $format = $opt->{'format'} || 'png';
    my $width  = $opt->{'width'}  || 800;
    my $height = $opt->{'height'} || 300;
    if($format ne 'png' && $format ne 'base64') {
        return("ERROR: please use either 'png' or 'base64' format.", 1);
    }
    # use cached version?
    Thruk::Utils::IO::mkdir($c->config->{'tmp_path'}.'/graphs/');
    my $key = Cpanel::JSON::XS::encode_json([$opt->{'host'}, $opt->{'service'}, $start, $end, $opt->{'source'}, $width, $height, $format]);
    my $cache_file = $c->config->{'tmp_path'}.'/graphs/'.Thruk::Utils::Crypt::hexdigest($key).'.'.$format;
    if(-e $cache_file) {
        _debug("cache hit from ".$cache_file);
        $c->stats->profile(end => "_cmd_graph($action)");
        return(Thruk::Utils::IO::read($cache_file), 0);
    }

    # create new image
    my $img = Thruk::Utils::get_perf_image($c, {
            host    => $opt->{'host'},
            service => $opt->{'service'},
            start   => $start,
            end     => $end,
            width   => $width,
            height  => $height,
            source  => $opt->{'source'},
            follow  => 1,
            timeout => $timeout,
    });
    if(!$img) {
        if($opt->{'if_exists'} && $c->stash->{'last_graph_no_url'}) {
            # no action or notes url was set, so no image is expected
            $c->stats->profile(end => "_cmd_graph($action)");
            return("", 0);
        }
        _warn($c->stash->{'last_graph_output'}) if $c->stash->{'last_graph_output'};
        my $svc  = $opt->{'service'} && $opt->{'service'} ne '_HOST_' ? ' - '.$opt->{'service'} : '';
        my $what = (($svc ne '' ? 'service' : 'host')." ".$opt->{'host'}.($svc ne '' ? $svc : ''));
        if($c->stash->{'last_graph_no_url'}) {
            _info("could not export any image: $what has no valid graph url (action_url or notes_url)");
        }
        elsif(defined $c->stash->{'last_graph_reason'}) {
            _info("could not export any image: $what has a graph url but the export failed: ".$c->stash->{'last_graph_reason'});
        }
        # a missing host or service is already reported by get_perf_image
        return("", 1);
    }
    if($format eq 'base64') {
        require MIME::Base64;
        $img = MIME::Base64::encode_base64($img);
    }
    elsif($format eq 'png') {
        $c->res->content_type('image/png');
    }
    Thruk::Utils::IO::write($cache_file, $img);
    _debug2("cached graph to ".$cache_file);

    # clean old cached files, threshold is 5minutes, since we mainly
    # want to cache files used from many seriel notifications
    for my $file (glob($c->config->{'tmp_path'}.'/graphs/*')) {
        my $mtime = (stat($file))[9];
        if($mtime < $now - 300) {
            _debug2("removed old cached file (mtime: ".scalar($mtime)."): ".$file);
            unlink($file);
        }
    }
    if($opt->{'output'} && $opt->{'output'} ne '-') {
        Thruk::Utils::IO::write($opt->{'output'}, $img);
        $img = sprintf("graph written to %s", $opt->{'output'});
    }
    $c->stats->profile(end => "_cmd_graph($action)");
    return($img, 0);
}

##############################################

=head1 EXAMPLES

Export pnp host graph for localhost in base64 format.

  %> thruk graph --host='localhost' --service='_HOST_' --width=900 --height=200 --format=base64

=cut

##############################################

1;
