#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

DEFAULT_TAG="pockettts-v0.6.2"
DEFAULT_REPO="espeon/Kanagawa"
UPSTREAM_REPO="https://github.com/babybirdprd/pocket-tts.git"
UPSTREAM_COMMIT="dbf78c816cd83c89f11dbeb9d87290ad0a3dccd0"

DEST_DIR="${REPO_ROOT}/Packages/KanagawaKit/Binaries"
MODE="download"
FORCE=0
UPDATE_BINDINGS=0
PACKAGE_OUT_DIR="/tmp/pockettts-dist"
DOWNLOAD_URL="${POCKETTTS_XCFRAMEWORK_URL:-}"
TAG="${POCKETTTS_TAG:-$DEFAULT_TAG}"

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Fetch or build Packages/KanagawaKit/Binaries/PocketTTS.xcframework
(macos-arm64, ios-arm64, ios-arm64-simulator).

Options:
  --force              Re-download or rebuild even if PocketTTS.xcframework is already present
  --url <url>          Download PocketTTS.xcframework.zip from a custom URL
  --dest <dir>         Target Binaries directory (default: Packages/KanagawaKit/Binaries)
  --build              Clone upstream pocket-tts (${UPSTREAM_COMMIT:0:12}) and compile from source
  --update-bindings    With --build, also refresh PocketTTSBindings.swift from UniFFI output
  --package [out-dir]  Zip the local PocketTTS.xcframework + .sha256 (default: /tmp/pockettts-dist)
  -h, --help           Show this help message

