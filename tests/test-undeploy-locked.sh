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

done_testing
