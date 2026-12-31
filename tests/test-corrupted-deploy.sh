#!/bin/bash
#
# SPDX-License-Identifier: LGPL-2.0-or-later

set -euo pipefail

# shellcheck source=tests/libtest.sh
. "$(dirname "$0")/libtest.sh"

skip_revokefs_without_fuse

# Test that a corrupted deploy file is an error rather than a crash, and that it
# doesn't affect other refs
# https://github.com/flatpak/flatpak/issues/4982

setup_repo
${FLATPAK} ${U} install -y test-repo org.test.Hello >&2

HELLO_DEPLOY=${FL_DIR}/app/org.test.Hello/$ARCH/master/active/deploy
LOCALE_DEPLOY=${FL_DIR}/runtime/org.test.Hello.Locale/$ARCH/master/active/deploy
cp ${HELLO_DEPLOY} hello-deploy

for kind in empty truncated zeroed; do
    cp --remove-destination hello-deploy ${HELLO_DEPLOY}
    corrupt_file ${kind} ${HELLO_DEPLOY}

    # G_DEBUG='' to avoid the warning being fatal
    G_DEBUG='' ${FLATPAK} ${U} list -a --columns=application > list-log 2> list-err
    assert_file_has_content list-log "^org\.test\.Platform$"
    assert_not_file_has_content list-log "^org\.test\.Hello$"
    assert_file_has_content list-err "Deploy data for app/org\.test\.Hello/.* is corrupted"

    for cmd in "info" "run" "update -y"; do
        if ${FLATPAK} ${U} ${cmd} org.test.Hello > /dev/null 2> err; then
            assert_not_reached "${cmd} should fail if the deploy data is corrupted"
        fi
        assert_file_has_content err "^error: .*Deploy data for app/org\.test\.Hello/.* is corrupted"
    done
done

ok "corrupted deploy data is an error"

# Updating everything skips the corrupted ref, but updates the others
OLD_COMMIT=$(${FLATPAK} ${U} info --show-commit org.test.Platform)
${FLATPAK} build-commit-from --force --no-update-summary ${FL_GPGARGS} \
    --src-ref=runtime/org.test.Platform/$ARCH/master repos/test runtime/org.test.Platform/$ARCH/master >&2
update_repo
${FLATPAK} ${U} update -y > /dev/null 2> err
assert_file_has_content err "Unable to update app/org\.test\.Hello/.* is corrupted"
assert_not_streq "$(${FLATPAK} ${U} info --show-commit org.test.Platform)" "${OLD_COMMIT}"

ok "update skips refs with corrupted deploy data"

# The remote is still in use, even if only by a corrupted ref
if ${FLATPAK} ${U} remote-delete test-repo < /dev/null > out 2> err; then
    assert_not_reached "remote-delete should fail if there is a corrupted ref from the remote"
fi
assert_file_has_content out "app/org\.test\.Hello/"
assert_file_has_content err "Can't remove remote 'test-repo' with installed ref"

ok "corrupted deploy keeps its remote in use"

${FLATPAK} ${U} install -y test-repo org.test.Hello >&2
cmp ${HELLO_DEPLOY} hello-deploy >&2

ok "install replaces a corrupted deploy"

# An extension that is in use isn't considered unused if it is corrupted
corrupt_file empty ${LOCALE_DEPLOY}
${FLATPAK} ${U} uninstall -y --unused >&2
assert_has_file ${LOCALE_DEPLOY}

ok "uninstall --unused keeps corrupted deploys"

corrupt_file empty ${HELLO_DEPLOY}
${FLATPAK} ${U} uninstall -y org.test.Hello >&2
${FLATPAK} ${U} uninstall -y org.test.Hello.Locale >&2
assert_not_has_dir ${FL_DIR}/app/org.test.Hello
assert_not_has_dir ${FL_DIR}/runtime/org.test.Hello.Locale
ostree --repo=${FL_DIR}/repo refs --list > refs
assert_not_file_has_content refs "test-repo:app/org\.test\.Hello/"

ok "uninstall removes corrupted deploys"

done_testing
