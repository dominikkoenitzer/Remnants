#!/usr/bin/env bash
#
# Render the Arch PKGBUILD for a release.
#
#   build/linux/render-pkgbuild.sh <version> <distdir>
#
# The package pulls the published tarballs by URL, so its checksums can only be
# filled in once those tarballs exist. Run this against the directory holding the
# built assets; it writes <distdir>/PKGBUILD, and does nothing if no Linux tarball
# is present. An architecture that did not build in this run (a re-run after one
# of them failed) keeps the checksum from the release's SHA256SUMS, so the
# PKGBUILD that replaces the release's one still covers it. Needs gh for that.
set -euo pipefail

version=${1:?usage: render-pkgbuild.sh <version> <distdir>}
dist=${2:?usage: render-pkgbuild.sh <version> <distdir>}

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
template="$repo/resources/linux/arch/PKGBUILD.template"
site=$(cd "$repo" && node -p "require('./product.json').downloadUrl")
base="$site/releases/download/v$version"

if [ ! -f "$dist/Remnants-linux-x64-$version.tar.gz" ] && [ ! -f "$dist/Remnants-linux-arm64-$version.tar.gz" ]; then
	echo "No Linux tarball in $dist - skipping PKGBUILD."
	exit 0
fi

sources=$(mktemp)
release_sums=$(mktemp)
release_assets=$(mktemp)
err=$(mktemp)
trap 'rm -f "$sources" "$release_sums" "$release_assets" "$err"' EXIT
fetched=false
arches=()

stop() {
	echo "$1" >&2
	exit 1
}

# Only a release that does not exist or has no SHA256SUMS counts as having none.
fetch_sums() {
	if ! gh release view "v$version" --json assets --jq '.assets[].name' >"$release_assets" 2>"$err"; then
		if grep -q "release not found" "$err"; then
			return
		fi
		stop "Could not read the release v$version: $(head -n 1 "$err")"
	fi
	if ! grep -qx SHA256SUMS "$release_assets"; then
		return
	fi
	if ! gh release download "v$version" -p SHA256SUMS -O "$release_sums" --clobber 2>"$err"; then
		stop "Could not download SHA256SUMS of the release v$version: $(head -n 1 "$err")"
	fi
	# A whole file ends with a line break.
	if [ ! -s "$release_sums" ] || [ -n "$(tail -c 1 "$release_sums")" ]; then
		stop "SHA256SUMS of the release v$version came back empty or cut off."
	fi
}

# makepkg arch : the arch as it appears in our tarball names
for pair in x86_64:x64 aarch64:arm64; do
	makepkg_arch=${pair%%:*}
	dist_arch=${pair##*:}
	name="Remnants-linux-$dist_arch-$version.tar.gz"
	if [ -f "$dist/$name" ]; then
		sum=$(sha256sum "$dist/$name" | cut -d' ' -f1)
	else
		if ! $fetched; then
			fetch_sums
			fetched=true
		fi
		sum=$(awk -v name="$name" '$2 == name { print $1; exit }' "$release_sums")
		if [ -z "$sum" ]; then
			if [ -s "$release_sums" ] && grep -qxF "$name" "$release_assets"; then
				stop "SHA256SUMS of the release v$version has no line for $name, which is on the release. Run the Linux build again."
			fi
			if grep -qxF "$name" "$release_assets"; then
				stop "The release v$version has $name but no SHA256SUMS to take its checksum from. Run the release again with platforms=all."
			fi
			continue
		fi
	fi
	arches+=("'$makepkg_arch'")
	printf 'source_%s=("%s/%s")\n' "$makepkg_arch" "$base" "$name" >>"$sources"
	printf "sha256sums_%s=('%s')\n" "$makepkg_arch" "$sum" >>"$sources"
done

desc=$(cd "$repo" && node -p "require('./package.json').description || 'A clean, AI-free code editor built on Code - OSS'")
app=$(cd "$repo" && node -p "require('./product.json').applicationName")

sed -e "s|@@PKGVER@@|$version|g" \
	-e "s|@@APPNAME@@|$app|g" \
	-e "s|@@PKGDESC@@|$desc|g" \
	-e "s|@@ARCHES@@|${arches[*]}|g" \
	-e "s|@@URL@@|$site|g" \
	-e "/@@SOURCES@@/r $sources" \
	-e "/@@SOURCES@@/d" \
	"$template" >"$dist/PKGBUILD"

echo "Wrote $dist/PKGBUILD for ${arches[*]}"
