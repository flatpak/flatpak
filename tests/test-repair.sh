#!/bin/bash
#
# Copyright (C) 2021 Matthew Leeds <mwleeds@protonmail.com>
#
# SPDX-License-Identifier: LGPL-2.0-or-later

set -euo pipefail

# shellcheck source=tests/libtest.sh
. "$(dirname "$0")/libtest.sh"

setup_repo
${FLATPAK} ${U} install -y test-repo org.test.Hello >&2

# delete the object for files/bin/hello.sh
rm ${FL_DIR}/repo/objects/32/528a71363ad13e31c767c1a9fec19e0d26713dab1b577ede2c43d1cd977220.file

# dry run repair shouldn't replace the missing file
${FLATPAK} ${U} repair --dry-run >&2
assert_not_has_file ${FL_DIR}/repo/objects/32/528a71363ad13e31c767c1a9fec19e0d26713dab1b577ede2c43d1cd977220.file

# normal repair should replace the missing file
${FLATPAK} ${U} repair >&2
assert_has_file ${FL_DIR}/repo/objects/32/528a71363ad13e31c767c1a9fec19e0d26713dab1b577ede2c43d1cd977220.file

# app should've been reinstalled
${FLATPAK} ${U} list -d > list-log
assert_file_has_content list-log "org\.test\.Hello/"

ok "repair command handles missing files"

# Test that flatpak repair --reinstall-all does not change pin state
# https://github.com/flatpak/flatpak/issues/6565
# Reuse the repo and installation from the previous test.

# Clear any pins to ensure a known-empty state before repair
${FLATPAK} ${U} pin --remove "runtime/org.test.Platform/$ARCH/master" &>/dev/null || true

${FLATPAK} ${U} pin > pins-before
${FLATPAK} ${U} repair --reinstall-all >&2
${FLATPAK} ${U} pin > pins-after

# Pin state must be identical after repair
diff -q pins-before pins-after >/dev/null || \
    assert_not_reached "repair --reinstall-all changed pin state"
rm pins-before pins-after

# Clean up
${FLATPAK} ${U} uninstall -y org.test.Platform org.test.Hello >&2
${FLATPAK} ${U} remote-delete test-repo >&2

ok "repair --reinstall-all preserves pin state"

# Test that refs with a corrupted deploy file are reinstalled
# https://github.com/flatpak/flatpak/issues/4982

setup_repo
${FLATPAK} ${U} config --set languages de >&2
${FLATPAK} ${U} install -y test-repo org.test.Hello >&2

HELLO_DEPLOY=${FL_DIR}/app/org.test.Hello/$ARCH/master/active/deploy
LOCALE_DEPLOY=${FL_DIR}/runtime/org.test.Hello.Locale/$ARCH/master/active/deploy
cp ${HELLO_DEPLOY} hello-deploy
cp ${LOCALE_DEPLOY} locale-deploy
# Make sure this is a partial installation
readlink "$(dirname ${LOCALE_DEPLOY})" > locale-active
assert_file_has_content locale-active "-de$"

for kind in empty truncated zeroed; do
    corrupt_file ${kind} ${HELLO_DEPLOY}
    corrupt_file ${kind} ${LOCALE_DEPLOY}
    cp ${HELLO_DEPLOY} corrupted-deploy

    # A dry run reports the problem but changes nothing
    ${FLATPAK} ${U} repair --dry-run > dry-run-log 2>&1
    assert_file_has_content dry-run-log "^Deploy data for app/org\.test\.Hello/.* is corrupted$"
    assert_file_has_content dry-run-log "^Deploy data for runtime/org\.test\.Hello\.Locale/.* is corrupted$"
    assert_not_file_has_content dry-run-log "non-deployed ref"
    cmp ${HELLO_DEPLOY} corrupted-deploy >&2

    ${FLATPAK} ${U} repair >&2

    cmp ${HELLO_DEPLOY} hello-deploy >&2
    cmp ${LOCALE_DEPLOY} locale-deploy >&2
done

ok "repair reinstalls refs with corrupted deploy data"

# If there is a ref in several remotes, use the one with the deployed commit
${FLATPAK} ${U} remote-add --no-gpg-verify other-repo "http://127.0.0.1:$(cat httpd-port)/test" >&2
HELLO_COMMIT=$(${FLATPAK} ${U} info --show-commit org.test.Hello)
PLATFORM_COMMIT=$(${FLATPAK} ${U} info --show-commit org.test.Platform)

for origin in test-repo other-repo; do
    ${FLATPAK} ${U} install -y --reinstall ${origin} org.test.Hello >&2
    for remote in test-repo other-repo; do
        if [ ${remote} = ${origin} ]; then commit=${HELLO_COMMIT}; else commit=${PLATFORM_COMMIT}; fi
        mkdir -p "${FL_DIR}/repo/refs/remotes/${remote}/app/org.test.Hello/$ARCH"
        echo "${commit}" > "${FL_DIR}/repo/refs/remotes/${remote}/app/org.test.Hello/$ARCH/master"
    done

    corrupt_file empty ${HELLO_DEPLOY}
    ${FLATPAK} ${U} repair >&2
    assert_streq "$(${FLATPAK} ${U} info --show-origin org.test.Hello)" "${origin}"
done

ok "repair finds the origin of a corrupted deploy"

done_testing
