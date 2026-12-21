#!/bin/bash

set -euo pipefail

# shellcheck source=tests/libtest.sh
. "$(dirname "$0")/libtest.sh"

skip_revokefs_without_fuse

setup_repo
install_repo

# shellcheck disable=SC2086
DEPLOY=$(${FLATPAK} ${U} info --show-location org.test.Hello)

# Hold a read lock on files/.ref, as a running instance does
python3 -c '
import fcntl, sys, time
with open(sys.argv[1]) as f:
    fcntl.lockf(f, fcntl.LOCK_SH)
    open(sys.argv[2], "w").close()
    time.sleep(60)
' "${DEPLOY}/files/.ref" locked &
LOCK_PID=$!
while [ ! -e locked ]; do sleep 0.1; done

# shellcheck disable=SC2086
${FLATPAK} ${U} uninstall -y org.test.Hello >&2
# The running instance keeps its files
assert_has_dir "${FL_DIR}/.removed"
assert_not_has_dir "${DEPLOY}"

# The same commit again, while the old copy is still in use. Its
# uninstall has to move the deployment to the same place in .removed.
# shellcheck disable=SC2086
${FLATPAK} ${U} install -y test-repo org.test.Hello >&2
# shellcheck disable=SC2086
${FLATPAK} ${U} uninstall -y org.test.Hello >&2
assert_not_has_dir "${DEPLOY}"

kill "${LOCK_PID}"
wait "${LOCK_PID}" || true

# shellcheck disable=SC2086
${FLATPAK} ${U} install -y test-repo org.test.Hello >&2
assert_has_dir "${DEPLOY}"

ok "uninstall the same commit again while an old copy is in use"

# A failed uninstall leaves the app as it was
rm -rf "${FL_DIR}/.removed"
touch "${FL_DIR}/.removed"
# shellcheck disable=SC2086
if ${FLATPAK} ${U} uninstall -y org.test.Hello >&2; then
    assert_not_reached "uninstall with a file in place of .removed succeeded"
fi
rm -f "${FL_DIR}/.removed"
# shellcheck disable=SC2086
assert_streq "$(${FLATPAK} ${U} info --show-location org.test.Hello)" "${DEPLOY}"
assert_has_dir "${DEPLOY}"

ok "a failed uninstall keeps the app active"

touch "${FL_DIR}/.removed"
# shellcheck disable=SC2086
if ${FLATPAK} ${U} install -y --reinstall test-repo org.test.Hello >&2; then
    assert_not_reached "reinstall with a file in place of .removed succeeded"
fi
rm -f "${FL_DIR}/.removed"
# shellcheck disable=SC2086
assert_streq "$(${FLATPAK} ${U} info --show-location org.test.Hello)" "${DEPLOY}"

# shellcheck disable=SC2086
${FLATPAK} ${U} uninstall -y org.test.Hello >&2
assert_not_has_dir "${DEPLOY}"

ok "a failed reinstall keeps the app active"

done_testing
