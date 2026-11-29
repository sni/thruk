# OSS Scanner build for Thruk.
#
#   /src          Thruk checkout, built with `./configure && make` as CI builds it.
#                Tests: `make quicktest` (t/0*.t) or a single file with
#                TEST_AUTHOR=1 perl -MExtUtils::Command::MM -e "test_harness(0,'inc','lib/')" t/001-app.t
#                Most tests want a Livestatus backend; without one they bail out.
FROM debian:trixie
ENV DEBIAN_FRONTEND=noninteractive
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Runtime and build dependencies (mirrors .ci/prepare_machine.sh).
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates build-essential curl wget git pandoc poppler-utils procps rsync \
      perl perl-doc cpanminus \
      libclass-inspector-perl libconfig-general-perl libcpanel-json-xs-perl \
      libcrypt-rijndael-perl libdate-calc-perl libdate-manip-perl libdatetime-perl \
      libdatetime-timezone-perl libdbd-mysql-perl libdbd-pg-perl libdbi-perl \
      libdevel-cycle-perl libexcel-template-perl \
      libextutils-config-perl libextutils-helpers-perl libextutils-installpaths-perl \
      libfcgi-perl libfile-bom-perl libfile-slurp-perl libfuture-perl libgd-perl \
      libhtml-escape-perl libhtml-parser-perl libhtml-selector-xpath-perl libhttp-message-perl \
      libimager-perl libindirect-perl libio-async-perl libio-socket-ip-perl libio-socket-ssl-perl \
      libio-string-perl libjson-perl liblog-log4perl-perl liblwp-protocol-https-perl libmime-lite-perl \
      libmodule-build-tiny-perl libmodule-install-perl libmoo-perl libmozilla-ca-perl \
      libnet-http-perl libnet-ssleay-perl libpadwalker-perl \
      libperl-critic-perl libperl-critic-pulp-perl libperl-critic-toomuchcode-perl \
      libperl-dev libperlx-maybe-perl libplack-perl libsocket-perl libsub-uplevel-perl \
      libtemplate-perl libtest-cmd-perl libtest-perl-critic-perl libtest-pod-coverage-perl \
      libtest-pod-perl libtest-requires-perl libtest-simple-perl libtie-ixhash-perl \
      libtry-tiny-perl liburi-perl liburi-ws-perl libwww-mechanize-perl libwww-perl \
      libpng-dev zlib1g-dev \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --create-home --user-group thruk

# scanner contract: the checkout lives inside the image, at /src
COPY --chown=thruk:thruk . /src/
WORKDIR /src
USER thruk
ENV PERL5LIB=/home/thruk/perl5/lib/perl5

# Use CPAN for modules that Trixie does not ship, such as WWW::Mechanize::Chrome.
RUN cpanm --local-lib /home/thruk/perl5 -f --installdeps --notest --no-man-pages . \
        || { cat /home/thruk/.cpanm/work/*/build.log; exit 1; }

RUN perl Makefile.PL 2>&1 | tee /tmp/thruk-makefile.log \
    && ! grep -F missing /tmp/thruk-makefile.log \
    && rm /tmp/thruk-makefile.log \
    && ./configure \
    && make

RUN prove ./t/001-app.t
