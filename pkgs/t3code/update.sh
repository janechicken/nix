#!/usr/bin/env bash
#
# Bump pkgs/t3code/sources.json to the latest pingdotgg/t3code release, or to
# the release named by the first argument.
#
#   pkgs/t3code/update.sh              # latest GitHub release
#   pkgs/t3code/update.sh v0.1.14      # a specific tag
#   pkgs/t3code/update.sh --force      # rewrite even if already pinned
#
# Upstream publishes per-platform assets; only the two Linux flavours are
# pinned here:
#
#   T3-Code-<version>-{amd64,arm64}.deb         electron-builder desktop app
#   t3-<version>-linux-{x64,arm64}.tar.gz       CLI + client + resource monitor
#
# Hashes are computed with `nix store prefetch-file`, which is the same
# mechanism fetchurl uses at build time, so a bump can never disagree with the
# build. Assets land in the store, which the following build reuses.

set -euo pipefail

repo="pingdotgg/t3code"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
sources_file="$script_dir/sources.json"

force=
version=
for arg in "$@"; do
  case "$arg" in
    -f | --force) force=1 ;;
    -h | --help)
      sed -n '3,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    -*)
      echo "update.sh: unknown option: $arg" >&2
      exit 2
      ;;
    *)
      if [ -n "$version" ]; then
        echo "update.sh: more than one version given" >&2
        exit 2
      fi
      version="$arg"
      ;;
  esac
done

for tool in curl jq nix; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "update.sh: '$tool' is required but not in PATH" >&2
    exit 1
  }
done

if [ -z "$version" ]; then
  version="$(
    curl --fail --silent --show-error --location \
      "https://api.github.com/repos/$repo/releases/latest" |
      jq --raw-output '.tag_name'
  )"
fi
# Accept both `v0.1.14` and `0.1.14`.
version="${version#v}"

if [ -z "$version" ] || [ "$version" = "null" ]; then
  echo "update.sh: could not determine a version" >&2
  exit 1
fi

if [ -z "$force" ] && [ -f "$sources_file" ]; then
  current="$(jq --raw-output '.version' "$sources_file")"
  if [ "$current" = "$version" ]; then
    echo "update.sh: pkgs/t3code is already on $version (use --force to rewrite)"
    exit 0
  fi
fi

base="https://github.com/$repo/releases/download/v$version"

prefetch_sri() {
  nix store prefetch-file --json "$1" | jq --raw-output '.hash'
}

declare -A deb_url deb_hash cli_url cli_hash

for system in x86_64-linux aarch64-linux; do
  case "$system" in
    x86_64-linux) deb_arch=amd64; cli_arch=x64 ;;
    aarch64-linux) deb_arch=arm64; cli_arch=arm64 ;;
    *)
      echo "update.sh: unsupported system $system" >&2
      exit 1
      ;;
  esac

  deb_url[$system]="$base/T3-Code-$version-$deb_arch.deb"
  cli_url[$system]="$base/t3-$version-linux-$cli_arch.tar.gz"

  echo "update.sh: hashing ${deb_url[$system]}" >&2
  deb_hash[$system]="$(prefetch_sri "${deb_url[$system]}")"
  echo "update.sh: hashing ${cli_url[$system]}" >&2
  cli_hash[$system]="$(prefetch_sri "${cli_url[$system]}")"
done

tmp="$(mktemp "$script_dir/.sources.json.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

jq --null-input \
  --arg version "$version" \
  --arg x86_deb_url "${deb_url[x86_64-linux]}" \
  --arg x86_deb_hash "${deb_hash[x86_64-linux]}" \
  --arg x86_cli_url "${cli_url[x86_64-linux]}" \
  --arg x86_cli_hash "${cli_hash[x86_64-linux]}" \
  --arg arm_deb_url "${deb_url[aarch64-linux]}" \
  --arg arm_deb_hash "${deb_hash[aarch64-linux]}" \
  --arg arm_cli_url "${cli_url[aarch64-linux]}" \
  --arg arm_cli_hash "${cli_hash[aarch64-linux]}" \
  '{
    version: $version,
    sources: {
      "x86_64-linux": {
        deb: { url: $x86_deb_url, hash: $x86_deb_hash },
        cli: { url: $x86_cli_url, hash: $x86_cli_hash }
      },
      "aarch64-linux": {
        deb: { url: $arm_deb_url, hash: $arm_deb_hash },
        cli: { url: $arm_cli_url, hash: $arm_cli_hash }
      }
    }
  }' >"$tmp"

chmod 0644 "$tmp"
mv "$tmp" "$sources_file"
trap - EXIT

echo "update.sh: pkgs/t3code is now on $version" >&2
