#!/usr/bin/env bash
# Builds Pilot (pilot/) into pilot/bin/eshos-pilot.zst, the one file the ISO and
# the updates install, so nobody needs a compiler. Run it after changing pilot/.
# The first run downloads a Rust toolchain into ~/.cache/eshos, for itself only.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cache=${ESHOS_CACHE:-$HOME/.cache/eshos}
target=x86_64-unknown-linux-musl
export RUSTUP_HOME=$cache/rust/rustup CARGO_HOME=$cache/rust/cargo CARGO_TARGET_DIR=$cache/pilot-target
export PATH=$CARGO_HOME/bin:$PATH

if [[ ! -x $CARGO_HOME/bin/cargo ]]; then
  echo "Downloading Rust, once..."
  mkdir -p "$cache/rust"
  site=https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu
  curl -fsSL -o "$cache/rust/rustup-init" "$site/rustup-init"
  (cd "$cache/rust" && curl -fsSL "$site/rustup-init.sha256" | sed 's|\*.*/|*|' | sha256sum --check --quiet)
  chmod +x "$cache/rust/rustup-init"
  "$cache/rust/rustup-init" -y --quiet --no-modify-path --profile minimal --component clippy --target $target
fi

cd "$repo/pilot"
cargo test --quiet --locked --workspace --target $target
# No paths of this computer in the binary.
RUSTFLAGS="--remap-path-prefix=$HOME=~" cargo build --release --locked --target $target -p eshos-pilot
mkdir -p bin
zstd -19 -qf "$CARGO_TARGET_DIR/$target/release/eshos-pilot" -o bin/eshos-pilot.zst
ls -l "$CARGO_TARGET_DIR/$target/release/eshos-pilot" bin/eshos-pilot.zst
