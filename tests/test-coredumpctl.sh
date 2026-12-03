#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later

set -euo pipefail

# flatpak-coredumpctl requires Python 3.10.
python3 -c 'import sys; sys.exit(sys.version_info < (3, 10))' || exit 77

script=$(realpath "$(dirname "$0")/../scripts/flatpak-coredumpctl")
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
cd "$tmpdir"
export TMPDIR="$PWD"
export PATH="$PWD:$PATH"

cat > coredumpctl <<'EOF'
#!/bin/bash
set -eu
[[ $# == 1 && $1 == dump ]]
readlink "/proc/$$/fd/1" > dump-path
echo 'Executable: /app/bin/demo' >&2
EOF

cat > flatpak <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >> flatpak-args
EOF
chmod +x coredumpctl flatpak

check_args() {
    local subcommand=$1
    shift
    printf '%s\n' "$subcommand" --filesystem=home "--filesystem=$TMPDIR" "$@" > expected
    diff -u expected flatpak-args
    rm dump-path flatpak-args
}

"$script" debug '--gdb-arguments=-ex backtrace' org.test.App
check_args run --command=gdb --devel org.test.App -c "$(<dump-path)" /app/bin/demo -ex backtrace

"$script" debug --debugger=lldb org.test.App
check_args run --command=lldb --devel org.test.App -c "$(<dump-path)" /app/bin/demo

"$script" debug --debugger=lldb '--debugger-arguments=-o bt' -b 'build dir'
check_args build 'build dir' lldb -c "$(<dump-path)" /app/bin/demo -o bt