Environment:
  POCKETTTS_XCFRAMEWORK_URL  Override download URL
  POCKETTTS_TAG              Release tag when using default GitHub URL (default: ${DEFAULT_TAG})
  POCKETTTS_SHA256           Expected SHA-256 hex digest for the downloaded zip
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --force)
            FORCE=1
            shift
            ;;
        --url)
            [[ $# -ge 2 ]] || { echo "error: --url requires a value" >&2; exit 2; }
            DOWNLOAD_URL="$2"
            shift 2
            ;;
        --url=*)
            DOWNLOAD_URL="${1#*=}"
            shift
            ;;
        --dest)
            [[ $# -ge 2 ]] || { echo "error: --dest requires a value" >&2; exit 2; }
            DEST_DIR="$2"
            shift 2
            ;;
        --dest=*)
            DEST_DIR="${1#*=}"
            shift
            ;;
        --build)
            MODE="build"
            shift
            ;;
        --update-bindings)
            UPDATE_BINDINGS=1
            shift
            ;;
        --package)
            MODE="package"
            if [[ $# -ge 2 && "$2" != -* ]]; then
                PACKAGE_OUT_DIR="$2"
                shift 2
            else
                shift
            fi
            ;;
        --package=*)
            MODE="package"
            PACKAGE_OUT_DIR="${1#*=}"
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

namespace_headers() {
    local xcf="$1"
    local slice headers_dir target_dir file
    for slice in macos-arm64 ios-arm64 ios-arm64-simulator; do
        headers_dir="${xcf}/${slice}/Headers"
        target_dir="${headers_dir}/pocket_tts_iosFFI"
        for file in pocket_tts_iosFFI.h module.modulemap; do
            if [[ -f "${headers_dir}/${file}" ]]; then
                mkdir -p "$target_dir"
                mv "${headers_dir}/${file}" "${target_dir}/${file}"
            fi
        done
    done
}

validate_xcframework() {
    local xcf="$1"
    local required=(
        "${xcf}/Info.plist"
        "${xcf}/macos-arm64/libpocket_tts_ios.a"
        "${xcf}/ios-arm64/libpocket_tts_ios.a"
        "${xcf}/ios-arm64-simulator/libpocket_tts_ios.a"
        "${xcf}/macos-arm64/Headers/pocket_tts_iosFFI/pocket_tts_iosFFI.h"
        "${xcf}/macos-arm64/Headers/pocket_tts_iosFFI/module.modulemap"
        "${xcf}/ios-arm64/Headers/pocket_tts_iosFFI/pocket_tts_iosFFI.h"
        "${xcf}/ios-arm64/Headers/pocket_tts_iosFFI/module.modulemap"
        "${xcf}/ios-arm64-simulator/Headers/pocket_tts_iosFFI/pocket_tts_iosFFI.h"
        "${xcf}/ios-arm64-simulator/Headers/pocket_tts_iosFFI/module.modulemap"
    )
    local path
    for path in "${required[@]}"; do
        if [[ ! -f "$path" ]]; then
            return 1
        fi
    done
    return 0
}

install_xcframework() {
    local src_xcf="$1"
    local dest_parent="$2"
    mkdir -p "$dest_parent"
    local staged="${dest_parent}/.PocketTTS.xcframework.staging.$$"
    local target="${dest_parent}/PocketTTS.xcframework"
    rm -rf "$staged"
    cp -R "$src_xcf" "$staged"
    rm -rf "$target"
    mv "$staged" "$target"
}

if [[ "$MODE" == "package" ]]; then
    SRC_XCF="${DEST_DIR}/PocketTTS.xcframework"
    if ! validate_xcframework "$SRC_XCF"; then
        echo "error: valid PocketTTS.xcframework not found at ${SRC_XCF}" >&2
        echo "Run './Scripts/fetch-pockettts.sh --build' first to create it." >&2
        exit 1
    fi

    mkdir -p "$PACKAGE_OUT_DIR"
    ZIP_PATH="${PACKAGE_OUT_DIR}/PocketTTS.xcframework.zip"
    rm -f "$ZIP_PATH" "${ZIP_PATH}.sha256"

    echo "Packaging ${SRC_XCF} -> ${ZIP_PATH}..."
    ditto -c -k --sequesterRsrc --keepParent "$SRC_XCF" "$ZIP_PATH"
    (cd "$PACKAGE_OUT_DIR" && shasum -a 256 "PocketTTS.xcframework.zip" > "PocketTTS.xcframework.zip.sha256")

    echo ""
    echo "Created release artifacts:"
    echo "  ${ZIP_PATH}"
    echo "  ${ZIP_PATH}.sha256 ($(awk '{print $1}' "${ZIP_PATH}.sha256"))"
    echo ""
    echo "To upload to GitHub Releases:"
    echo "  gh release create ${TAG} \"${ZIP_PATH}\" \"${ZIP_PATH}.sha256\" --repo ${DEFAULT_REPO} --title \"PocketTTS ${TAG}\" --notes \"Prebuilt 3-slice PocketTTS.xcframework (macOS arm64, iOS arm64, iOS Simulator arm64)\""
    exit 0
fi

TARGET_XCF="${DEST_DIR}/PocketTTS.xcframework"
if [[ "$FORCE" -eq 0 ]] && validate_xcframework "$TARGET_XCF"; then
    echo "PocketTTS.xcframework already installed at ${TARGET_XCF}"
    exit 0
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/kanagawa-pockettts.XXXXXX")"
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

if [[ "$MODE" == "download" ]]; then
    if [[ -z "$DOWNLOAD_URL" ]]; then
        DOWNLOAD_URL="https://github.com/${DEFAULT_REPO}/releases/download/${TAG}/PocketTTS.xcframework.zip"
    fi

    ARCHIVE_PATH="${WORK_DIR}/PocketTTS.xcframework.zip"
    echo "Downloading PocketTTS.xcframework from ${DOWNLOAD_URL}..."
    if ! curl -fSL --retry 2 --output "$ARCHIVE_PATH" "$DOWNLOAD_URL"; then
        echo "" >&2
        echo "error: failed to download PocketTTS.xcframework from ${DOWNLOAD_URL}" >&2
        echo "If the GitHub release asset has not been published yet, you can either:" >&2
        echo "  1. Build it locally from source (requires Rust + Xcode):" >&2
        echo "     ./Scripts/fetch-pockettts.sh --build" >&2
        echo "  2. Package an existing local XCFramework and upload it to GitHub Releases:" >&2
        echo "     ./Scripts/fetch-pockettts.sh --package" >&2
        echo "     gh release create ${TAG} /tmp/pockettts-dist/PocketTTS.xcframework.zip /tmp/pockettts-dist/PocketTTS.xcframework.zip.sha256 --repo ${DEFAULT_REPO}" >&2
        exit 1
    fi

    EXPECTED_SHA="${POCKETTTS_SHA256:-}"
    if [[ -z "$EXPECTED_SHA" ]]; then
        SHA_FILE="${WORK_DIR}/PocketTTS.xcframework.zip.sha256"
        if curl -fsSL --output "$SHA_FILE" "${DOWNLOAD_URL}.sha256" 2>/dev/null; then
            EXPECTED_SHA="$(awk 'NR==1 {print $1}' "$SHA_FILE")"
        fi
    fi

    if [[ -n "$EXPECTED_SHA" ]]; then
        ACTUAL_SHA="$(shasum -a 256 "$ARCHIVE_PATH" | awk '{print $1}')"
        if [[ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]]; then
            echo "error: SHA-256 mismatch for ${DOWNLOAD_URL}" >&2
            echo "  expected: ${EXPECTED_SHA}" >&2
            echo "  actual:   ${ACTUAL_SHA}" >&2
            exit 1
        fi
        echo "Verified SHA-256: ${ACTUAL_SHA}"
    fi

    UNPACK_DIR="${WORK_DIR}/unpacked"
    mkdir -p "$UNPACK_DIR"
    ditto -xk "$ARCHIVE_PATH" "$UNPACK_DIR"

    FOUND_XCF=""
    if [[ -d "${UNPACK_DIR}/PocketTTS.xcframework" ]]; then
        FOUND_XCF="${UNPACK_DIR}/PocketTTS.xcframework"
    else
        FOUND_XCF="$(find "$UNPACK_DIR" -maxdepth 3 -type d -name "PocketTTS.xcframework" | head -n 1 || true)"
    fi

    if [[ -n "$FOUND_XCF" ]]; then
        # Avoid ProcessXCFramework colliding on include/module.modulemap with executorch.xcframework.
        namespace_headers "$FOUND_XCF"
    fi

    if [[ -z "$FOUND_XCF" ]] || ! validate_xcframework "$FOUND_XCF"; then
        echo "error: downloaded archive did not contain a valid 3-slice PocketTTS.xcframework" >&2
        exit 1
    fi

    install_xcframework "$FOUND_XCF" "$DEST_DIR"
    echo "Installed PocketTTS.xcframework to ${TARGET_XCF}"
    exit 0
fi

# --build mode
for tool in git cargo rustup xcodebuild python3; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "error: required tool '${tool}' not found in PATH" >&2
        exit 1
    fi
done

RUST_TARGETS=(
    "aarch64-apple-darwin"
    "aarch64-apple-ios"
    "aarch64-apple-ios-sim"
)
INSTALLED_TARGETS="$(rustup target list --installed)"
for target in "${RUST_TARGETS[@]}"; do
    if ! grep -qx "$target" <<<"$INSTALLED_TARGETS"; then
        echo "Adding Rust target ${target}..."
        rustup target add "$target"
    fi
done

UPSTREAM_DIR="${WORK_DIR}/babybird-pocket-tts"
FFI_DIR="${WORK_DIR}/pockettts-ffi"

echo "Fetching upstream pocket-tts (${UPSTREAM_COMMIT})..."
mkdir -p "$UPSTREAM_DIR"
git -C "$UPSTREAM_DIR" init -q
git -C "$UPSTREAM_DIR" remote add origin "$UPSTREAM_REPO"
git -C "$UPSTREAM_DIR" fetch --depth 1 origin "$UPSTREAM_COMMIT"
git -C "$UPSTREAM_DIR" checkout -q FETCH_HEAD

echo "Applying offline local-file loading patches..."
python3 - "$UPSTREAM_DIR" <<'PYEOF'
import pathlib
import sys

root = pathlib.Path(sys.argv[1])

cargo_path = root / "crates/pocket-tts/Cargo.toml"
cargo_src = cargo_path.read_text()
old_deps = """# Dependencies for all non-WASM targets
[target.'cfg(not(target_arch = "wasm32"))'.dependencies]
hf-hub.workspace = true
memmap2.workspace = true
# sentencepiece removed - causes protobuf conflict with onnxruntime
# Using tokenizers crate's built-in SentencePiece support instead
tokenizers = { workspace = true, features = ["onig", "progressbar", "http"] }
intel-mkl-src.workspace = true"""
new_deps = """# Dependencies for all non-WASM targets
[target.'cfg(not(target_arch = "wasm32"))'.dependencies]
memmap2.workspace = true"""
if old_deps not in cargo_src:
    sys.exit("error: failed to patch crates/pocket-tts/Cargo.toml (anchor missing)")
cargo_path.write_text(cargo_src.replace(old_deps, new_deps, 1))

weights_path = root / "crates/pocket-tts/src/weights.rs"
weights_path.write_text("""use anyhow::Result;
use std::path::PathBuf;

#[cfg(not(target_arch = "wasm32"))]
pub fn download_if_necessary(file_path: &str) -> Result<PathBuf> {
    if file_path.starts_with("hf://") {
        anyhow::bail!("Offline build: hf:// downloads are handled by Swift");
    }
    Ok(PathBuf::from(file_path))
}
""")

tts_model_path = root / "crates/pocket-tts/src/tts_model.rs"
tts_model_src = tts_model_path.read_text()
old_tail = """        Self::from_config_and_vb(
            config,
            defaults::TEMPERATURE,
            defaults::LSD_DECODE_STEPS,
            defaults::EOS_THRESHOLD,
            None,
            conditioner,
            vb,
        )
    }"""
new_tail = """        Self::from_config_and_vb(
            config,
            defaults::TEMPERATURE,
            defaults::LSD_DECODE_STEPS,
            defaults::EOS_THRESHOLD,
            None,
            conditioner,
            vb,
        )
    }

    /// Load memory-mapped model from local files (offline, zero hf-hub calls)
    #[cfg(not(target_arch = "wasm32"))]
    pub fn load_from_local_files(
        config_yaml: &[u8],
        weights_path: &std::path::Path,
        tokenizer_path: &std::path::Path,
        temp: f32,
    ) -> Result<Self> {
        let config: Config = serde_yaml::from_slice(config_yaml)?;
        let device = Device::Cpu;
        let dtype = DType::F32;

        let vb = unsafe { VarBuilder::from_mmaped_safetensors(&[weights_path], dtype, &device)? };
        let conditioner = LUTConditioner::new(
            config.flow_lm.lookup_table.n_bins,
            tokenizer_path,
            config.flow_lm.lookup_table.dim,
            config.flow_lm.transformer.d_model,
            vb.pp("flow_lm.conditioner"),
        )?;

        Self::from_config_and_vb(
            config,
            temp,
            defaults::LSD_DECODE_STEPS,
            defaults::EOS_THRESHOLD,
            None,
            conditioner,
            vb,
        )
    }"""
if tts_model_src.count(old_tail) != 1:
    sys.exit("error: failed to patch crates/pocket-tts/src/tts_model.rs (anchor missing or ambiguous)")
tts_model_path.write_text(tts_model_src.replace(old_tail, new_tail, 1))
PYEOF

cp -R "${SCRIPT_DIR}/pockettts-ffi" "$FFI_DIR"

OUTPUT_DIR="${FFI_DIR}/target/xcframework"
mkdir -p "${OUTPUT_DIR}/headers/pocket_tts_iosFFI" "${OUTPUT_DIR}/bindings"

pushd "$FFI_DIR" >/dev/null
for target in "${RUST_TARGETS[@]}"; do
    echo "Building libpocket_tts_ios.a for ${target}..."
    cargo build --release --target "$target"
done

echo "Generating UniFFI Swift bindings..."
cargo run --bin uniffi-bindgen generate src/pocket_tts.udl --language swift --out-dir "${OUTPUT_DIR}/bindings"

cat > "${OUTPUT_DIR}/headers/pocket_tts_iosFFI/module.modulemap" <<'EOF'
module pocket_tts_iosFFI {
    header "pocket_tts_iosFFI.h"
    export *
}
EOF
cp "${OUTPUT_DIR}/bindings/pocket_tts_iosFFI.h" "${OUTPUT_DIR}/headers/pocket_tts_iosFFI/"

echo "Assembling PocketTTS.xcframework..."
xcodebuild -create-xcframework \
    -library "${FFI_DIR}/target/aarch64-apple-darwin/release/libpocket_tts_ios.a" \
    -headers "${OUTPUT_DIR}/headers" \
    -library "${FFI_DIR}/target/aarch64-apple-ios/release/libpocket_tts_ios.a" \
    -headers "${OUTPUT_DIR}/headers" \
    -library "${FFI_DIR}/target/aarch64-apple-ios-sim/release/libpocket_tts_ios.a" \
    -headers "${OUTPUT_DIR}/headers" \
    -output "${OUTPUT_DIR}/PocketTTS.xcframework"
popd >/dev/null

if ! validate_xcframework "${OUTPUT_DIR}/PocketTTS.xcframework"; then
    echo "error: built PocketTTS.xcframework failed validation" >&2
    exit 1
fi

install_xcframework "${OUTPUT_DIR}/PocketTTS.xcframework" "$DEST_DIR"
echo "Built and installed PocketTTS.xcframework to ${TARGET_XCF}"

if [[ "$UPDATE_BINDINGS" -eq 1 ]]; then
    BINDINGS_DEST="${REPO_ROOT}/Packages/KanagawaKit/Sources/KanagawaCore/DJ/PocketTTSBindings.swift"
    cp "${OUTPUT_DIR}/bindings/pocket_tts_ios.swift" "$BINDINGS_DEST"
    echo "Updated ${BINDINGS_DEST}"
fi
