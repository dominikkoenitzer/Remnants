#!/usr/bin/env bash
#
# Write the notes and SHA256SUMS of a version's release, as the release now
# stands:
#
#   build/describe-release.sh <version> <dist>
#
# <dist> holds the files this run built. Both files cover every asset on the
# release, not only what this run rebuilt, so a single-platform re-run cannot
# drop the other platforms from either. SHA256SUMS is also left in the current
# folder, where the provenance step reads it. Needs gh with a token that may
# write releases.
#
# Everything is read before anything is written: when the asset list, this
# run's checksums or the release's SHA256SUMS cannot be read, the list names
# no asset, or the new SHA256SUMS would have no line for a file on the release
# or an outdated one, the release keeps the notes and SHA256SUMS it had.
set -euo pipefail

version=${1:?usage: describe-release.sh <version> <dist>}
dist=${2:?usage: describe-release.sh <version> <dist>}

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
tag="v$version"
listed=$(mktemp)
assets=$(mktemp)
notes=$(mktemp)
new=$(mktemp)
prev=$(mktemp)
sums=$(mktemp)
trap 'rm -f "$listed" "$assets" "$notes" "$new" "$prev" "$sums"' EXIT

gh release view "$tag" --json assets --jq '.assets[] | .updatedAt + " " + .name' > "$listed"
# grep exits 1 when it keeps no line; an empty list is stopped just below.
{ cut -d' ' -f2- "$listed" | grep -v '^SHA256SUMS$' || true; } | sort > "$assets"
cat "$assets"
# The publish step has just uploaded this run's files, so an empty list is a bad
# read, and notes and SHA256SUMS built from it would name no download.
if [ ! -s "$assets" ]; then
	echo "Release $tag lists no assets, so its notes and SHA256SUMS stay as they are." >&2
	exit 1
fi

(cd "$dist" && sha256sum -- *) | { grep -v ' SHA256SUMS$' || true; } > "$new"
# A release without SHA256SUMS yet starts from this run's sums. One that has it
# must be read, or the platforms this run did not rebuild drop out of the file.
written=$(awk '$2 == "SHA256SUMS" { print $1 }' "$listed")
if [ -n "$written" ]; then
	gh release download "$tag" -p SHA256SUMS -O "$prev" --clobber
	# A run stopped after its uploads leaves files newer than SHA256SUMS, whose old lines no longer fit them.
	newer=$(awk -v written="$written" 'FILENAME==ARGV[1] { built[$2]; next } !($2 in built) && $1 > written { print $2 }' "$new" "$listed")
	if [ -n "$newer" ]; then
		while IFS= read -r name; do
			echo "$name on the release $tag is newer than its SHA256SUMS, so the checksum there may be of another file." >&2
		done <<< "$newer"
		echo "Its notes and SHA256SUMS stay as they are. Run the release again with platforms=all." >&2
		exit 1
	fi
fi
# Entries from this run win, older ones survive for assets it did not
# rebuild, and entries for assets that are no longer on the release are
# dropped.
{ cat "$new"; awk 'FILENAME==ARGV[1] { seen[$2]; next } !($2 in seen)' "$new" "$prev"; } |
	awk 'NR==FNR { keep[$1]; next } ($2 in keep)' "$assets" - |
	sort -k2 > "$sums"
# A file on the release without a line, such as one an earlier run left on a draft without SHA256SUMS, stops it.
# An empty list of sums has no line for any file, which NR==FNR would miss.
missing=$(awk 'FILENAME==ARGV[1] { have[$2]; next } !($1 in have)' "$sums" "$assets")
if [ -n "$missing" ]; then
	while IFS= read -r name; do
		echo "SHA256SUMS of the release $tag would have no line for $name, which is on the release." >&2
	done <<< "$missing"
	echo "Its notes and SHA256SUMS stay as they are. Run the release again with platforms=all." >&2
	exit 1
fi
cat "$sums" > SHA256SUMS

bash "$here/release-notes.sh" "$version" "$assets" > "$notes"
cat "$notes"
gh release edit "$tag" --notes-file "$notes"

cat SHA256SUMS
gh release upload "$tag" SHA256SUMS --clobber
