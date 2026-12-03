#!/bin/bash
#
# Copyright (C) 2020 Alexander Larsson <alexl@redhat.com>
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

# shellcheck source=tests/libtest.sh
. "$(dirname "$0")/libtest.sh"

setup_repo

sha256() {
    sha256sum -b | awk "{ print \$1 }"
}

gunzip_sha256() {
    gunzip -c $1 | sha256
}

make_app() {
    APP_ID=$1
    APPARCH=$2
    REPO=$3

    DIR=`mktemp -d`
    cat > ${DIR}/metadata <<EOF
[Application]
name=$APP_ID
runtime=org.test.Platform/$APPARCH/master
EOF

    mkdir -p ${DIR}/files/bin
    cat > ${DIR}/files/bin/hello.sh <<EOF
#!/bin/sh
echo "Hello world, from a sandbox"
EOF
    chmod a+x ${DIR}/files/bin/hello.sh

    mkdir -p ${DIR}/files/share/app-info/xmls
    mkdir -p ${DIR}/files/share/app-info/icons/flatpak/64x64
    gzip -c > ${DIR}/files/share/app-info/xmls/${APP_ID}.xml.gz <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<components version="0.8">
  <component type="desktop">
    <id>$APP_ID.desktop</id>
    <name>Hello world test app: $APP_ID</name>
    <summary>Print a greeting</summary>
    <description><p>This is a test app.</p></description>
    <releases>
      <release timestamp="1525132800" version="0.0.1"/>
    </releases>
  </component>
</components>
EOF
    cp "$(dirname "$0")/org.test.Hello.png" "${DIR}/files/share/app-info/icons/flatpak/64x64/${APP_ID}.png"

    $FLATPAK build-finish --command=hello.sh ${DIR} &> /dev/null
    $FLATPAK build-export --no-update-summary ${GPGARGS} --arch=$APPARCH --disable-sandbox  ${REPO} ${DIR} &> /dev/null
    rm -rf ${DIR}
}

active_subsets() {
    REPO=$1
    $FLATPAK repo --subsets $REPO | awk "{ print \$2 }"
}

active_subset_for_arch() {
    REPO=$1
    THE_ARCH=$2
    $FLATPAK repo --subsets $REPO --subset $THE_ARCH | awk "{ print \$2 }"
}

active_subset() {
    active_subset_for_arch $1 $ARCH
}

