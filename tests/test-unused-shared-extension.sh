#!/bin/bash

set -euo pipefail

# shellcheck source=tests/libtest.sh
. "$(dirname "$0")/libtest.sh"

skip_without_bwrap

platform=org.test.Platform
extension=$platform.SharedData
app=org.test.Hello
"$(dirname "$0")/make-test-runtime.sh" repos/test "$platform" first "" ""
ostree checkout -U --repo=repos/test "runtime/$platform/$ARCH/first" platform
mkdir -p platform/files/share/shared-data
cat >> platform/metadata <<EOF
[Extension $extension]
directory=share/shared-data
version=shared
autodelete=true
EOF

for branch in first second; do
    ${FLATPAK} build-export --runtime --files=files repos/test platform "$branch" >&2
    mkdir -p "$branch/files"
    cat > "$branch/metadata" <<EOF
[Application]
name=$app
runtime=$platform/$ARCH/$branch
sdk=$platform/$ARCH/$branch
EOF
    ${FLATPAK} build-finish --no-inherit-permissions "$branch" >&2
    ${FLATPAK} build-export --disable-sandbox repos/test "$branch" "$branch" >&2
done

mkdir -p extension/{files,usr}
cat > extension/metadata <<EOF
[Runtime]
name=$extension
[ExtensionOf]
ref=runtime/$platform/$ARCH/first
EOF
echo shared > extension/files/marker
${FLATPAK} build-export --runtime repos/test extension shared >&2
${FLATPAK} remote-add --user --no-gpg-verify test-repo repos/test >&2
${FLATPAK} install --user -y test-repo "$app//first" "$app//second" >&2

assert_shared_marker_readable () {
    run_sh "$1" "cat /usr/share/shared-data/marker" > marker.txt
    assert_file_has_content marker.txt '^shared$'
}

assert_no_installed_refs () {
    ${FLATPAK} list --user --all --columns=ref > installed.txt
    assert_file_empty installed.txt
}

uninstall_app_and_clean_unused () {
    ${FLATPAK} uninstall --user -y "$app//$1" >&2
    ${FLATPAK} info --user "runtime/$platform/$ARCH/$1" >&2
    ${FLATPAK} uninstall --user -y --unused >&2
    ${FLATPAK} list --user --all --columns=ref | sort > installed.txt
}

assert_shared_marker_readable "$app//first"
assert_shared_marker_readable "$app//second"
uninstall_app_and_clean_unused first
printf '%s\n' "$app/$ARCH/second" "$platform/$ARCH/second" "$extension/$ARCH/shared" | sort > expected.txt
diff -u expected.txt installed.txt >&2
assert_shared_marker_readable "$app//second"

uninstall_app_and_clean_unused second
assert_file_empty installed.txt

ok "unused runtime cleanup preserves a shared extension until its last consumer is gone"

${FLATPAK} install --user -y test-repo "$app//first" "$app//second" >&2
${FLATPAK} uninstall --user -y "$app//first" "$platform//first" >&2
assert_shared_marker_readable "$app//second"
${FLATPAK} uninstall --user -y "$app//second" "$platform//second" >&2
assert_no_installed_refs
ok "explicit runtime uninstall preserves only the extensions still in use"

${FLATPAK} install --user -y --no-auto-pin test-repo "$platform//first" >&2
"$test_builddir/install-during-uninstall" "runtime/$platform/$ARCH/first" test-repo \
    "app/$app/$ARCH/second" "runtime/$extension/$ARCH/shared"
assert_shared_marker_readable "$app//second"
${FLATPAK} uninstall --user -y "$app//second" "$platform//second" >&2
ok "a runtime installed after cleanup planning keeps its shared extension"

