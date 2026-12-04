#!/bin/sh
# Installs tools into a bare job container on a Forgejo runner (label `linux`,
# a fresh Ubuntu container, running as root). Usage: setup.sh base|node|rust|nextest...
# Read-only toolchain setup: no secrets, nothing is published.
set -eu

export DEBIAN_FRONTEND=noninteractive

base() {
  command -v git >/dev/null && command -v curl >/dev/null && command -v jq >/dev/null \
    && command -v cc >/dev/null && command -v xz >/dev/null && command -v xdg-open >/dev/null && return 0
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends ca-certificates curl git jq xz-utils build-essential xdg-utils
}

node() {
  want=$(sed -n 's/.*"node": *">=\([0-9]*\)".*/\1/p' package.json | head -n 1)
  if command -v node >/dev/null && [ "$(command node -p 'process.versions.node.split(".")[0]')" -ge "$want" ]; then
    :
  else
    case "$(uname -m)" in
      x86_64) arch=x64 ;;
      aarch64) arch=arm64 ;;
      *) echo "unsupported CPU: $(uname -m)"; exit 1 ;;
    esac
    base_url="https://nodejs.org/dist/latest-v${want}.x"
    file=$(curl -fsSL "$base_url/SHASUMS256.txt" | awk -v a="linux-$arch.tar.xz" '$2 ~ a"$" {print $2}')
    dl=$(mktemp -d)
    curl -fsSL -o "$dl/node.tar.xz" "$base_url/$file"
    # Verify against the checksum list published beside the tarball.
    sum=$(curl -fsSL "$base_url/SHASUMS256.txt" | awk -v f="$file" '$2 == f {print $1}')
    echo "$sum  $dl/node.tar.xz" | sha256sum -c -
    tar -C /usr/local --strip-components=1 -xJf "$dl/node.tar.xz"
    rm -rf "$dl"
  fi
  ver=$(sed -n 's/.*"packageManager": *"pnpm@\([^"]*\)".*/\1/p' package.json)
  command node --version
  # pnpm 12 ships its native binary through an install script; npm skips
  # install scripts of global packages unless told, and the bare wrapper left
  # behind cannot be spawned from node (ENOEXEC), which test:ci does.
  # Outside /usr/local/bin: the vscode tests assume pnpm is not in that fixed
  # fallback directory, as on GitHub's runners.
  npm install -g --silent --allow-scripts=pnpm --prefix /opt/pnpm "pnpm@$ver"
  export PATH="/opt/pnpm/bin:$PATH"
  [ -z "${GITHUB_PATH:-}" ] || echo /opt/pnpm/bin >> "$GITHUB_PATH"
  pnpm --version
}

rust() {
  if ! command -v rustup >/dev/null && [ ! -x "$HOME/.cargo/bin/rustup" ]; then
    curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain none
  fi
  export PATH="$HOME/.cargo/bin:$PATH"
  # rust-toolchain.toml pins the channel, components and targets.
  rustup toolchain install
  cargo --version
}

nextest() {
  export PATH="$HOME/.cargo/bin:$PATH"
  command -v cargo-nextest >/dev/null && return 0
  case "$(uname -m)" in
    x86_64) url=https://get.nexte.st/latest/linux ;;
    aarch64) url=https://get.nexte.st/latest/linux-arm ;;
    *) echo "unsupported CPU: $(uname -m)"; exit 1 ;;
  esac
  mkdir -p "$HOME/.cargo/bin"
  curl -fsSL "$url" | tar -xzf - -C "$HOME/.cargo/bin"
}

for step in "$@"; do "$step"; done
