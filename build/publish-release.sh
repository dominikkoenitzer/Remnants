#!/usr/bin/env bash
#
# Create the GitHub release for a version from the assets in <distdir> as a
# draft, or add them to it while it is still a draft. A published release is
# left alone.
#
#   build/publish-release.sh <version> <distdir> <commit>
#
# <commit> is the commit a new tag points at. A draft started on another commit
# takes this run's files only when they are all of its files. Needs gh with a
# token that may write releases.
#
# This never makes a release public. The workflow writes the notes and
# SHA256SUMS next, and build/finalize-release.sh publishes the draft last.
set -euo pipefail

version=${1:?usage: publish-release.sh <version> <distdir> <commit>}
dist=${2:?usage: publish-release.sh <version> <distdir> <commit>}
commit=${3:?usage: publish-release.sh <version> <distdir> <commit>}

tag="v$version"

err=$(mktemp)
trap 'rm -f "$err"' EXIT

if is_draft=$(gh release view "$tag" --json isDraft --jq .isDraft 2> "$err"); then
	if [ "$is_draft" != "true" ]; then
		echo "Release $tag is already published, so its files stay as they are. A fix ships under a new version." >&2
		exit 1
	fi
	# A draft takes files from one commit only, so its tag never sits on a commit most of its files were not built from.
	started=$(gh release view "$tag" --json targetCommitish --jq .targetCommitish)
	if [ "$started" != "$commit" ]; then
		here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
		unbuilt=$(bash "$here/release-assets.sh" "$version" | while IFS= read -r name; do [ -f "$dist/$name" ] || echo "$name"; done)
		if [ -n "$unbuilt" ]; then
			echo "Draft release $tag was started on commit $started, not on $commit, and this run did not build all of its files, so nothing was uploaded. Run the workflow again with platforms set to all." >&2
			exit 1
		fi
	fi
	echo "Draft release $tag already exists - adding this run's assets."
	gh release upload "$tag" "$dist"/* --clobber
	if [ "$started" != "$commit" ]; then
		gh release edit "$tag" --target "$commit"
	fi
elif ! grep -q "release not found" "$err"; then
	# Creating one now could leave two drafts of the same version.
	echo "Could not read the release $tag, so nothing was uploaded: $(head -n 1 "$err")" >&2
	exit 1
else
	# finalize-release.sh takes these notes as the sign that the real ones are
	# still missing.
	gh release create "$tag" "$dist"/* \
		--title "Remnants v$version" \
		--notes "Publishing." \
		--target "$commit" \
		--draft
fi