export FLATPAK_DISABLE_REVOKEFS=yes
${FLATPAK} remote-add --system --no-gpg-verify test-repo repos/test >&2
${FLATPAK} install --system -y --no-auto-pin test-repo "$platform//first" >&2
"$test_builddir/install-during-uninstall" "runtime/$platform/$ARCH/first" test-repo \
    "app/$app/$ARCH/second" "runtime/$extension/$ARCH/shared" --system
${FLATPAK} info --system "$extension//shared" >&2
assert_shared_marker_readable "$app//second"
${FLATPAK} uninstall --user -y "$app//second" "$platform//second" >&2
${FLATPAK} uninstall --system -y "$extension//shared" >&2
ok "a user deployment made after planning protects a system extension"

${FLATPAK} install --user -y --no-auto-pin test-repo "$platform//first" "$platform//second" >&2
${FLATPAK} uninstall --user -y "$platform//first" >&2
assert_shared_marker_readable "$platform//second"
${FLATPAK} uninstall --user -y "$platform//second" >&2
assert_no_installed_refs
ok "uninstalling an unpinned runtime preserves the surviving runtime's extension"

${FLATPAK} install --user -y --no-auto-pin test-repo "$platform//first" >&2
${FLATPAK} uninstall --user -y --unused --no-related >&2
assert_no_installed_refs
ok "independently scheduled unused refs are removed in dependency order"

# The extension's SDK is the same runtime that declares its extension point.
sed -i "/^name=$extension\$/a sdk=$platform/$ARCH/first" extension/metadata
${FLATPAK} build-export --runtime repos/test extension shared >&2
for installation in user system; do
    ${FLATPAK} install "--$installation" -y --no-auto-pin test-repo "$platform//first" >&2
    flags=(--group)
    if [ "$installation" = system ]; then
        flags+=(--system)
    fi
    "$test_builddir/install-during-uninstall" "runtime/$platform/$ARCH/first" test-repo \
        "app/$app/$ARCH/second" "runtime/$extension/$ARCH/shared" "${flags[@]}"
    ${FLATPAK} info "--$installation" "$platform//first" >&2
    assert_shared_marker_readable "$app//second"
    ${FLATPAK} uninstall --user -y --no-related "$app//second" "$platform//second" >&2
    ${FLATPAK} uninstall "--$installation" -y --unused >&2
    ${FLATPAK} list "--$installation" --all --columns=ref > installed.txt
    assert_file_empty installed.txt
done
sed -i '/^sdk=/d' extension/metadata
${FLATPAK} build-export --runtime repos/test extension shared >&2
ok "unused runtime cycles are removed together in user and system installations"

${FLATPAK} build-export --runtime --files=files repos/obsolete platform first >&2
${FLATPAK} build-export --runtime repos/obsolete extension shared >&2
${FLATPAK} remote-add --user --no-gpg-verify obsolete repos/obsolete >&2
${FLATPAK} install --user -y --no-auto-pin obsolete "$platform//first" >&2
${FLATPAK} install --user -y test-repo "$app//second" >&2
${FLATPAK} info --user --show-origin "$extension//shared" > origin.txt
assert_file_has_content origin.txt '^obsolete$'
assert_shared_marker_readable "$app//second"
${FLATPAK} list --user --all --columns=ref | sort > before.txt
if ${FLATPAK} remote-delete --user obsolete > delete.log 2>&1; then
    assert_not_reached "deleted the remote owning a shared extension"
fi
assert_file_has_content delete.log "runtime/$extension/$ARCH/shared is still in use"
${FLATPAK} list --user --all --columns=ref | sort > after.txt
diff -u before.txt after.txt >&2
assert_shared_marker_readable "$app//second"
${FLATPAK} uninstall --user -y "$app//second" "$platform//second" "$platform//first" >&2
${FLATPAK} remote-delete --user obsolete >&2
ok "remote deletion refuses to remove refs needed outside the remote"

