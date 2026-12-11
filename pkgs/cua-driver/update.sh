#!/usr/bin/env bash
#
# Bump pkgs/cua-driver/sources.json to the latest trycua/cua `cua-driver-rs`
# release, or to the release named by the first argument.
#
#   pkgs/cua-driver/update.sh                     # latest cua-driver-rs release
#   pkgs/cua-driver/update.sh 0.73.7              # a specific version
#   pkgs/cua-driver/update.sh cua-driver-rs-v0.73.7
#   pkgs/cua-driver/update.sh --force             # rewrite even if already pinned
#
# trycua/cua publishes many components (Python SDK, TypeScript SDK, the
# hyprland plugin, ...) from one repo, so `/releases/latest` is not reliable
# here: the newest release is almost always another component. The release
# list is scanned instead and the highest `cua-driver-rs-v<semver>` tag wins.
# (Upstream marks driver releases `prerelease: true`, so the prerelease flag is
# ignored and the tag shape does the filtering.) The repo also cuts releases far
# faster than it cuts driver releases, so a single page of 50 can contain no
# driver release at all; the list is paged (100 per page, GitHub's maximum)
# until a match turns up.
#
# Upstream publishes per-platform assets; only the two Linux flavours and the
# shared skill pack are pinned here:
#
#   cua-driver-rs-<version>-linux-{x86_64,arm64}.tar.gz   driver + cursor theme
#   cua-driver-rs-v<version>-skills.tar.gz                agent skill pack
#
# Hashes are computed with `nix store prefetch-file`, which is the same
# mechanism fetchurl uses at build time, so a bump can never disagree with the
# build. Assets land in the store, which the following build reuses.

set -euo pipefail

repo="trycua/cua"
tag_prefix="cua-driver-rs-v"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
sources_file="$script_dir/sources.json"

force=
version=
for arg in "$@"; do
  case "$arg" in
    -f | --force) force=1 ;;
    -h | --help)
      sed -n '3,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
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
  # Newest stable `cua-driver-rs-v<major>.<minor>.<patch>` tag. Upstream marks
  # these releases `prerelease: true` (the driver ships ahead of the rest of
  # the repo), so prerelease state is deliberately not used to filter; the
  # tag shape is. Pages are newest-first, but an older patch can be cut after a
  # newer one, so every match on the first page that has any is version-sorted.
  tag_re="^${tag_prefix}[0-9]+\.[0-9]+\.[0-9]+$"
  page=1
  while [ "$page" -le 5 ]; do
    version="$(
      curl --fail --silent --show-error --location \
        "https://api.github.com/repos/$repo/releases?per_page=100&page=$page" |
        jq --raw-output --arg re "$tag_re" \
          '.[] | select(.draft | not) | .tag_name | select(test($re))' |
        sort --version-sort |
        tail --lines=1
    )"
    if [ -n "$version" ]; then
      break
    fi
    page=$((page + 1))
  done
fi
# Accept `cua-driver-rs-v0.73.7`, `v0.73.7` and `0.73.7`.
version="${version#"$tag_prefix"}"
version="${version#v}"

if [ -z "$version" ] || [ "$version" = "null" ]; then
  echo "update.sh: could not determine a version" >&2
  exit 1
fi

if [ -z "$force" ] && [ -f "$sources_file" ]; then
  current="$(jq --raw-output '.version' "$sources_file")"
  if [ "$current" = "$version" ]; then
    echo "update.sh: pkgs/cua-driver is already on $version (use --force to rewrite)"
    exit 0
  fi
fi

base="https://github.com/$repo/releases/download/$tag_prefix$version"

prefetch_sri() {
  nix store prefetch-file --json "$1" | jq --raw-output '.hash'
}

declare -A url hash

for system in x86_64-linux aarch64-linux; do
  case "$system" in
    x86_64-linux) arch=x86_64 ;;
    aarch64-linux) arch=arm64 ;;
    *)
      echo "update.sh: unsupported system $system" >&2
      exit 1
      ;;
  esac

  url[$system]="$base/cua-driver-rs-$version-linux-$arch.tar.gz"

  echo "update.sh: hashing ${url[$system]}" >&2
  hash[$system]="$(prefetch_sri "${url[$system]}")"
done

# Upstream names the platform tarballs `cua-driver-rs-<version>-linux-<arch>`
# but the skill pack keeps the tag's `v` (`cua-driver-rs-v<version>-skills`).
skills_url="$base/cua-driver-rs-v$version-skills.tar.gz"
echo "update.sh: hashing $skills_url" >&2
skills_hash="$(prefetch_sri "$skills_url")"

tmp="$(mktemp "$script_dir/.sources.json.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

jq --null-input \
  --arg version "$version" \
  --arg x86_url "${url[x86_64-linux]}" \
  --arg x86_hash "${hash[x86_64-linux]}" \
  --arg arm_url "${url[aarch64-linux]}" \
  --arg arm_hash "${hash[aarch64-linux]}" \
  --arg skills_url "$skills_url" \
  --arg skills_hash "$skills_hash" \
  '{
    version: $version,
    sources: {
      "x86_64-linux": { url: $x86_url, hash: $x86_hash },
      "aarch64-linux": { url: $arm_url, hash: $arm_hash }
    },
    skills: { url: $skills_url, hash: $skills_hash }
  }' >"$tmp"

chmod 0644 "$tmp"
mv "$tmp" "$sources_file"
trap - EXIT

echo "update.sh: pkgs/cua-driver is now on $version" >&2
