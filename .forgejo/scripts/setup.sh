#!/bin/sh
# Installs tools into a bare job container on a Forgejo runner (labels `linux`
# and `amd64`; a fresh Ubuntu container, running as root). Usage: setup.sh base|node|rust|nextest...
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
    # Exact version and checksums are pinned here, not read from the download host.
    node_version=26.14.0
    case "$(uname -m)" in
      x86_64) arch=x64; sum=9d71dc178e15eb59247e7acfc863b1ad501d0c8feffbec81ff775d43cfb0e8f1 ;;
      aarch64) arch=arm64; sum=99064162db575e6a4cf77a6c34ea278b41d535808078766ec6ebd833915e872b ;;
      *) echo "unsupported CPU: $(uname -m)"; exit 1 ;;
    esac
    dl=$(mktemp -d)
    curl -fsSL -o "$dl/node.tar.xz" "https://nodejs.org/dist/v${node_version}/node-v${node_version}-linux-${arch}.tar.xz"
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
    # rustup-init is pinned to a version and checked against its sha256.
    rustup_version=1.29.3
    case "$(uname -m)" in
      x86_64) triple=x86_64-unknown-linux-gnu; sum=b1c8cb14e30889e7e2999e6b69e62d9e9b9ffc0f4df8180564d306d9680e6c55 ;;
      aarch64) triple=aarch64-unknown-linux-gnu; sum=9f608c142e0e38a78957d0661ba1dfaf0b6fb37184cfaa4b9a0aa57af6184282 ;;
      *) echo "unsupported CPU: $(uname -m)"; exit 1 ;;
    esac
    dl=$(mktemp -d)
    curl -fsSL -o "$dl/rustup-init" "https://static.rust-lang.org/rustup/archive/${rustup_version}/${triple}/rustup-init"
    echo "$sum  $dl/rustup-init" | sha256sum -c -
    chmod +x "$dl/rustup-init"
    "$dl/rustup-init" -y --profile minimal --default-toolchain none
    rm -rf "$dl"
  fi
  export PATH="$HOME/.cargo/bin:$PATH"
  # rust-toolchain.toml pins the channel, components and targets.
  rustup toolchain install
  cargo --version
}

nextest() {
  export PATH="$HOME/.cargo/bin:$PATH"
  command -v cargo-nextest >/dev/null && return 0
  # Pinned version and sha256 per CPU.
  nextest_version=0.9.152
  case "$(uname -m)" in
    x86_64) build=linux; sum=d039b43c3e0958441b6ad0a39c8884d018b3d2e8fb9928f209074b1100b5e17a ;;
    aarch64) build=linux-arm; sum=ca1f81a5b86533eb45ab97e0064aa88e925e53aab9a698ca6331a7cad1f85f07 ;;
    *) echo "unsupported CPU: $(uname -m)"; exit 1 ;;
  esac
  mkdir -p "$HOME/.cargo/bin"
  dl=$(mktemp -d)
  curl -fsSL -o "$dl/nextest.tgz" "https://get.nexte.st/${nextest_version}/${build}"
  echo "$sum  $dl/nextest.tgz" | sha256sum -c -
  tar -xzf "$dl/nextest.tgz" -C "$HOME/.cargo/bin"
  rm -rf "$dl"
}

for step in "$@"; do "$step"; done