# Removing the second runtime must fail while its app is still installed.
${FLATPAK} install --user -y test-repo "$app//first" "$app//second" >&2
${FLATPAK} uninstall --user -y "$app//first" >&2
first_runtime="runtime/$platform/$ARCH/first"
second_runtime="runtime/$platform/$ARCH/second"
shared_ref="runtime/$extension/$ARCH/shared"
"$test_builddir/continue-after-error" "$first_runtime" uninstall "$second_runtime" "$shared_ref"
assert_shared_marker_readable "$app//second"
ok "a failed runtime uninstall preserves the shared extension"

# The new runtime metadata drops the extension, but the update cannot deploy.
${FLATPAK} install --user -y --no-auto-pin test-repo "$first_runtime" >&2
cp platform/metadata platform/metadata.orig
sed -i '/^\[Extension /,$d' platform/metadata
echo update > platform/files/update
${FLATPAK} build-export --runtime --files=files repos/test platform second >&2
min_free_space=$(ostree --repo="$FL_DIR/repo" config get core.min-free-space-size || :)
ostree --repo="$FL_DIR/repo" config set core.min-free-space-size 999TB
"$test_builddir/continue-after-error" "$first_runtime" update "$second_runtime" "$shared_ref"
assert_shared_marker_readable "$app//second"
if [ -n "$min_free_space" ]; then
    ostree --repo="$FL_DIR/repo" config set core.min-free-space-size "$min_free_space"
else
    ostree --repo="$FL_DIR/repo" config unset core.min-free-space-size
fi
mv platform/metadata.orig platform/metadata
${FLATPAK} build-export --runtime --files=files repos/test platform second >&2
ok "a failed runtime update preserves the extension used by the deployed version"

${FLATPAK} build-commit-from --src-repo=repos/test --end-of-life=obsolete repos/test "$second_runtime" >&2
${FLATPAK} update --user -y "$second_runtime" >&2
${FLATPAK} uninstall --user -y "$app//second" >&2
assert_no_installed_refs
ok "removing the last app removes its unused EOL runtime and its extension"

# Replace an app that declares the extension itself with one that uses it
# through its runtime. The replacement also downloads its own locale.
cat >> first/metadata <<EOF
[Extension $extension]
directory=shared-data
version=shared
autodelete=true
EOF
mkdir -p first/files/shared-data
${FLATPAK} build-export --disable-sandbox repos/test first first >&2
${FLATPAK} install --user -y test-repo "$app//first" >&2
replacement=org.test.Replacement
RUNTIME_BRANCH=second "$(dirname "$0")/make-test-app.sh" repos/test "$replacement" first "" >&2
${FLATPAK} build-commit-from --src-repo=repos/test --end-of-life-rebase="$app=$replacement" \
    repos/test "app/$app/$ARCH/first" >&2
${FLATPAK} update --user -y "$app//first" >&2
assert_shared_marker_readable "$replacement//first"
${FLATPAK} info --user "$replacement.Locale//first" >&2
${FLATPAK} uninstall --user -y "$replacement//first" >&2
${FLATPAK} list --user --all --columns=ref > installed.txt
assert_not_file_has_content installed.txt "$replacement.Locale/"
assert_not_file_has_content installed.txt "$app/"
ok "mixed uninstall and install preserves the shared extension and cleans up the app locale"

${FLATPAK} install --user -y test-repo "$replacement//first" >&2
${FLATPAK} install --user -y --no-auto-pin test-repo "$platform//first" >&2
${FLATPAK} build-commit-from --src-repo=repos/test --end-of-life=obsolete repos/test "$shared_ref" >&2
${FLATPAK} update --user -y "$shared_ref" >&2
${FLATPAK} uninstall --user -y "$replacement//first" >&2
assert_shared_marker_readable "$platform//first"
${FLATPAK} uninstall --user -y "$platform//first" >&2
${FLATPAK} list --user --all --columns=ref > installed.txt
assert_not_file_has_content installed.txt "$extension/"
ok "EOL extension cleanup respects surviving unpinned runtimes"
done_testing
