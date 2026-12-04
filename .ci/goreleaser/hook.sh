#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2023 Siemens AG
#
# SPDX-License-Identifier: Apache-2.0
#
# Author: Michael Adler <michael.adler@siemens.com>
set -euxo pipefail

# save stdout and stderr
exec 3>&1 4>&2

# restore stdout and stderr on exit
trap 'exec 2>&4 1>&3' 0 1 2 3

# redirect stdout and stderr to a file
exec 1>>dist/hook.log 2>&1

# full path to the binary
BINARY=$1
FNAME=$(basename "$BINARY")
DNAME=$(dirname "$BINARY")

TARGET_DIR=$(basename "$DNAME")
case "$TARGET_DIR" in
    wfx_linux_amd64* | wfxctl_linux_amd64* | wfx-viewer_linux_amd64*)
        "$BINARY" completion bash >"$DNAME/$FNAME".bash
        "$BINARY" completion fish >"$DNAME/$FNAME".fish
        "$BINARY" completion zsh >"${DNAME}/_${FNAME}"

        "$BINARY" man --dir "${DNAME}"
        find "${DNAME}" -name "*.1" -exec gzip -9nf {} +
        touch "$DNAME/.support-generated"
        ;;
esac

touch "$DNAME/.binary-built"

if [[ ${BUILD_DEBS:-} == true ]]; then
    (
        set +x
        ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
        DIST="$ROOT/dist"
        MARKER="$DIST/.debian-packages-built"
        LOCK="$DIST/.debian-packages-lock"

        # Per-target hooks run concurrently; wait for complete inputs and package once.
        [[ ! -e "$MARKER" ]] || exit 0
        [[ -f "$DIST/metadata.json" ]] || exit 0

        for binary in \
            wfx_linux_amd64_v1/wfx wfx-with-ui_linux_amd64_v1/wfx \
            wfxctl_linux_amd64_v1/wfxctl wfx-viewer_linux_amd64_v1/wfx-viewer \
            wfx_linux_arm64_v8.0/wfx wfx-with-ui_linux_arm64_v8.0/wfx \
            wfxctl_linux_arm64_v8.0/wfxctl wfx-viewer_linux_arm64_v8.0/wfx-viewer; do
            [[ -x "$DIST/$binary" ]] || exit 0
            [[ -f "$DIST/$(dirname "$binary")/.binary-built" ]] || exit 0
        done

        for support in wfx_linux_amd64_v1 wfxctl_linux_amd64_v1 wfx-viewer_linux_amd64_v1; do
            [[ -f "$DIST/$support/.support-generated" ]] || exit 0
        done

        mkdir "$LOCK" 2>/dev/null || exit 0
        trap 'rmdir "$LOCK"' EXIT
        [[ ! -e "$MARKER" ]] || exit 0

        "$ROOT/.ci/goreleaser/build-debs.sh"
        touch "$MARKER"
    ) >&3 2>&4
fi