verify_subsummaries() {
    REPO=$1
    shift
    local -A expected=()

    ACTIVE_SUBSETS=$(active_subsets $REPO)
    for SUBSET in $ACTIVE_SUBSETS "$@"; do
        expected[$SUBSET]=1
    done

    "$test_builddir/list-summary-deltas" "$REPO" | sort -u > expected-deltas
    while read -r DELTA; do
        expected[${DELTA%%-*}]=1
    done < expected-deltas

    for DELTA_FILE in $REPO/summaries/*.delta; do
        [[ -f "$DELTA_FILE" ]] || continue
        basename "$DELTA_FILE"
    done | sort > actual-deltas
    diff -u expected-deltas actual-deltas

    for DIGEST in "${!expected[@]}"; do
        assert_has_file "$REPO/summaries/$DIGEST.gz"
    done
    for SUMMARY_FILE in $REPO/summaries/*.gz; do
        DIGEST=$(basename $SUMMARY_FILE .gz)
        COMPUTED_DIGEST=$(gunzip_sha256 $SUMMARY_FILE)
        assert_streq "$DIGEST" "$COMPUTED_DIGEST"

        [[ -n "${expected[$DIGEST]:-}" ]] || assert_not_reached "Unexpected subsummary: $DIGEST"
    done
}

set +x

# A non-default arch (that isn't compatible)
if [ "$ARCH" == x86_64 ] || [ "$ARCH" == i386 ]; then
    OTHER_ARCH=aarch64
else
    OTHER_ARCH=x86_64
fi

# Set up some arches, including the current one
declare -A arches
for A in x86_64 aarch64 arm $($FLATPAK --supported-arches); do
    arches[$A]=1
done
ARCHES=${!arches[*]}

for A in $ARCHES; do
    # Create runtimes for all arches (based on $ARCH version)
    if [ $A != $ARCH ]; then
        $FLATPAK build-commit-from  ${GPGARGS} --src-ref=runtime/org.test.Platform/$ARCH/master repos/test runtime/org.test.Platform/$A/master >&2
    fi

    # Create a bunch of apps (for all arches)
    for I in $(seq 10); do
        make_app org.app.App$I $A repos/test
    done

    update_repo

    # Make sure we have no superfluous summary files
    verify_subsummaries repos/test
done

set -x

ok subsummary update generations

ACTIVE_SUBSET=$(active_subset repos/test)
ACTIVE_SUBSET_OTHER=$(active_subset_for_arch repos/test $OTHER_ARCH)

# Ensure we have no initial cache
rm -rf $FL_CACHE_DIR/summaries/*

assert_not_has_file $FL_CACHE_DIR/summaries/test-repo-${ACTIVE_SUBSET}.sub
assert_not_has_file $FL_CACHE_DIR/summaries/test-repo-${ACTIVE_SUBSET_OTHER}.sub

httpd_clear_log
# Prime cache for default arch
$FLATPAK $U remote-ls test-repo  > /dev/null

assert_has_file $FL_CACHE_DIR/summaries/test-repo-${ARCH}-${ACTIVE_SUBSET}.sub
assert_not_has_file $FL_CACHE_DIR/summaries/test-repo-${OTHER_ARCH}-${ACTIVE_SUBSET_OTHER}.sub
# We downloaded the full summary (not delta)
assert_file_has_content httpd-log summaries/${ACTIVE_SUBSET}.gz

httpd_clear_log
$FLATPAK $U remote-ls test-repo --arch=$OTHER_ARCH  > /dev/null

assert_has_file $FL_CACHE_DIR/summaries/test-repo-${ARCH}-${ACTIVE_SUBSET}.sub
assert_has_file $FL_CACHE_DIR/summaries/test-repo-${OTHER_ARCH}-${ACTIVE_SUBSET_OTHER}.sub
# We downloaded the full summary (not delta)
assert_file_has_content httpd-log summaries/${ACTIVE_SUBSET_OTHER}.gz

# Modify the ARCH subset
$FLATPAK build-commit-from ${GPGARGS} --src-ref=app/org.app.App1/$ARCH/master repos/test app/org.app.App1.NEW/$ARCH/master >&2

OLD_ACTIVE_SUBSET=$ACTIVE_SUBSET
OLD_ACTIVE_SUBSET_OTHER=$ACTIVE_SUBSET_OTHER
ACTIVE_SUBSET=$(active_subset repos/test)
ACTIVE_SUBSET_OTHER=$(active_subset_for_arch repos/test $OTHER_ARCH)

assert_not_streq "$OLD_ACTIVE_SUBSET" "$ACTIVE_SUBSET"
assert_streq "$OLD_ACTIVE_SUBSET_OTHER" "$ACTIVE_SUBSET_OTHER"

sleep 1 # Ensure mtime differs for cached summary files (so they are removed)
httpd_clear_log
$FLATPAK $U remote-ls test-repo > /dev/null

assert_has_file $FL_CACHE_DIR/summaries/test-repo-${ARCH}-${ACTIVE_SUBSET}.sub
assert_not_has_file $FL_CACHE_DIR/summaries/test-repo-${ARCH}-${OLD_ACTIVE_SUBSET}.sub
assert_has_file $FL_CACHE_DIR/summaries/test-repo-${OTHER_ARCH}-${ACTIVE_SUBSET_OTHER}.sub # This is the same as before
# We should have uses the delta
assert_not_file_has_content httpd-log summaries/${ACTIVE_SUBSET}.gz
assert_file_has_content httpd-log summaries/${OLD_ACTIVE_SUBSET}-${ACTIVE_SUBSET}.delta

# Modify the ARCH *and* OTHER_ARCH subset
$FLATPAK build-commit-from ${GPGARGS} --src-ref=app/org.app.App1/$ARCH/master repos/test app/org.app.App1.NEW2/$ARCH/master >&2
$FLATPAK build-commit-from ${GPGARGS} --src-ref=app/org.app.App1/$OTHER_ARCH/master repos/test app/org.app.App1.NEW2/$OTHER_ARCH/master >&2

# shellcheck disable=SC2034
OLD_OLD_ACTIVE_SUBSET=$OLD_ACTIVE_SUBSET
# shellcheck disable=SC2034
OLD_OLD_ACTIVE_SUBSET_OTHER=$OLD_ACTIVE_SUBSET_OTHER
OLD_ACTIVE_SUBSET=$ACTIVE_SUBSET
OLD_ACTIVE_SUBSET_OTHER=$ACTIVE_SUBSET_OTHER
ACTIVE_SUBSET=$(active_subset repos/test)
ACTIVE_SUBSET_OTHER=$(active_subset_for_arch repos/test $OTHER_ARCH)

assert_not_streq "$OLD_ACTIVE_SUBSET" "$ACTIVE_SUBSET"
assert_not_streq "$OLD_ACTIVE_SUBSET_OTHER" "$ACTIVE_SUBSET_OTHER"

sleep 1 # Ensure mtime differs for cached summary files (so they are removed)
httpd_clear_log
$FLATPAK $U remote-ls test-repo > /dev/null # Only update for $ARCH

assert_has_file $FL_CACHE_DIR/summaries/test-repo-${ARCH}-${ACTIVE_SUBSET}.sub
assert_not_has_file $FL_CACHE_DIR/summaries/test-repo-${ARCH}-${OLD_ACTIVE_SUBSET}.sub
# We didn't get OTHER_ARCH summary
assert_not_has_file $FL_CACHE_DIR/summaries/test-repo-${OTHER_ARCH}-${ACTIVE_SUBSET_OTHER}.sub
assert_has_file $FL_CACHE_DIR/summaries/test-repo-${OTHER_ARCH}-${OLD_ACTIVE_SUBSET_OTHER}.sub
# We should have used the delta
assert_not_file_has_content httpd-log summaries/${ACTIVE_SUBSET}.gz
assert_file_has_content httpd-log summaries/${OLD_ACTIVE_SUBSET}-${ACTIVE_SUBSET}.delta

sleep 1 # Ensure mtime differs for cached summary files (so they are removed)
httpd_clear_log
$FLATPAK $U remote-ls --arch=* test-repo > /dev/null # update for all arches

assert_has_file $FL_CACHE_DIR/summaries/test-repo-${ARCH}-${ACTIVE_SUBSET}.sub
assert_not_has_file $FL_CACHE_DIR/summaries/test-repo-${ARCH}-${OLD_ACTIVE_SUBSET}.sub
assert_has_file $FL_CACHE_DIR/summaries/test-repo-${OTHER_ARCH}-${ACTIVE_SUBSET_OTHER}.sub
assert_not_has_file $FL_CACHE_DIR/summaries/test-repo-${OTHER_ARCH}-${OLD_ACTIVE_SUBSET_OTHER}.sub
# We should have used the delta
assert_not_file_has_content httpd-log summaries/${ACTIVE_SUBSET_OTHER}.gz
assert_file_has_content httpd-log summaries/${OLD_ACTIVE_SUBSET_OTHER}-${ACTIVE_SUBSET_OTHER}.delta
# We should have used the $ARCH one from the cache
assert_not_file_has_content httpd-log summaries/${ACTIVE_SUBSET}.gz
assert_not_file_has_content httpd-log summaries/${OLD_ACTIVE_SUBSET}-${ACTIVE_SUBSET}.delta

ok subsummary fetching and caching

stale_delta="repos/test/summaries/${OLD_ACTIVE_SUBSET}-${ACTIVE_SUBSET}.delta"
assert_has_file "$stale_delta"
printf 'incomplete' | gzip > "repos/test/summaries/${OLD_ACTIVE_SUBSET}.gz"
$FLATPAK build-update-repo --no-update-appstream repos/test >&2
assert_not_has_file "$stale_delta"
verify_subsummaries repos/test

ok "remove the delta when a corrupt source is dropped from history"

repair_digest=$(active_subset_for_arch repos/test aarch64)
second_digest=$(active_subset_for_arch repos/test arm)
healthy_digest=$(active_subset_for_arch repos/test x86_64)
summary_file="repos/test/summaries/${repair_digest}.gz"
second_file="repos/test/summaries/${second_digest}.gz"
healthy_file="repos/test/summaries/${healthy_digest}.gz"
healthy_stat=$(stat -c '%i %y' "$healthy_file")
printf 'incomplete' | gzip > "$summary_file"
printf 'incomplete' | gzip > "$second_file"
$FLATPAK build-update-repo --no-update-appstream repos/test >&2
assert_streq "$(gunzip_sha256 "$summary_file")" "$repair_digest"
assert_streq "$(gunzip_sha256 "$second_file")" "$second_digest"
assert_streq "$(stat -c '%i %y' "$healthy_file")" "$healthy_stat"
repaired_stat=$(stat -c '%i %y' "$summary_file")
$FLATPAK build-update-repo --no-update-appstream repos/test >&2
assert_streq "$(stat -c '%i %y' "$summary_file")" "$repaired_stat"

ok "repair and reuse an unchanged subsummary"

$FLATPAK build-update-repo ${GPGARGS} --no-update-appstream repos/test >&2
index_digest=$(sha256 < repos/test/summary.idx)
corrected_sig="repos/test/summaries/${index_digest}.idx.sig"
obsolete_sig="repos/test/summaries/$(printf '%064d' 0).idx.sig"
cp "$corrected_sig" expected.sig
cp "$corrected_sig" "$obsolete_sig"
chmod 000 "$obsolete_sig"
printf 'stale' > repos/test/summary.idx.sig
$FLATPAK build-update-repo --title="Next signed index" ${GPGARGS} --no-update-appstream repos/test >&2
assert_not_streq "$(sha256 < repos/test/summary.idx)" "$index_digest"
assert_not_has_file "$obsolete_sig"
cmp expected.sig "$corrected_sig"
$FLATPAK build-update-repo --no-update-appstream repos/test >&2
assert_not_has_file "$corrected_sig"

ok "keep the previous digest-named signature after an interrupted update"

previous_digest=$(active_subset_for_arch repos/test aarch64)
while read -r ref; do
    ostree --repo=repos/test refs --delete "$ref"
done < <(ostree --repo=repos/test refs | grep -E '/aarch64(/|$)')
$FLATPAK build-update-repo --no-update-appstream repos/test >&2
assert_streq "$(active_subset_for_arch repos/test aarch64)" ""
assert_has_file "repos/test/summaries/$previous_digest.gz"
verify_subsummaries repos/test "$previous_digest"
$FLATPAK build-update-repo --no-update-appstream repos/test >&2
assert_not_has_file "repos/test/summaries/$previous_digest.gz"
verify_subsummaries repos/test

ok "retain a previous subsummary for one update without delta history"

active_digest=$(active_subset_for_arch repos/test x86_64)
non_hex=$(printf 'z%063d' 0)
unexpected_deltas=("backup-$active_digest.delta" "$non_hex-$active_digest.delta" "$active_digest-$non_hex.delta")
for name in "${unexpected_deltas[@]}"; do
    printf 'keep' > "repos/test/summaries/$name"
done
$FLATPAK build-update-repo --no-update-appstream repos/test >&2
for name in "${unexpected_deltas[@]}"; do
    assert_streq "$(cat "repos/test/summaries/$name")" "keep"
done

ok "preserve files outside the summary delta naming convention"

done_testing
