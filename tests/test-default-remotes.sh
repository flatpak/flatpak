#!/bin/bash
#
# Copyright (C) 2019 Alexander Larsson <alexl@redhat.com>
#
# This library is free software; you can redistribute it and/or
# modify it under the terms of the GNU Lesser General Public
# License as published by the Free Software Foundation; either
# version 2 of the License, or (at your option) any later version.
#
# This library is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
# Lesser General Public License for more details.
#
# You should have received a copy of the GNU Lesser General Public
# License along with this library; if not, write to the
# Free Software Foundation, Inc., 59 Temple Place - Suite 330,
# Boston, MA 02111-1307, USA.

set -euo pipefail

export USE_SYSTEMDIR=yes

# shellcheck source=tests/libtest.sh
. "$(dirname "$0")/libtest.sh"

skip_without_bwrap
skip_revokefs_without_fuse

setup_repo

cat << EOF > added-default.flatpakrepo
[Flatpak Repo]
Url=http://127.0.0.1/test
Title=The Title
Comment=The Comment
Description=The Description
Homepage=https://the.homepage/
Icon=https://the.icon/
EOF

mkdir -p $FLATPAK_CONFIG_DIR/remotes.d

${FLATPAK} -vv --system  remotes > remotes
assert_not_file_has_content remotes "added-default"

cp added-default.flatpakrepo $FLATPAK_CONFIG_DIR/remotes.d/

${FLATPAK}  --system remotes > remotes
assert_file_has_content remotes "added-default"

assert_remote_has_config added-default url "http://127.0.0.1/test"
assert_remote_has_config added-default gpg-verify "false"
assert_remote_has_config added-default xa.title "The Title"
assert_remote_has_no_config added-default xa.title-is-set
assert_remote_has_config added-default xa.comment "The Comment"
assert_remote_has_no_config added-default xa.comment-is-set
assert_remote_has_config added-default xa.description "The Description"
assert_remote_has_no_config added-default xa.description-is-set
assert_remote_has_config added-default xa.homepage "https://the.homepage/"
assert_remote_has_no_config added-default xa.homepage-is-set
assert_remote_has_config added-default xa.icon "https://the.icon/"
assert_remote_has_no_config added-default xa.icon-is-set
assert_remote_has_no_config added-default xa.noenumerate
assert_remote_has_no_config added-default xa.filter

ok "pre-existing installation"

rm -rf $FL_DIR

${FLATPAK}  --system remotes > remotes
assert_file_has_content remotes "added-default"

ok "non-existing installation"

${FLATPAK} --system remotes > remotes
assert_file_has_content remotes "added-default"

${FLATPAK}  --system remote-delete added-default

# Doesn't come back once removed
${FLATPAK} --system remotes > remotes
assert_not_file_has_content remotes "added-default"

ok "allow remove"

rm -rf $FL_DIR
rm -rf $FLATPAK_CONFIG_DIR/remotes.d/*

${FLATPAK}  --system remote-add  --title "Title2" added-default http://127.0.0.1/other-url

${FLATPAK}  --system remotes > remotes
assert_file_has_content remotes "added-default"

assert_remote_has_config added-default url "http://127.0.0.1/other-url"

cp added-default.flatpakrepo $FLATPAK_CONFIG_DIR/remotes.d/

${FLATPAK}  --system remotes > remotes
assert_file_has_content remotes "added-default"

# Should keep the old value
assert_remote_has_config added-default url "http://127.0.0.1/other-url"

# And none of the fields from the file
assert_remote_has_config added-default xa.title "Title2"
assert_remote_has_no_config added-default xa.comment
assert_remote_has_no_config added-default xa.description
assert_remote_has_no_config added-default xa.homepage

ok "pre-existing remote"

rm -rf $FL_DIR
rm -rf $FLATPAK_CONFIG_DIR/remotes.d/*

cp added-default.flatpakrepo $FLATPAK_CONFIG_DIR/remotes.d/
echo "Filter=${test_builddir}/test.filter" >> $FLATPAK_CONFIG_DIR/remotes.d/added-default.flatpakrepo

${FLATPAK} --system remotes > remotes
assert_file_has_content remotes "added-default"

assert_remote_has_config added-default xa.filter "${test_builddir}/test.filter"

# --if-not-exists will still magically override the filter
${FLATPAK}  --system remote-add --if-not-exists --from added-default added-default.flatpakrepo

${FLATPAK} --system remotes > remotes
assert_file_has_content remotes "added-default"

assert_remote_has_no_config added-default xa.filter

ok "override default filter"

offline_repofile="http://127.0.0.1:0/offline.flatpakrepo"
missing_repofile="http://127.0.0.1:${port}/missing.flatpakrepo"
cp added-default.flatpakrepo repos/with-filter.flatpakrepo
echo "Filter=${test_srcdir}/test.filter" >> repos/with-filter.flatpakrepo
${FLATPAK} --system remote-add --if-not-exists added-default "http://127.0.0.1:${port}/with-filter.flatpakrepo"
assert_remote_has_config added-default xa.filter "${test_srcdir}/test.filter"

assert_fail ${FLATPAK} --system remote-add --if-not-exists added-default "$offline_repofile"
assert_remote_has_config added-default xa.filter "${test_srcdir}/test.filter"

ok "apply a descriptor filter to an unfiltered remote and preserve it offline"

# Replace an existing filter even if the descriptor is unavailable.
cp "${test_srcdir}/test.filter" replacement.filter
httpd_clear_log
${FLATPAK} --system remote-add --if-not-exists --filter="$PWD/replacement.filter" added-default "$missing_repofile"
assert_remote_has_config added-default xa.filter "$PWD/replacement.filter"
assert_not_file_has_content httpd-log 'GET /missing.flatpakrepo'

cp added-default.flatpakrepo repos/clear-filter.flatpakrepo
${FLATPAK} --system remote-add --if-not-exists added-default "http://127.0.0.1:${port}/clear-filter.flatpakrepo"
assert_file_has_content httpd-log 'GET /clear-filter.flatpakrepo'
assert_remote_has_no_config added-default xa.filter

ok "apply an explicit filter offline and clear it from an online descriptor"

${FLATPAK} --system remote-add --if-not-exists added-default "$offline_repofile" 2>offline-warning
assert_file_has_content offline-warning "Could not check the filter"
assert_remote_has_no_config added-default xa.filter
assert_fail ${FLATPAK} --system remote-add --if-not-exists new-remote "$offline_repofile"
assert_fail ${FLATPAK} --system remote-add --if-not-exists added-default "$missing_repofile"
echo 408 > repos/timeout.flatpakrepo.http-status
assert_fail ${FLATPAK} --system remote-add --if-not-exists added-default "http://127.0.0.1:${port}/timeout.flatpakrepo" 2>http-timeout
assert_file_has_content http-timeout 'status 408'
echo 'invalid descriptor' > repos/invalid.flatpakrepo
assert_fail ${FLATPAK} --system remote-add --if-not-exists added-default "http://127.0.0.1:${port}/invalid.flatpakrepo"

ok "only tolerate connection failures for an existing unfiltered remote"

echo 500 > repos/retry.flatpakrepo.http-status
httpd web-server.py --once repos
port=$(cat httpd-port)
assert_fail ${FLATPAK} --system remote-add --if-not-exists added-default "http://127.0.0.1:${port}/retry.flatpakrepo"
assert_file_has_content httpd-log 'GET /retry\.flatpakrepo HTTP/[^"]*" 500'

ok "report a failed download when the server goes offline after an HTTP error"

done_testing
