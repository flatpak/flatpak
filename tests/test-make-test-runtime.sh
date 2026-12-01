#!/bin/bash

set -euo pipefail

# shellcheck source=tests/libtest.sh
. "$(dirname "$0")/libtest.sh"

name=$'test\nbinary\n'
cp "$(type -P true)" "$name"
PATH="$PWD:$PATH" "$test_srcdir/make-test-runtime.sh" repo org.test.Platform master "" "" "$name"
ostree cat --repo=repo "runtime/org.test.Platform/$ARCH/master" "/files/bin/$name" | cmp - "$name"
ok "runtime preserves newlines in executable names"

done_testing
