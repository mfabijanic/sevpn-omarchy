#!/usr/bin/env bash
# Pin the sevpn package of a release in setup/sevpn.pin:
#
#   scripts/pin-sevpn.sh v0.6.1
#
# Reads the release's SHA256SUMS with gh, downloads the x86_64 package and checks it
# against that sum before writing the pin.
set -euo pipefail

tag=${1:-}
[[ $tag =~ ^v([0-9]+\.[0-9]+\.[0-9]+)$ ]] || { echo "Usage: $0 vX.Y.Z" >&2; exit 2; }
version=${BASH_REMATCH[1]}
repo=mfabijanic/sevpn
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
gh release download "$tag" --repo "$repo" --dir "$work" --pattern SHA256SUMS --pattern "sevpn-$version-*-x86_64.pkg.tar.zst"
(cd "$work" && sha256sum --check SHA256SUMS)

line=$(grep -E "  sevpn-$version-[0-9]+-x86_64\.pkg\.tar\.zst$" "$work/SHA256SUMS")
sha256=${line%%  *}
file=${line##*  }
[[ $sha256 =~ ^[0-9a-f]{64}$ ]] || { echo "No x86_64 package in SHA256SUMS" >&2; exit 1; }

cat > "$root/setup/sevpn.pin" <<PIN
# The sevpn package bin/sevpn-setup installs. Written by scripts/pin-sevpn.sh from the
# SHA256SUMS of the release; the checksum is checked before pacman sees the file.
version=$version
file=$file
sha256=$sha256
url=https://github.com/$repo/releases/download/$tag/$file
PIN
echo "Pinned $file ($sha256)"
