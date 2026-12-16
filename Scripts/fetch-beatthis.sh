#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

UPSTREAM_REPO="tillt/BeatIt"
UPSTREAM_COMMIT="8d5f9ed80ddcdb8bbaea63d3dea26f137d366d01"
BASE_URL="${BEATTHIS_BASE_URL:-https://raw.githubusercontent.com/${UPSTREAM_REPO}/${UPSTREAM_COMMIT}/models/BeatThis_small0.mlpackage}"

DEST_DIR="${REPO_ROOT}/Packages/KanagawaKit/Binaries"
FORCE=0
COMPILE=1

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Download BeatThis_small0.mlpackage (~9 MB, MIT) from ${UPSTREAM_REPO}
into Packages/KanagawaKit/Binaries/ and compile BeatThis_small0.mlmodelc.

Options:
  --dest <dir>    Target Binaries directory (default: Packages/KanagawaKit/Binaries)
  --no-compile    Skip 'xcrun coremlcompiler compile' step
  --force         Re-download and re-compile even if already present
  -h, --help      Show this help message

Environment:
  BEATTHIS_BASE_URL   Override base URL containing BeatThis_small0.mlpackage files
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dest)
            [[ $# -ge 2 ]] || { echo "error: --dest requires a value" >&2; exit 2; }
            DEST_DIR="$2"
            shift 2
            ;;
        --dest=*)
            DEST_DIR="${1#*=}"
            shift
            ;;
        --no-compile)
            COMPILE=0
            shift
            ;;
        --force)
            FORCE=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

PKG_DIR="${DEST_DIR}/BeatThis_small0.mlpackage"
COMPILED_DIR="${DEST_DIR}/BeatThis_small0.mlmodelc"

validate_pkg() {
    local d="$1"
    [[ -f "${d}/Manifest.json" ]] \
        && [[ -f "${d}/Data/com.apple.CoreML/model.mlmodel" ]] \
        && [[ -f "${d}/Data/com.apple.CoreML/weights/weight.bin" ]]
}

if [[ "$FORCE" -eq 0 ]] && validate_pkg "$PKG_DIR"; then
    echo "BeatThis_small0.mlpackage already installed at ${PKG_DIR}"
else
    WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/kanagawa-beatthis.XXXXXX")"
    trap 'rm -rf "$WORK_DIR"' EXIT

    STAGED="${WORK_DIR}/BeatThis_small0.mlpackage"
    mkdir -p "${STAGED}/Data/com.apple.CoreML/weights"

    echo "Downloading BeatThis_small0.mlpackage (${UPSTREAM_COMMIT:0:12})..."
    curl -fsSL --retry 2 --output "${STAGED}/Manifest.json" "${BASE_URL}/Manifest.json"
    curl -fsSL --retry 2 --output "${STAGED}/Data/com.apple.CoreML/model.mlmodel" "${BASE_URL}/Data/com.apple.CoreML/model.mlmodel"
    curl -fsSL --retry 2 --output "${STAGED}/Data/com.apple.CoreML/weights/weight.bin" "${BASE_URL}/Data/com.apple.CoreML/weights/weight.bin"

    if ! validate_pkg "$STAGED"; then
        echo "error: downloaded BeatThis_small0.mlpackage is incomplete" >&2
        exit 1
    fi

    mkdir -p "$DEST_DIR"
    rm -rf "$PKG_DIR"
    mv "$STAGED" "$PKG_DIR"
    echo "Installed BeatThis_small0.mlpackage to ${PKG_DIR}"
fi

if [[ "$COMPILE" -eq 1 ]]; then
    if [[ "$FORCE" -eq 0 ]] && [[ -d "$COMPILED_DIR" ]]; then
        echo "BeatThis_small0.mlmodelc already compiled at ${COMPILED_DIR}"
    elif xcrun --find coremlcompiler >/dev/null 2>&1; then
        echo "Compiling BeatThis_small0.mlmodelc..."
        rm -rf "$COMPILED_DIR"
        xcrun coremlcompiler compile "$PKG_DIR" "$DEST_DIR"
        echo "Compiled BeatThis_small0.mlmodelc at ${COMPILED_DIR}"
    else
        echo "note: coremlcompiler unavailable; Kanagawa will compile BeatThis_small0.mlpackage on first run."
    fi
fi
