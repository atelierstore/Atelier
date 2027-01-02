#!/bin/sh
# Builds sign_in.rs, the sign-in check's one try (#66), for this machine, on
# Atelier's own Apple ID code: build-rust.sh --host makes idevice-ffi with
# Atelier's modules and isideload as the app has them, then sign_in.rs goes
# in as one of idevice-ffi's examples, with the app's features. Works on
# Linux and macOS, with cargo. Prints the tool's path last.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
BRIDGE="$HERE/../../Packages/IDeviceBridge"
FFI="$BRIDGE/vendor/idevice/ffi"

"$BRIDGE/build-rust.sh" --host >&2
# The features build-rust.sh builds idevice-ffi with, so the example reuses
# that build rather than making another.
FEATURES=$(sed -n 's/^FEATURES="\(.*\)"$/\1/p' "$BRIDGE/build-rust.sh")
if [ -z "$FEATURES" ]; then
	echo "Couldn't read FEATURES from build-rust.sh" >&2
	exit 1
fi
mkdir -p "$FFI/examples"
cp "$HERE/sign_in.rs" "$FFI/examples/atelier_sign_in.rs"
( cd "$FFI" && cargo build --release --example atelier_sign_in \
	--no-default-features --features "$FEATURES" >&2 )
echo "$BRIDGE/vendor/idevice/target/release/examples/atelier_sign_in"
