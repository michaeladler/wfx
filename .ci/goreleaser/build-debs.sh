#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Siemens AG
#
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

# GoReleaser outputs binaries/support files out-of-tree; stage them for debhelper's .install manifests.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
METADATA="$ROOT/dist/metadata.json"
VERSION=$(jq -er '.version | sub("^v"; "")' "$METADATA")
if [[ "$VERSION" == *-next ]]; then
    DEB_VERSION="${VERSION%-next}"
    DEB_VERSION="${DEB_VERSION//-/\~}+next"
else
    DEB_VERSION=${VERSION//-/\~}
fi
RELEASE_DATE=$(jq -er '.date' "$METADATA")
CHANGELOG_DATE=$(date -u -R --date="$RELEASE_DATE")
SOURCE_DATE_EPOCH=$(date -u --date="$RELEASE_DATE" +%s)
export SOURCE_DATE_EPOCH
OUTPUT="$ROOT/dist/debian-packages"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/wfx-deb.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$OUTPUT"
rm -f "$OUTPUT"/*.deb "$OUTPUT"/*_debian_SHA256SUMS

for arch in amd64 arm64; do
    case "$arch" in
        amd64) target=amd64_v1 ;;
        arm64) target=arm64_v8.0 ;;
    esac

    build="$TMP/$arch"
    mkdir -p "$build"
    cp -a "$ROOT/debian" "$build/"
    sed \
        -e "s/@VERSION@/$DEB_VERSION/" \
        -e "s/@UPSTREAM_VERSION@/$VERSION/" \
        -e "s/@DATE@/$CHANGELOG_DATE/" \
        "$ROOT/debian/changelog.in" >"$build/debian/changelog"

    payload="$build/debian/payload"
    for package in wfx wfx-with-ui wfxctl wfx-viewer; do
        binary=$package
        if [[ "$package" == wfx-with-ui ]]; then
            binary=wfx
        fi
        source="$ROOT/dist/${package}_linux_${target}/$binary"
        [[ -x "$source" ]] || {
            echo "missing release binary: $source" >&2
            exit 1
        }
        install -D -m 0755 "$source" "$payload/$package/usr/bin/$binary"
    done

    for tool in wfx wfxctl wfx-viewer; do
        package=$tool
        if [[ "$tool" == wfx ]]; then
            package=common
        fi
        support="$ROOT/dist/${tool}_linux_amd64_v1"
        install -D -m 0644 "$support/$tool.bash" \
            "$payload/$package/usr/share/bash-completion/completions/$tool"
        install -D -m 0644 "$support/_$tool" \
            "$payload/$package/usr/share/zsh/vendor-completions/_$tool"
        install -D -m 0644 "$support/$tool.fish" \
            "$payload/$package/usr/share/fish/completions/$tool.fish"

        compgen -G "$support/*.1.gz" >/dev/null || {
            echo "missing generated man pages in $support" >&2
            exit 1
        }
        man_dir="$payload/$package/usr/share/man/man1"
        mkdir -p "$man_dir"
        cp "$support"/*.1.gz "$man_dir/"
    done

    unit_dir="$payload/common/usr/lib/systemd/system"
    mkdir -p "$unit_dir"
    cp "$ROOT/share/systemd/wfx.service" \
        "$ROOT/share/systemd/wfx@.service" \
        "$ROOT/share/systemd/wfx@.socket" "$unit_dir/"
    install -D -m 0644 "$ROOT/debian/wfx.service.d/00-localhost.conf" \
        "$unit_dir/wfx.service.d/00-localhost.conf"

    (
        cd "$build"
        dpkg-checkbuilddeps -I -a "$arch"
        # Keep GoReleaser's cross-compilation environment out of this packaging-only step.
        env -u CC -u GOARCH -u GOOS DEB_RULES_REQUIRES_ROOT=no \
            dpkg-architecture -a "$arch" -c debian/rules binary
    )

    for package in wfx wfx-with-ui wfxctl wfx-viewer; do
        artifact="$TMP/${package}_${DEB_VERSION}_${arch}.deb"
        [[ -s "$artifact" ]] || {
            echo "missing Debian package: $artifact" >&2
            exit 1
        }
        install -m 0644 "$artifact" "$OUTPUT/"
    done
done

cd "$OUTPUT"
sha256sum wfx_*.deb wfx-with-ui_*.deb wfxctl_*.deb wfx-viewer_*.deb \
    >wfx_debian_SHA256SUMS
