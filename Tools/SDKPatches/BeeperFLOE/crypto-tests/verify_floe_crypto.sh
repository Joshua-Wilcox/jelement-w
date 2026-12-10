#!/usr/bin/env bash
# Runs bounded matrix-sdk-crypto FLOE + V2 attachment decryption tests against
# an already-patched matrix-rust-sdk checkout, including all public Snowflake
# Labs KATs (Go/Rust/C++/Java) and independent Go MSC4571 vectors.
#
# Usage:
#   Tools/SDKPatches/BeeperFLOE/crypto-tests/verify_floe_crypto.sh /path/to/patched-matrix-rust-sdk

set -euo pipefail

if [[ $# -lt 1 ]]; then
    echo "Usage: $0 <path-to-patched-matrix-rust-sdk>" >&2
    exit 2
fi

SDK_DIR="$(cd "$1" && pwd)"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

export FLOE_KATS_DIR="${SCRIPT_DIR}/floe-kats"
export FLOE_MSC4571_VECTORS="${SCRIPT_DIR}/msc4571_go_vectors.json"

echo "Running matrix-sdk-crypto file_encryption unit tests..."
cargo test --manifest-path "${SDK_DIR}/Cargo.toml" -p matrix-sdk-crypto --lib file_encryption

echo "Running matrix-sdk-crypto attachment doctests..."
cargo test --manifest-path "${SDK_DIR}/Cargo.toml" -p matrix-sdk-crypto --doc Attachment

echo "Running matrix-sdk-crypto clippy (-D warnings)..."
cargo clippy --manifest-path "${SDK_DIR}/Cargo.toml" -p matrix-sdk-crypto --all-targets -- -D warnings
cargo clippy --manifest-path "${SDK_DIR}/Cargo.toml" -p matrix-sdk-crypto --no-default-features -- -D warnings
cargo clippy --manifest-path "${SDK_DIR}/Cargo.toml" -p matrix-sdk-crypto --features rust-x509-verifier-impl -- -D warnings
