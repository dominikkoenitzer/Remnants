#!/usr/bin/env bash
#
# Tests for the release scripts, with a stand-in gh that answers from files and
# writes down every call, so nothing reaches GitHub:
#
#   bash build/release-scripts.test.sh
set -euo pipefail
export LC_ALL=C

build=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir "$work/bin"
cat > "$work/bin/gh" <<'EOF'
#!/usr/bin/env bash
# Stand-in gh. $GH_STATE is none, draft, published or broken; $GH_ASSETS lists the
# release's assets, one a line, a time after the name if it matters; $GH_NOTES is its notes; $GH_TARGET is the commit it was started on; $GH_LATEST is the tag of the latest
# release, empty for none or broken; $GH_SUMS is the release's SHA256SUMS, if
# it has one; $GH_STATE signedout is a gh without a token; $GH_CUT is fault, empty,
# cut or line for a download that goes wrong; every call is appended to $GH_LOG,
# and the notes a release edit sends are kept in $GH_LOG.notes.
echo "$*" >> "$GH_LOG"
if [ "$GH_STATE" = "signedout" ]; then
	printf '%s\n' "To get started with GitHub CLI, please run:  gh auth login" "Alternatively, set the GH_TOKEN environment variable." >&2
	exit 4
fi
prev=""
for arg in "$@"; do
	if [ "$prev" = "--notes-file" ]; then cp "$arg" "$GH_LOG.notes"; fi
	prev=$arg
done
if [ "$1 $2" = "release download" ]; then
	if [ "$GH_STATE" = "none" ]; then
		echo "release not found" >&2
		exit 1
	fi
	if [ "$GH_STATE" = "broken" ] || [ "${GH_CUT:-}" = "fault" ]; then
		echo "HTTP 502: Bad Gateway" >&2
		exit 1
	fi
	if [ ! -f "${GH_SUMS:-}" ]; then
		echo "no assets match the file pattern" >&2
		exit 1
	fi
	while [ $# -gt 0 ]; do
		if [ "$1" = "-O" ]; then
			case "${GH_CUT:-}" in
			empty) : > "$2" ;;
			cut) head -c 100 "$GH_SUMS" > "$2" ;;
			line) head -n 1 "$GH_SUMS" > "$2" ;;
			*) cp "$GH_SUMS" "$2" ;;
			esac
		fi
		shift
	done
	exit 0
fi
if [ "$1 $2" = "release view" ]; then
	# No tag: the latest release.
	if [ "$3" = "--json" ]; then
		if [ "$GH_LATEST" = "broken" ]; then
			echo "HTTP 502: Bad Gateway" >&2
			exit 1
		fi
		if [ -z "$GH_LATEST" ]; then
			echo "release not found" >&2
			exit 1
		fi
		echo "$GH_LATEST"
		exit 0
	fi
	if [ "$GH_STATE" = "none" ]; then
		echo "release not found" >&2
		exit 1
	fi
	if [ "$GH_STATE" = "broken" ]; then
		echo "HTTP 502: Bad Gateway" >&2
		exit 1
	fi
	case "$*" in
	*isDraft*) if [ "$GH_STATE" = "draft" ]; then echo true; else echo false; fi ;;
	*targetCommitish*) echo "$GH_TARGET" ;;
	*updatedAt*) awk '{ print ($2 ? $2 : "2026-01-01T00:00:00Z") " " $1 }' "$GH_ASSETS" ;;
	*assets*) cut -d' ' -f1 "$GH_ASSETS" ;;
	*body*) echo "$GH_NOTES" ;;
	esac
fi
exit 0
EOF
chmod +x "$work/bin/gh"
# Git Bash marks every file binary ("hash *name"); the release runs on Linux,
# where text mode ("hash  name") is the default.
real_sum=$(command -v sha256sum)
cat > "$work/bin/sha256sum" <<EOF
#!/usr/bin/env bash
exec "$real_sum" --text "\$@"
EOF
chmod +x "$work/bin/sha256sum"
export PATH="$work/bin:$PATH" GH_LOG="$work/gh.log" GH_ASSETS="$work/assets"

failed=0
check() {
	if [ "$2" = "$3" ]; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		echo "     expected: $3"
		echo "     got:      $2"
		failed=1
	fi
}

# A dist folder holding the named assets, and a release state for gh.
setup() {
	GH_STATE=$1
	export GH_STATE GH_NOTES="Publishing." GH_LATEST="" GH_TARGET=abc123
	shift
	rm -rf "$work/dist" "$GH_LOG" "$GH_LOG.notes"
	: > "$GH_ASSETS"
	: > "$GH_LOG"
	mkdir "$work/dist"
	for name in "$@"; do : > "$work/dist/$name"; done
}

all=$(bash "$build/release-assets.sh" 1.0.0)
# shellcheck disable=SC2206
everything=($all)
no_mac=()
for name in "${everything[@]}"; do
	case "$name" in Remnants-darwin-*) ;; *) no_mac+=("$name") ;; esac
done
mac_only=()
for name in "${everything[@]}"; do
	case "$name" in Remnants-darwin-*) mac_only+=("$name") ;; esac
done

publish() {
	status=0
	bash "$build/publish-release.sh" 1.0.0 "$work/dist" abc123 > "$work/out" 2>&1 || status=$?
}
calls() { grep -E "^release (create|upload|edit)" "$GH_LOG" | sed -E "s| $work/dist/[^ ]+||g" | tr '\n' ';' || true; }

# publish-release.sh: it only ever makes or fills a draft.
setup none "${everything[@]}"
publish
check "a complete new release is created as a draft" "$status $(calls)" \
	"0 release create v1.0.0 --title Remnants v1.0.0 --notes Publishing. --target abc123 --draft;"

setup none "${no_mac[@]}"
publish
check "a new release without macOS is created as a draft" "$status $(calls)" \
	"0 release create v1.0.0 --title Remnants v1.0.0 --notes Publishing. --target abc123 --draft;"

setup draft "${mac_only[@]}"
printf '%s\n' "${no_mac[@]}" SHA256SUMS > "$GH_ASSETS"
publish
check "the run that completes a draft uploads and publishes nothing" "$status $(calls)" \
	"0 release upload v1.0.0 --clobber;"

setup published "${mac_only[@]}"
printf '%s\n' "${no_mac[@]}" SHA256SUMS > "$GH_ASSETS"
publish
check "a run over a published release stops and uploads nothing" "$status $(calls)" "1 "

setup broken "${mac_only[@]}"
publish
check "a release that cannot be read stops the run before a second draft is made" \
	"$status $(calls) $(grep -c 'HTTP 502' "$work/out")" "1  1"

# A draft takes files only from the commit it was started on, so its tag never sits on a commit most files were not built from.
setup draft "${mac_only[@]}"
printf '%s\n' "${no_mac[@]}" SHA256SUMS > "$GH_ASSETS"
export GH_TARGET=fed999
publish
check "a one-platform run on another commit than the draft's uploads nothing" "$status $(calls)" "1 "
setup draft "${everything[@]}"
printf '%s\n' "${no_mac[@]}" SHA256SUMS > "$GH_ASSETS"
export GH_TARGET=fed999
publish
check "a run on another commit that rebuilt every platform replaces the files and moves the draft to its commit" "$status $(calls)" \
	"0 release upload v1.0.0 --clobber;release edit v1.0.0 --target abc123;"
setup draft "${no_mac[@]}"
: > "$work/dist/Remnants-darwin-arm64-1.0.0.dmg"
printf '%s\n' "${everything[@]}" SHA256SUMS > "$GH_ASSETS"
export GH_TARGET=fed999
publish
check "a run on another commit that rebuilt all but one file uploads nothing" "$status $(calls)" "1 "

# finalize-release.sh: the draft goes public last, and takes "latest" only from
# an older release.
finish() {
	status=0
	bash "$build/finalize-release.sh" "${2:-1.0.0}" "$1" "${3:-def456}" > "$work/out" 2>&1 || status=$?
}
# A draft of version $2 as the run leaves it before the last step - every
# platform, notes, SHA256SUMS - with $1 as the latest release.
ready() {
	setup draft
	{ bash "$build/release-assets.sh" "${2:-1.0.0}"; echo SHA256SUMS; } > "$GH_ASSETS"
	export GH_NOTES="## Downloads" GH_LATEST=$1
}

ready ""
finish false
check "the first release is published as the latest" "$status $(calls)" \
	"0 release edit v1.0.0 --draft=false --latest --target def456;"

ready v0.9.9
finish false
check "a release above the latest one is published as the latest" "$status $(calls)" \
	"0 release edit v1.0.0 --draft=false --latest --target def456;"

ready v1.0.1
finish false
check "an older draft is published without taking latest back" "$status $(calls)" \
	"0 release edit v1.0.0 --draft=false --latest=false --target def456;"

ready v1.9.0 1.10.0
finish false 1.10.0
check "1.10.0 is above 1.9.0" "$status $(calls)" \
	"0 release edit v1.10.0 --draft=false --latest --target def456;"

ready v1.10.0 1.9.0
finish false 1.9.0
check "1.9.0 is not above 1.10.0" "$status $(calls)" \
	"0 release edit v1.9.0 --draft=false --latest=false --target def456;"

ready v0.9.9
finish false 1.0.0 abc789
check "a release is published with its tag on the commit this run built" "$status $(calls)" \
	"0 release edit v1.0.0 --draft=false --latest --target abc789;"

ready v0.9.9
finish true
check "a complete draft stays a draft when the draft input asks for one" "$status $(calls)" "0 "

ready v0.9.9
printf '%s\n' "${no_mac[@]}" SHA256SUMS > "$GH_ASSETS"
finish false
check "a draft still missing platforms stays a draft" "$status $(calls)" "0 "

ready v0.9.9
printf '%s\n' "${everything[@]}" > "$GH_ASSETS"
finish false
check "a draft without SHA256SUMS stops and stays a draft" "$status $(calls)" "1 "

ready v0.9.9
export GH_NOTES="Publishing."
finish false
check "a draft without its notes stops and stays a draft" "$status $(calls)" "1 "

ready broken
finish false
check "an unreadable latest release stops and the draft stays" "$status $(calls)" "1 "

ready nightly
finish false
check "a latest release that is no version stops and the draft stays" "$status $(calls)" "1 "

ready v0.9.9
export GH_STATE=broken
finish false
check "an unreadable draft stops and nothing is published" "$status $(calls)" "1 "

ready v0.9.9
export GH_STATE=published
finish false
check "a published release is left alone" "$status $(calls)" "0 "

# release.yml: draft first, then notes and checksums, publishing last.
steps=$({ grep -oE 'build/(publish|describe|finalize)-release\.sh' \
	"$build/../.github/workflows/release.yml" || true; } | tr '\n' ';')
check "the workflow publishes after the notes and SHA256SUMS" "$steps" \
	'build/publish-release.sh;build/describe-release.sh;build/finalize-release.sh;'

# The assets are on the draft once it is made, so a step that stops after it does not leave them without attestations.
attest_if=$(sed -n '/- name: Attest build provenance/,/uses:/p' "$build/../.github/workflows/release.yml" | grep -oE 'if: .*' || true)
check "the provenance step runs once the draft has the assets, also after a later step failed" "$attest_if" \
	"if: \${{ !cancelled() && steps.draft.outcome == 'success' }}"
# Without the id on the step that makes the draft, the condition above is never true.
check "the step that makes the draft has the id the provenance step asks for" \
	"$(sed -n '/- name: Create or update draft GitHub Release/,/run:/p' "$build/../.github/workflows/release.yml" | grep -E '^ +(id|run): ' | sed -E 's/^ +//;s/ "\$.*//' | tr '\n' ';' || true)" \
	"id: draft;run: bash build/publish-release.sh;"

# ci.yml: the tests of the release workflow run, and a change to release.yml starts them.
ci_yml="$build/../.github/workflows/ci.yml"
check "ci.yml runs the CI wait test" "$(grep -cxE ' +run: bash build/release-ci-wait\.test\.sh' "$ci_yml" || true)" 1
check "ci.yml runs the identity test after npm ci in the same job" \
	"$(awk '/^  [A-Za-z0-9_-]+:$/ { job = $1; installed = 0 } /^ +run: npm ci$/ { installed = 1 }
		/^ +run: node build\/release-identity\.test\.mjs$/ { print job, (installed ? "after" : "before") }' "$ci_yml")" "typecheck: after"
# A paths-ignore glob as an anchored regex: ** spans folders, * does not, ? + and [] mean what they mean in a regex.
glob_re() { sed -E 's/[.()|^$]/\\&/g; s#\*\*/#\x01#g; s#\*\*#\x02#g; s#\*#[^/]*#g; s#\x01#(.*/)?#g; s#\x02#.*#g; s#.*#^&$#' <<< "$1"; }
ignored=""
globs=0
for event in push pull_request; do
	while read -r glob; do
		globs=$((globs + 1))
		# A ! pattern takes a path back in, so it ignores nothing.
		case $glob in '!'*) continue ;; esac
		for file in .github/workflows/release.yml build/release-ci-wait.test.sh build/release-identity.test.mjs; do
			if grep -qE "$(glob_re "$glob")" <<< "$file"; then ignored+="$event:$file "; fi
		done
	done < <(sed -n "/^  $event:/,/^  [a-z_]*:/p" "$ci_yml" | sed -n '/paths-ignore:/,/^    [a-z]/p' | sed -nE 's/^ +- +["'"'"']?([^"'"'"']*)["'"'"']?$/\1/p')
done
check "a change to release.yml or its tests is not ignored by CI" "$globs $ignored" "10 "
check "the paths-ignore globs read as expected" \
	"$(for f in README.md a/b.md site/x/y.js x.mdx docs/a.txt doc/a.txt; do grep -qE "$(glob_re '**/*.md')|$(glob_re 'site/**')|$(glob_re 'docs?/*.txt')" <<< "$f" && echo -n "$f "; done)" \
	"README.md a/b.md site/x/y.js docs/a.txt doc/a.txt "
check "ci.yml has no paths filter that would need release.yml listed" "$(grep -cE '^    paths:' "$ci_yml" || true)" 0

# check-release-version.sh: no run over a published version, no suffix.
version_check() {
	GH_STATE=$3 GH_TARGET=${4:-abc123}
	export GH_STATE GH_TARGET
	if bash "$build/check-release-version.sh" "$1" "$2" abc123 > /dev/null 2>&1; then echo pass; else echo stop; fi
}
check "a full run over a published version stops" "$(version_check 1.0.0 all published)" stop
check "a full run over a new version goes ahead" "$(version_check 1.0.1 all none)" pass
check "a full run over a draft goes ahead" "$(version_check 1.0.0 all draft)" pass
check "a one-platform run over a published version stops" "$(version_check 1.0.0 linux published)" stop
check "a one-platform run over a draft goes ahead" "$(version_check 1.0.0 linux draft)" pass
check "a version with a suffix stops" "$(version_check 1.0.0-remnants.1 all none)" stop
check "an unreadable release stops" "$(version_check 1.0.0 all broken)" stop
check "a one-platform run over a draft started on another commit stops" "$(version_check 1.0.0 macos draft fed999)" stop
check "a full run over a draft started on another commit goes ahead" "$(version_check 1.0.0 all draft fed999)" pass

# package-tarball.sh: every placeholder is filled. It runs in a copy, because it takes the app from beside the repository.
mkdir -p "$work/tar/repo/build" "$work/tar/repo/resources" "$work/tar/VSCode-linux-x64" "$work/tar/out"
cp -R "$build/linux" "$work/tar/repo/build/"
cp -R "$build/../resources/linux" "$build/../resources/completions" "$work/tar/repo/resources/"
cp "$build/../product.json" "$work/tar/repo/"
bash "$work/tar/repo/build/linux/package-tarball.sh" x64 1.0.0 "$work/tar/out" > /dev/null
tar -xzf "$work/tar/out/Remnants-linux-x64-1.0.0.tar.gz" -C "$work/tar/out"
left=$(grep -rnoE '@@[A-Z_]+@@' "$work/tar/out/Remnants-linux-x64" | sed "s|$work/tar/out/||" | tr '\n' ' ' || true)
check "no placeholder is left in the tarball" "$left" ""
class=$(grep '^StartupWMClass=' "$work/tar/out/Remnants-linux-x64/share/applications/remnants.desktop" || true)
check "the desktop entry names the class the app sets" "$class" "StartupWMClass=remnants"

# stable-names.sh: one unversioned copy of every versioned asset.
setup none "${everything[@]}"
bash "$build/stable-names.sh" 1.0.0 "$work/dist" > /dev/null
copies=$(cd "$work/dist" && ls -1 | { grep -vxF -f <(printf '%s
' "${everything[@]}") || true; } | sort | tr '
' ' ')
check "every versioned asset gets a copy without the version" "$copies" 	"Remnants-darwin-arm64.dmg Remnants-darwin-arm64.zip Remnants-darwin-x64.dmg Remnants-darwin-x64.zip Remnants-linux-arm64.tar.gz Remnants-linux-x64.tar.gz Remnants-win32-arm64.zip Remnants-win32-x64.zip remnants-aarch64.rpm remnants-amd64.deb remnants-arm64.deb remnants-x86_64.rpm "
before=$(ls -1 "$work/dist" | wc -l)
bash "$build/stable-names.sh" 1.0.0 "$work/dist" > /dev/null
check "a second run changes nothing" "$(ls -1 "$work/dist" | wc -l)" "$before"
echo other > "$work/dist/remnants-amd64.deb"
if bash "$build/stable-names.sh" 1.0.0 "$work/dist" > /dev/null 2>&1; then result=pass; else result=stop; fi
check "a copy name already taken by other bytes stops" "$result" stop

# render-pkgbuild.sh: an architecture this run did not build keeps its checksum
# from the release's SHA256SUMS, so a partial re-run cannot drop it.
empty=$(sha256sum < /dev/null | cut -d' ' -f1)
older=1111111111111111111111111111111111111111111111111111111111111111
render() {
	rm -f "$work/sums"
	if [ $# -gt 0 ]; then
		printf '%s\n' "$@" > "$work/sums"
		{ sed 's/^[^ ]*  //' "$work/sums"; echo SHA256SUMS; } > "$GH_ASSETS"
	fi
	export GH_SUMS="$work/sums"
	status=0
	bash "$build/linux/render-pkgbuild.sh" 1.0.0 "$work/dist" > "$work/out" 2>&1 || status=$?
}
pkgbuild() {
	if [ -f "$work/dist/PKGBUILD" ]; then
		grep -E '^(arch|sha256sums_[a-z0-9_]+)=' "$work/dist/PKGBUILD" | tr '\n' ';'
	else
		echo none
	fi
}

setup draft Remnants-linux-x64-1.0.0.tar.gz Remnants-linux-arm64-1.0.0.tar.gz
render "$older  Remnants-linux-x64-1.0.0.tar.gz" "$older  Remnants-linux-arm64-1.0.0.tar.gz"
check "a PKGBUILD for both built tarballs uses this run's checksums" "$status $(pkgbuild)" \
	"0 arch=('x86_64' 'aarch64');sha256sums_x86_64=('$empty');sha256sums_aarch64=('$empty');"

setup draft Remnants-linux-x64-1.0.0.tar.gz
render "$older  Remnants-linux-arm64-1.0.0.tar.gz" "$older  Remnants-linux-arm64.tar.gz"
check "a PKGBUILD from an x64-only re-run keeps arm64 from the release" "$status $(pkgbuild)" \
	"0 arch=('x86_64' 'aarch64');sha256sums_x86_64=('$empty');sha256sums_aarch64=('$older');"

setup draft Remnants-linux-arm64-1.0.0.tar.gz
render "$older  Remnants-linux-x64-1.0.0.tar.gz"
check "a PKGBUILD from an arm64-only re-run keeps x64 from the release" "$status $(pkgbuild)" \
	"0 arch=('x86_64' 'aarch64');sha256sums_x86_64=('$older');sha256sums_aarch64=('$empty');"

setup draft Remnants-linux-x64-1.0.0.tar.gz
render "$older  Remnants-linux-x64.tar.gz" "$older  Remnants-linux-arm64-0.9.9.tar.gz"
check "a PKGBUILD takes no checksum for another name or version" "$status $(pkgbuild)" \
	"0 arch=('x86_64');sha256sums_x86_64=('$empty');"

setup none Remnants-linux-x64-1.0.0.tar.gz
render
check "a PKGBUILD for a new release covers what this run built" "$status $(pkgbuild)" \
	"0 arch=('x86_64');sha256sums_x86_64=('$empty');"

setup draft "${mac_only[@]}"
render "$older  Remnants-linux-x64-1.0.0.tar.gz" "$older  Remnants-linux-arm64-1.0.0.tar.gz"
check "a run without Linux writes no PKGBUILD over the release's one" "$status $(pkgbuild)" "0 none"

# Only a release that is not there or has no SHA256SUMS has no checksum for the other architecture.
# Anything else stops, or the release's PKGBUILD would lose that architecture.
no_arm="0 arch=('x86_64');sha256sums_x86_64=('$empty');"
setup draft Remnants-linux-x64-1.0.0.tar.gz
render
check "a PKGBUILD for a release without SHA256SUMS covers what this run built" "$status $(pkgbuild)" "$no_arm"
setup draft Remnants-linux-x64-1.0.0.tar.gz
echo Remnants-linux-arm64-1.0.0.tar.gz > "$GH_ASSETS"
render
check "a one-architecture run over a release with the other tarball but no SHA256SUMS stops" "$status $(pkgbuild) $(cat "$work/out")" \
	"1 none The release v1.0.0 has Remnants-linux-arm64-1.0.0.tar.gz but no SHA256SUMS to take its checksum from. Run the release again with platforms=all."

partial_run() {
	setup draft "$1"
	export GH_STATE=$2 GH_CUT=$3
	render "$older  Remnants-linux-x64-1.0.0.tar.gz" "$older  Remnants-linux-arm64-1.0.0.tar.gz"
	export GH_CUT=""
}
while IFS='|' read -r what state cut line; do
	partial_run Remnants-linux-x64-1.0.0.tar.gz "$state" "$cut"
	check "a one-architecture run with $what stops with one line and no PKGBUILD" "$status $(pkgbuild) $(cat "$work/out")" "1 none $line"
done <<'EOF'
a network fault|broken||Could not read the release v1.0.0: HTTP 502: Bad Gateway
no sign-in|signedout||Could not read the release v1.0.0: To get started with GitHub CLI, please run:  gh auth login
a network fault in the download|draft|fault|Could not download SHA256SUMS of the release v1.0.0: HTTP 502: Bad Gateway
an empty SHA256SUMS|draft|empty|SHA256SUMS of the release v1.0.0 came back empty or cut off.
a SHA256SUMS cut off in a line|draft|cut|SHA256SUMS of the release v1.0.0 came back empty or cut off.
a SHA256SUMS cut off after a line|draft|line|SHA256SUMS of the release v1.0.0 has no line for Remnants-linux-arm64-1.0.0.tar.gz, which is on the release. Run the Linux build again.
EOF
partial_run Remnants-darwin-arm64-1.0.0.dmg broken ""
check "a run without Linux does not ask for the release" "$status $(pkgbuild) $(cat "$GH_LOG")" "0 none "

# describe-release.sh: notes and SHA256SUMS describe the release as it stands, and
# nothing is written to it when the asset list or the checksums cannot be read.
describe() {
	status=0
	(cd "$work" && bash "$build/describe-release.sh" 1.0.0 "$work/dist") > "$work/out" 2> "$work/err" || status=$?
}
writes() { grep -E "^release (edit|upload)" "$GH_LOG" | sed -E "s|--notes-file [^ ]+|--notes-file|" | tr '\n' ';' || true; }
# A draft with Linux from this run and Windows from an earlier one, whose
# SHA256SUMS still lists a file that is no longer on it.
described() {
	setup draft Remnants-linux-x64-1.0.0.tar.gz Remnants-linux-x64.tar.gz
	printf '%s\n' SHA256SUMS Remnants-win32-x64-1.0.0.zip Remnants-linux-x64.tar.gz Remnants-linux-x64-1.0.0.tar.gz > "$GH_ASSETS"
	printf '%s\n' "$older  Remnants-linux-x64-1.0.0.tar.gz" "$older  Remnants-win32-x64-1.0.0.zip" \
		"$older  Remnants-darwin-x64-0.9.9.dmg" > "$work/sums"
	export GH_SUMS="$work/sums"
	rm -f "$work/SHA256SUMS"
}
printf '%s\n' Remnants-linux-x64-1.0.0.tar.gz Remnants-linux-x64.tar.gz Remnants-win32-x64-1.0.0.zip > "$work/listed"
sums=$(printf '%s\n' "$empty  Remnants-linux-x64-1.0.0.tar.gz" "$empty  Remnants-linux-x64.tar.gz" \
	"$older  Remnants-win32-x64-1.0.0.zip")
{
	cat "$work/listed"
	bash "$build/release-notes.sh" 1.0.0 "$work/listed"
	echo "$sums"
} > "$work/printed"

described
describe
check "notes and SHA256SUMS are written to the release" "$status $(writes)" \
	"0 release edit v1.0.0 --notes-file;release upload v1.0.0 SHA256SUMS --clobber;"
check "the notes cover the assets on the release" "$(cat "$GH_LOG.notes" 2> /dev/null)" \
	"$(bash "$build/release-notes.sh" 1.0.0 "$work/listed")"
check "SHA256SUMS takes this run's sums and keeps older ones still on the release" \
	"$(cat "$work/SHA256SUMS" 2> /dev/null)" "$sums"
check "the asset list, the notes and SHA256SUMS are printed" "$(cat "$work/out")" "$(cat "$work/printed")"

described
export GH_STATE=broken
describe
check "a failed asset listing stops before the notes or SHA256SUMS are written" "$status $(writes)" "1 "

described
: > "$GH_ASSETS"
describe
check "an asset listing that names no asset stops before the notes or SHA256SUMS are written" \
	"$status $(writes)" "1 "

described
rm -rf "$work/dist"
describe
check "a failed checksum run stops before the notes or SHA256SUMS are written" "$status $(writes)" "1 "

described
rm -f "$work/sums"
describe
check "a SHA256SUMS on the release that cannot be downloaded stops before anything is written" \
	"$status $(writes)" "1 "

described
printf '%s\n' Remnants-linux-x64.tar.gz Remnants-linux-x64-1.0.0.tar.gz > "$GH_ASSETS"
rm -f "$work/sums"
describe
check "a release without SHA256SUMS yet gets one from this run's sums" \
	"$status $(writes) $(tr '\n' ';' < "$work/SHA256SUMS" 2> /dev/null)" \
	"0 release edit v1.0.0 --notes-file;release upload v1.0.0 SHA256SUMS --clobber; $empty  Remnants-linux-x64-1.0.0.tar.gz;$empty  Remnants-linux-x64.tar.gz;"

described
printf '%s\n' Remnants-win32-x64-1.0.0.zip Remnants-linux-x64.tar.gz Remnants-linux-x64-1.0.0.tar.gz > "$GH_ASSETS"
rm -f "$work/sums"
describe
check "a one-platform run on a draft with other files and no SHA256SUMS stops and names them" \
	"$status $(writes) $(ls "$work/SHA256SUMS" 2> /dev/null) $(grep -c 'no line for' "$work/err") $(grep -c 'no line for Remnants-win32-x64-1.0.0.zip, which is on the release' "$work/err")" "1   1 1"

# None of this run's files is in the list yet, so the new SHA256SUMS would be empty.
described
echo Remnants-win32-x64-1.0.0.zip > "$GH_ASSETS"
rm -f "$work/sums"
describe
check "a list with only another platform's file and no SHA256SUMS stops and says how to go on" \
	"$status $(writes) $(ls "$work/SHA256SUMS" 2> /dev/null) $(grep -c 'no line for Remnants-win32-x64-1.0.0.zip, which is on the release' "$work/err") $(grep -c 'platforms=all' "$work/err")" "1   1 1"

described
printf '%s\n' "$older  Remnants-linux-x64-1.0.0.tar.gz" "$older  Remnants-darwin-x64-0.9.9.dmg" > "$work/sums"
describe
check "a SHA256SUMS on the release without a line for one of its files stops and names it" \
	"$status $(writes) $(ls "$work/SHA256SUMS" 2> /dev/null) $(grep -c 'no line for' "$work/err") $(grep -c 'no line for Remnants-win32-x64-1.0.0.zip, which is on the release' "$work/err")" "1   1 1"

# An earlier run put a new Windows file on the draft and was stopped before it wrote SHA256SUMS.
described
printf '%s\n' "SHA256SUMS 2026-01-01T10:00:00Z" "Remnants-win32-x64-1.0.0.zip 2026-01-01T11:00:00Z" \
	"Remnants-linux-x64.tar.gz 2026-01-01T12:00:00Z" "Remnants-linux-x64-1.0.0.tar.gz 2026-01-01T12:00:00Z" > "$GH_ASSETS"
describe
check "a file newer than SHA256SUMS that this run did not build stops and is named" \
	"$status $(writes) $(ls "$work/SHA256SUMS" 2> /dev/null) $(grep -c 'is newer than' "$work/err") $(grep -c '^Remnants-win32-x64-1.0.0.zip on the release v1.0.0 is newer than its SHA256SUMS' "$work/err")" "1   1 1"

# release-notes.sh documents exactly the files release-assets.sh names.
printf '%s\n' "${everything[@]}" > "$work/list"
noted=$(bash "$build/release-notes.sh" 1.0.0 "$work/list" | { grep -oE '`[^`]+`' || true; } | tr -d '`' |
	{ grep -E '^(PKGBUILD|[Rr]emnants[^ /]*\.(exe|zip|dmg|deb|rpm|tar\.gz))$' || true; } | sort -u | tr '\n' ' ')
check "the release notes name every asset and no other file" "$noted" "$(printf '%s\n' "${everything[@]}" | sort -u | tr '\n' ' ')"

# build/darwin/package-dmg.sh mounts the image and checks the app in it; only the zip's app is started.
notes_line=$(bash "$build/release-notes.sh" 1.0.0 "$work/list" | tr '\n' ' ')
check "the release notes say which macOS app was started" \
	"$(grep -oE 'and the macOS app from [^.]*\. The disk image [^.]*\.' <<< "$notes_line" || true)" \
	"and the macOS app from the zip. The disk image is mounted and the app in it checked, but not started."

# The sections the notes have for a release with some platforms only: no instructions for a file the release lacks.
sections() { printf '%s\n' "$@" > "$work/some"; bash "$build/release-notes.sh" 1.0.0 "$work/some" | { grep -E '^(## |Other formats:|\| [^P-])' || true; } | tr '\n' ';'; }
tail_sections="## Requirements;## Wayland;## Verifying downloads;## How this build was checked;"
check "notes for the Linux tarballs only explain those and nothing else" "$(sections Remnants-linux-x64-1.0.0.tar.gz Remnants-linux-arm64-1.0.0.tar.gz)" \
	"## Downloads;| Any Linux x64 | \`Remnants-linux-x64-1.0.0.tar.gz\` |;| Any Linux arm64 | \`Remnants-linux-arm64-1.0.0.tar.gz\` |;## Any other Linux;$tail_sections"
check "notes for a macOS zip only list it under other formats and keep the macOS section" "$(sections Remnants-darwin-arm64-1.0.0.zip)" \
	"## Downloads;Other formats:;## macOS;$tail_sections"
check "notes for every asset have every section" "$(sections "${everything[@]}" | grep -oE '(## [^;]*|Other formats:);' | tr -d '\n')" \
	"## Downloads;Other formats:;## Windows;## macOS;## Debian, Ubuntu, Fedora, RHEL, openSUSE;## Any other Linux;## Arch Linux;$tail_sections"

# The asset table in RELEASING.md names what release-assets.sh lists, plus SHA256SUMS.
# A table it cannot find fails this check rather than stopping the script.
tabled=$(sed -n '/^| Asset | Platform |$/,/^$/p' "$build/../RELEASING.md" | { grep -oE '^\| `[^`]+`' || true; } | tr -d '|` ' |
	sed -e 's/<version>/1.0.0/' -e 'p;s/<arch>/arm64/' | sed -e 's/<arch>/x64/' | sort -u | tr '\n' ' ')
check "the RELEASING asset table names every asset and no other file" "$tabled" \
	"$({ bash "$build/release-assets.sh" 1.0.0; echo SHA256SUMS; } | sort -u | tr '\n' ' ')"

# The local checksum line in RELEASING.md, run a second time over the same dist, still writes sums that verify.
sums_line=$(grep -m1 -E '^\( cd dist && .*SHA256SUMS \)$' "$build/../RELEASING.md" || true)
mkdir -p "$work/local/dist"
echo a > "$work/local/dist/Remnants-linux-x64-1.0.0.tar.gz"
for _ in 1 2; do (cd "$work/local" && eval "$sums_line") || true; done
check "the local checksum line of RELEASING.md writes no line for SHA256SUMS itself" \
	"$(cd "$work/local/dist" && { grep -c ' SHA256SUMS$' SHA256SUMS; "$real_sum" -c SHA256SUMS > /dev/null && echo verifies; } 2>&1 | tr '\n' ' ')" "0 verifies "

# The publish job needs a passed CI run on the commit, which a docs-only commit gets only when CI is started by hand; the steps in RELEASING.md say so.
steps=$(sed -n '/^## Cutting a release/,/^### /p' "$build/../RELEASING.md" | sed -n '/^1\. /,/^$/p')
check "the release steps say how to start the CI run the publish job needs" \
	"$(grep -c "needs.ci.result == 'success'" "$build/../.github/workflows/release.yml") $(grep -cx '  workflow_dispatch:' "$build/../.github/workflows/ci.yml") $(grep -c 'Actions -> CI -> Run workflow' <<< "$steps")" "1 1 1"

# site.yml: a change to a file outside site/ that the site tests read starts the site job.
norm() {
	local IFS=/ part out=()
	for part in $1; do
		case $part in
		'' | .) ;;
		..) if [ ${#out[@]} -gt 0 ]; then unset 'out[-1]'; fi ;;
		*) out+=("$part") ;;
		esac
	done
	echo "${out[*]}"
}

# Paths one script in the folder $1 (relative to the repo root) reads: new URL() from import.meta.url
# or from a name set to one, join() of such a name with string parts, and a plain relative path,
# which the site job reads from its working directory, site/test.
file_reads() {
	local dir=$1 f=$2 name rel call path arg
	local -A at=()
	while IFS=$'\t' read -r name rel; do
		at[$name]=$(norm "$dir/$rel")
	done < <(grep -oE "(const|let|var) +[A-Za-z_\$][A-Za-z0-9_\$]* *= *(fileURLToPath\()?new URL\([\"'][^\"']*[\"'], *import\.meta\.url\)" "$f" |
		sed -E "s/^(const|let|var) +([^ =]+) *= *(fileURLToPath\()?new URL\([\"']([^\"']*)[\"'].*/\2\t\4/" || true)
	while read -r rel; do
		norm "$dir/$rel"
	done < <(grep -oE "new URL\([\"'][^\"']*[\"'], *import\.meta\.url\)" "$f" | sed -E "s/^new URL\([\"']([^\"']*)[\"'].*/\1/" || true)
	while IFS=$'\t' read -r name rel; do
		if [ -n "${at[$name]-}" ]; then norm "${at[$name]}/$rel"; fi
	done < <(grep -oE "new URL\([\"'][^\"']*[\"'], *[A-Za-z_\$][A-Za-z0-9_\$]*\)" "$f" |
		sed -E "s/^new URL\([\"']([^\"']*)[\"'], *([^)]*)\)/\2\t\1/" || true)
	while read -r call; do
		name=$(sed -E 's/^join\(([^,]*),.*/\1/' <<< "$call")
		if [ -z "${at[$name]-}" ]; then continue; fi
		path=${at[$name]}
		while read -r arg; do path+="/$arg"; done < <(grep -oE "[\"'][^\"']*[\"']" <<< "${call#*,}" | tr -d "\"'")
		norm "$path"
	done < <(grep -oE "join\([A-Za-z_\$][A-Za-z0-9_\$]*(, *[\"'][^\"']*[\"'])+\)" "$f" || true)
	while read -r rel; do
		norm "site/test/$rel"
	done < <(grep -oE "(readFileSync|existsSync|statSync|readdirSync|createReadStream)\([\"']\.\.?/[^\"']*[\"']" "$f" |
		sed -E "s/^[^(]*\([\"']([^\"']*)[\"']/\1/" || true)
	return 0
}

# Every path outside site/ that a script in the folder $2 under the repo root $1 reads, one per line.
site_reads() {
	local f
	for f in "$1/$2"/*.mjs "$1/$2"/*.js; do
		if [ -f "$f" ]; then file_reads "$2" "$f"; fi
	done | { grep -vE '^site(/|$)' || true; } | sort -u
}

# The paths list of one event in a workflow file.
event_paths() {
	sed -n "/^  $2:/,/^  [a-z_]*:/p" "$1" | grep -m1 'paths:' | grep -oE "'[^']*'|\"[^\"]*\"" | tr -d "'\"" || true
}

# Whether the path $1 is in the list that follows, by name or under a dir/** entry.
covered() {
	local file=$1 item
	shift
	for item in "$@"; do
		case $item in
		*'/**') if [[ $file == "${item%'/**'}"/* ]]; then return 0; fi ;;
		*) if [ "$file" = "$item" ]; then return 0; fi ;;
		esac
	done
	return 1
}

mkdir -p "$work/tree/site/test"
cat > "$work/tree/site/test/a.spec.mjs" <<'EOF'
const site = new URL("../", import.meta.url);
const here = fileURLToPath(new URL(".", import.meta.url));
readFileSync(new URL("../../build/x.sh", import.meta.url));
readFileSync(new URL("page.json", site));
readFileSync(new URL('../README.md', site));
readdirSync(join(here, "..", "diag", "vendor"));
readFileSync(join(here, "..", "..", "build", "y.sh"));
readFileSync("../../z.json");
readFileSync(join(here, name));
EOF
check "the scan finds what a site test reads outside site/" "$(site_reads "$work/tree" site/test | tr '\n' ' ')" \
	"README.md build/x.sh build/y.sh z.json "
check "a dir/** entry covers the files under it, and only those" \
	"$(covered site/a.html 'site/**' && echo in) $(covered siteb/a.html 'site/**' || echo out)" "in out"

root=$(cd "$build/.." && pwd)
site_yml="$root/.github/workflows/site.yml"
reads=$(site_reads "$root" site/test)
mapfile -t on_push < <(event_paths "$site_yml" push)
mapfile -t on_pr < <(event_paths "$site_yml" pull_request)
missing=""
for file in $reads; do
	covered "$file" "${on_push[@]}" || missing+="push:$file "
	covered "$file" "${on_pr[@]}" || missing+="pull_request:$file "
done
check "the scan finds the files outside site/ that the site tests read" "$(if [ -n "$reads" ]; then echo some; else echo none; fi)" some
check "every file outside site/ that the site tests read starts the site job" "$missing" ""

# package-tarball.sh, install.sh and uninstall.sh, from a stand-in build in a folder with odd characters.
acute=$'\xc3\xa9' # the letter e with an acute accent; the repository's own check allows ASCII only
odd="$work/odd 'q' \"d\" $acute"
mkdir -p "$odd/repo/build/linux" "$odd/repo/resources" "$odd/VSCode-linux-x64/bin"
cp "$build/linux/package-tarball.sh" "$odd/repo/build/linux/"
cp "$root/product.json" "$odd/repo/"
cp -r "$root/resources/linux" "$root/resources/completions" "$odd/repo/resources/"
cp /bin/true "$odd/VSCode-linux-x64/remnants"
printf '#!/bin/sh\necho cli\n' > "$odd/VSCode-linux-x64/bin/remnants"
chmod +x "$odd/VSCode-linux-x64/bin/remnants"
bash "$odd/repo/build/linux/package-tarball.sh" x64 1.0.0 "$odd/out" > /dev/null
mkdir "$odd/x"
tar -xzf "$odd/out/Remnants-linux-x64-1.0.0.tar.gz" -C "$odd/x"
tarball_dir="$odd/x/Remnants-linux-x64"

# A user install into the fresh home $1; extra arguments go to install.sh.
user_install() {
	export HOME=$1
	shift
	status=0
	bash "$tarball_dir/install.sh" --user "$@" > "$work/out" 2> "$work/err" || status=$?
}
real_home=$HOME

# The install unpacks without the owner the tarball names, so under sudo the files are root's.
mkdir "$work/logtar"
printf '#!/bin/sh\necho "$*" >> "%s"\nexec "%s" "$@"\n' "$work/tar.log" "$(command -v tar)" > "$work/logtar/tar"
chmod +x "$work/logtar/tar"
PATH="$work/logtar:$PATH" user_install "$work/home-owner"
check "the install unpacks without keeping the tarball's owner" \
	"$status $(grep -c -- '^-xf - --no-same-owner$' "$work/tar.log") $("$HOME/.local/bin/remnants")" "0 1 cli"

user_install "$work/home \"a\" b $acute"
check "a desktop entry under a home with spaces and quotes runs the installed app" \
	"$status $(grep -m1 '^Exec=' "$HOME/.local/share/applications/remnants.desktop")" \
	"0 Exec=\"$work/home \\\\\"a\\\\\" b $acute/.local/lib/remnants/remnants\" --ozone-platform-hint=auto %F"
user_install "$work/home-esc" --prefix "$work/home-esc/"'a&b|c\d$e`f%g'
check "a desktop entry escapes a backslash, dollar, backquote and percent sign in the install path" \
	"$status $(grep -m1 '^Exec=' "$HOME/.local/share/applications/remnants.desktop")" \
	"0 Exec=\"$work/home-esc/"'a&b|c\\\\d\\$e\\`f%%g'"/remnants\" --ozone-platform-hint=auto %F"

# ldd stops on a binary it cannot read, such as the other architecture's.
mkdir "$work/noldd"
printf '#!/bin/sh\necho "not a dynamic executable" >&2\nexit 1\n' > "$work/noldd/ldd"
chmod +x "$work/noldd/ldd"
PATH="$work/noldd:$PATH" user_install "$work/home-ldd"
check "an install goes on when ldd cannot read the app" "$status $(readlink "$HOME/.local/bin/remnants")" \
	"0 $HOME/.local/lib/remnants/bin/remnants"

# The release notes offer a rootless install, so they name the uninstall command install.sh prints for it.
user_install "$work/home-notes"
printed=$(sed -n 's/^  uninstall:  //p' "$work/out")
printf '%s\n' Remnants-linux-x64-1.0.0.tar.gz > "$work/tar-only"
check "the release notes give the uninstall command of a rootless install" \
	"$status $(bash "$build/release-notes.sh" 1.0.0 "$work/tar-only" | grep -cF "\`~${printed#"$HOME"}\`")" "0 1"

if [ "$(id -u)" != 0 ]; then
	mkdir -p "$work/home-ro/.local/share"
	chmod 555 "$work/home-ro/.local/share"
	user_install "$work/home-ro"
	check "an install into a read-only share folder stops before copying the app" \
		"$status $(ls -A "$HOME/.local/lib/remnants" 2>/dev/null | tr '\n' ' ')" "1 "
	chmod 755 "$work/home-ro/.local/share"
fi

# A prefix given with a trailing slash, as tab completion writes it, and removed without one.
user_install "$work/home-slash" --prefix "$work/home-slash/app/"
bash "$work/home-slash/app/uninstall.sh" --user --prefix "$work/home-slash/app" > "$work/out" 2> "$work/err" || status=$?
check "an uninstall removes the launcher link of an install whose prefix ended in a slash" \
	"$status $(ls -A "$HOME/.local/bin")" "0 "
user_install "$work/home-slash2" --prefix "$work/home-slash2/app"
bash "$work/home-slash2/app/uninstall.sh" --user --prefix "$work/home-slash2/app/" > "$work/out" 2> "$work/err" || status=$?
check "an uninstall given a prefix with a trailing slash removes the launcher link" \
	"$status $(ls -A "$HOME/.local/bin")" "0 "

# A stand-in update-mime-database that, like the real one, complains about a missing packages folder.
mkdir "$work/mime"
printf '#!/bin/sh\n[ -d "$1/packages" ] || { echo "Directory '"'"'$1/packages'"'"' does not exist!" >&2; exit 1; }\n' \
	> "$work/mime/update-mime-database"
chmod +x "$work/mime/update-mime-database"
# And one for gtk-update-icon-cache, which complains about a missing icon folder the same way.
printf '#!/bin/sh\nfor dir; do :; done\n[ -d "$dir" ] || { echo "gtk-update-icon-cache: Failed to open file $dir/.icon-theme.cache : No such file or directory" >&2; exit 1; }\n' \
	> "$work/mime/gtk-update-icon-cache"
chmod +x "$work/mime/gtk-update-icon-cache"
export HOME="$work/home-empty"
mkdir "$HOME"
status=0
PATH="$work/mime:$PATH" bash "$tarball_dir/uninstall.sh" --user > "$work/out" 2> "$work/err" || status=$?
check "an uninstall with nothing installed finishes without an error" "$status $(cat "$work/err")" "0 "

# uninstall.sh deletes only what install.sh wrote down, and neither script takes a folder other programs share.
mkdir "$tarball_dir/odd names" "$tarball_dir/empty"
touch "$tarball_dir/odd names/a b" "$tarball_dir/odd names/it's \"q\"" "$tarball_dir/odd names/back\\slash [x]*" \
	"$tarball_dir/odd names/two"$'\n'"lines" "$tarball_dir/-dash"
ln -s "odd names/a b" "$tarball_dir/link"

user_uninstall() {
	status=0
	bash "$tarball_dir/uninstall.sh" --user "$@" > "$work/out" 2> "$work/err" || status=$?
}
# Every file, link and folder under $1 with its contents, to see that nothing changed.
snapshot() { (cd "$1" && find . -printf '%P %y %l\0' | sort -z | tr '\0' '\n' && find . -type f -exec cat {} +) | cksum; }
# The files and links left under $1, without the caches the system's own tools write there.
left_files() {
	(cd "$1" && find . ! -type d ! -path './.local/share/mime/[!p]*' ! -name mimeinfo.cache ! -name icon-theme.cache -printf '%P ')
}

# The system's shared folders are stand-ins under $sys, which the scripts add to the real ones.
sys="$work/holder/sys"
mkdir -p "$sys"
user_install "$work/home-shared"
other_home="$work/other-home"
mkdir "$work/links" "$work/sudo"
printf '#!/bin/sh\necho "other:x:1:1::%s:/bin/sh"\n' "$other_home" > "$work/sudo/getent"
chmod +x "$work/sudo/getent"
for dir in "$sys" "$sys"/{opt,usr,usr/bin,usr/lib,usr/local,usr/local/bin,usr/local/lib,usr/local/sbin,usr/local/share,usr/share,home,root,etc,var,bin,lib,tmp} "$work/holder" \
	"$HOME" "$HOME/.local" "$HOME/.local"/{lib,share,bin} "$other_home" "$other_home/.local/lib"; do
	mkdir -p "$sys"/{opt,usr/bin,usr/lib,usr/local/bin,usr/local/lib,usr/local/sbin,usr/local/share,usr/share,home,root,etc,var,bin,lib,tmp} "$HOME/.local"/{lib,share,bin} "$other_home/.local/lib"
	# A list there does not make the folder the install's.
	echo mine > "$dir/keep"
	printf 'keep\0' > "$dir/.remnants-files"
	ln -sfn "$dir" "$work/links/shared"
	before="$(snapshot "$work/holder") $(snapshot "$HOME") $(snapshot "$other_home")"
	for script in install uninstall; do
		wrong=""
		for prefix in "$dir" "$work/links/shared" "$dir/" "$dir/none/.." "${dir%/*}//./${dir##*/}"; do
			status=0
			PATH="$work/sudo:$PATH" SUDO_USER=other INSTALL_TEST_ROOT="$sys" \
				bash "$tarball_dir/$script.sh" --user --prefix "$prefix" > "$work/out" 2> "$work/err" || status=$?
			after="$(snapshot "$work/holder") $(snapshot "$HOME") $(snapshot "$other_home")"
			if [ "$status" != 1 ] || [ "$after" != "$before" ] || ! grep -q "a folder other programs share" "$work/err"; then
				wrong+="$prefix "
			fi
		done
		check "$script.sh refuses ${dir#"$work"/} in every spelling" "$wrong" ""
	done
	rm -f "$dir/keep" "$dir/.remnants-files"
done

# The guard on its own, asked about the real folders; it only answers.
for script in install uninstall; do
	guard=$(sed -n '/^real_path()/,/^}/p' "$tarball_dir/$script.sh")
	wrong=""
	for dir in / /opt /usr /usr/local /home /root /etc /var /bin /lib /tmp \
		/boot /dev /lib64 /media /mnt /proc /run /sbin /srv /sys /usr/bin /usr/lib /usr/lib64 /usr/libexec /usr/sbin /usr/share /usr/local/bin /usr/local/lib /usr/local/sbin /usr/local/share /var/lib; do
		for root in "" "$sys"; do
			(eval "$guard"; real_path "$dir" real; INSTALL_TEST_ROOT="$root" is_shared "$real") || wrong+="$dir "
		done
	done
	for dir in /opt/remnants /usr/lib/remnants /usr/share/remnants /usr/local/lib/remnants; do
		(eval "$guard"; is_shared "$dir") && wrong+="$dir "
	done
	check "the guard of $script.sh knows the real folders, with and without a test root" "$wrong" ""
done

export HOME="$work/home-new"
mkdir "$HOME"
user_install "$HOME" --prefix "$HOME/.local/lib"
check "an install into a shared folder that does not exist yet makes nothing" "$status $(ls -A "$HOME")" "1 "

# Only the list proves an install, whatever the folder looks like.
user_install "$work/home-foreign"
mkdir "$work/foreign"
echo mine > "$work/foreign/remnants"
before="$(snapshot "$work/foreign") $(snapshot "$HOME")"
user_uninstall --prefix "$work/foreign"
check "an uninstall of a folder without a list touches nothing" \
	"$status $(snapshot "$work/foreign") $(snapshot "$HOME") $(wc -l < "$work/err")" "1 $before 1"
user_uninstall --prefix "$work/not-there"
check "an uninstall of a named folder that is not there touches nothing" "$status $(snapshot "$HOME")" "1 ${before#* * }"

# A folder in use keeps the owner's files: the install stops before the first write and names the one in its way.
taken() {
	before="$(snapshot "$work/taken") $(snapshot "$HOME")"
	user_install "$HOME" --prefix "$work/taken"
	check "$1" "$status $(snapshot "$work/taken") $(snapshot "$HOME") $(grep -cE "already has something else named $2\.\$" "$work/err")" "1 $before 1"
}
export HOME="$work/home-taken"
mkdir "$HOME"
while IFS='|' read what name make; do
	mkdir "$work/taken"
	echo mine > "$work/taken/other"
	(cd "$work/taken" && eval "$make")
	taken "an install over $what of the owner's stops" "$name"
	rm -r "$work/taken"
done <<'EOF'
a file|-dash|echo mine > ./-dash
a program of the same name|remnants|echo mine > remnants
a program of the same name beside another uninstall.sh|(remnants\|uninstall.sh)|echo mine > remnants; echo mine > uninstall.sh
a dangling link|link|ln -s nowhere link
a folder where the package has a file|-dash|mkdir ./-dash
a file where the package has a folder|bin|echo mine > bin
a link to a folder elsewhere|bin|mkdir else; ln -s else bin
a file in a folder both have|bin/remnants|mkdir bin; echo mine > bin/remnants
EOF
user_install "$HOME" --prefix "$work/taken"
echo mine > "$work/taken/new file"
echo ours > "$tarball_dir/new file"
taken "an update that brings a name the owner already uses stops" 'new\\ file'
user_uninstall --prefix "$work/taken"
check "and the uninstall leaves the owner's file" "$status $(find "$work/taken" -mindepth 1 -printf '%P ') $(cat "$work/taken/new file")" "0 new file  mine"
rm -r "$work/taken"
user_install "$HOME" --prefix "$work/taken"
echo newer > "$tarball_dir/new file"
user_install "$HOME" --prefix "$work/taken"
check "an update replaces what the install before it brought" "$status $(cat "$work/taken/new file")" "0 newer"
rm "$work/taken/.remnants-files"
echo newest > "$tarball_dir/new file"
user_install "$HOME" --prefix "$work/taken"
check "an install from before the list existed is updated" "$status $(cat "$work/taken/new file")" "0 newest"
user_uninstall --prefix "$work/taken"
rm "$tarball_dir/new file"

# Root through su has no SUDO_USER, so the homes come from the whole passwd list.
bob="$work/bob-home"
mkdir "$bob" "$work/su" "$work/noreal"
printf '#!/bin/sh\n[ $# = 1 ] || exit 2\necho "root:x:0:0::/root:/bin/sh"\necho "bob:x:1:1::%s:/bin/sh"\n' "$bob" > "$work/su/getent"
printf '#!/bin/sh\nexit 1\n' > "$work/noreal/realpath"
chmod +x "$work/su/getent" "$work/noreal/realpath"
echo mine > "$bob/keep"
printf 'keep\0' > "$bob/.remnants-files"
before=$(snapshot "$bob")
for script in install uninstall; do
	status=0
	(unset SUDO_USER; PATH="$work/su:$PATH" bash "$tarball_dir/$script.sh" --user --prefix "$bob") > "$work/out" 2> "$work/err" || status=$?
	check "$script.sh refuses another person's home without sudo" \
		"$status $(snapshot "$bob") $(grep -c "a folder other programs share" "$work/err")" "1 $before 1"
	status=0
	PATH="$work/noreal:$PATH" bash "$tarball_dir/$script.sh" --user --prefix "$bob/app" > "$work/out" 2> "$work/err" || status=$?
	check "$script.sh says so when it cannot work out the real path" \
		"$status $(snapshot "$bob") $(wc -l < "$work/err")" "1 $before 1"
done

user_install "$work/home-list"
app="$HOME/.local/lib/remnants"
check "the list names everything under the prefix but itself" \
	"$(LC_ALL=C sort -z "$app/.remnants-files" | cksum)" \
	"$(cd "$app" && find . -mindepth 1 ! -name .remnants-files -printf '%P\0' | LC_ALL=C sort -z | cksum)"
check "the installed files are those of the tarball" \
	"$(cd "$app" && find . ! -name .remnants-files -printf '%P %y %m %l\0' | sort -z | cksum)" \
	"$(cd "$tarball_dir" && find . \( -path ./share -o -path ./install.sh \) -prune -o -printf '%P %y %m %l\0' | sort -z | cksum)"
user_uninstall
check "an install and its uninstall leave no file and no app folder" \
	"$status $(left_files "$HOME") $(ls -A "$HOME/.local/lib")" "0  "

user_install "$work/home-added"
app="$HOME/.local/lib/remnants"
echo mine > "$app/bin/my notes"
mkdir "$app/my folder"
user_uninstall
check "files the install did not put there stay" "$status $(find "$app" -mindepth 1 -printf '%P,' 2>&1 | tr ',' '\n' | sort | tr '\n' ',')" \
	"0 bin,bin/my notes,my folder,"
check "and the uninstall says how many and where" "$(sed -n '/^Left in/,/^Remnants/p' "$work/out" | sort)" \
	"$(printf '%s\n' "Left in $app, because the install did not put them there: 2" "  $app/bin/my\\ notes" "  $app/my\\ folder" \
		"Remnants removed. Your settings in ~/.config/Remnants and your extensions in ~/.remnants were kept." | sort)"

mkdir -p "$work/home-bin/app/bin"
user_install "$work/home-bin" --prefix "$work/home-bin/app"
user_uninstall --prefix "$work/home-bin/app"
check "a folder that was there before the install stays" "$status $(find "$HOME/app" -mindepth 1 -printf '%P' 2>&1)" "0 bin"

# A tar that stops after the first file it unpacks.
mkdir "$work/cuttar"
printf '#!/bin/sh\n[ "$1" = -xf ] || exec "%s" "$@"\nmkdir "${4:-.}/bin"\necho half > "${4:-.}/bin/remnants"\nexit 1\n' "$(command -v tar)" \
	> "$work/cuttar/tar"
chmod +x "$work/cuttar/tar"
PATH="$work/cuttar:$PATH" user_install "$work/home-cut"
cut=$status
user_uninstall
check "an install cut off halfway can still be removed" \
	"$((cut != 0)) $status $(left_files "$HOME") $(ls -A "$HOME/.local/lib")" "1 0  "

if [ "$(id -u)" != 0 ]; then
	user_install "$work/home-again"
	chmod 555 "$HOME/.local/lib/remnants/bin"
	user_uninstall
	cut=$status
	chmod 755 "$HOME/.local/lib/remnants/bin"
	user_uninstall
	check "an uninstall that could not delete a file can be run again" \
		"$((cut != 0)) $status $(left_files "$HOME") $(ls -A "$HOME/.local/lib")" "1 0  "
fi

# Lists that point outside the install.
mkdir "$work/outside-dir"
for entry in "../../../../outside" "bin/../../../../../outside" ".." "$work/outside" "moved/file" "" "." "bin/./remnants"; do
	echo mine | tee "$work/outside" > "$work/outside-dir/file"
	user_install "$work/home-entry"
	ln -sfn "$work/outside-dir" "$HOME/.local/lib/remnants/moved"
	printf '%s\0' "$entry" >> "$HOME/.local/lib/remnants/.remnants-files"
	before="$(snapshot "$HOME") $(cat "$work/outside" "$work/outside-dir/file")"
	user_uninstall
	check "a list with the entry '${entry/"$work"/}' is refused and nothing is deleted" \
		"$status $(snapshot "$HOME") $(cat "$work/outside" "$work/outside-dir/file" 2>&1)" "1 $before"
	rm -rf "$work/home-entry"
done

# A prefix with a space, both quotes and a line break, removed with the command install.sh prints.
odd_prefix="$work/home-odd/my \"app\" it's"$'\n'"here"
user_install "$work/home-odd" --prefix "$odd_prefix"
check "an install into a folder with odd characters runs" "$status $("$HOME/.local/bin/remnants")" "0 cli"
printed=$(sed -n '/^  uninstall:  /,/^$/p' "$work/out")
status=0
bash -c "${printed#  uninstall:  }" > "$work/out" 2> "$work/err" || status=$?
check "the uninstall command install.sh prints removes it" "$status $(left_files "$HOME") $(ls -d "$HOME"/my* 2>/dev/null)" "0  "

mkdir "$work/cwd"
(cd "$work/cwd" && user_install "$work/home-rel" --prefix apps/remnants)
export HOME="$work/home-rel"
check "a relative --prefix gives a launcher and a menu entry with the full path" \
	"$("$HOME/.local/bin/remnants") $(grep -m1 '^Exec=' "$HOME/.local/share/applications/remnants.desktop")" \
	"cli Exec=\"$work/cwd/apps/remnants/remnants\" --ozone-platform-hint=auto %F"

mkdir "$work/real-app"
ln -s "$work/real-app" "$work/links/app"
user_install "$work/home-link" --prefix "$work/links/app"
check "a prefix that is a symlink stands for its folder" "$status $(readlink "$HOME/.local/bin/remnants")" "0 $work/real-app/bin/remnants"
user_uninstall --prefix "$work/links/app"
check "and is removed with its launcher" "$status $(left_files "$HOME") $(ls -d "$work/real-app" 2>/dev/null)" "0  "

# A newer version over an older one, with a file the newer one no longer has.
mkdir "$tarball_dir/old"
touch "$tarball_dir/old/file"
user_install "$work/home-over"
rm -r "$tarball_dir/old"
user_install "$work/home-over"
user_uninstall
check "an install over an older one is removed with the older one's files" \
	"$status $(left_files "$HOME") $(ls -A "$HOME/.local/lib")" "0  "

# An update takes away what the install before it brought and the new tarball lacks, as a deb or rpm upgrade does.
mkdir -p "$tarball_dir/gone/sub" "$tarball_dir/kept"
touch "$tarball_dir/gone/sub/package.json" "$tarball_dir/gone/file" "$tarball_dir/kept/old"
user_install "$work/home-upgrade"
app_dir="$HOME/.local/lib/remnants"
echo mine > "$app_dir/kept/mine"
rm -r "$tarball_dir/gone" "$tarball_dir/kept/old"
user_install "$work/home-upgrade"
check "an update removes the files and folders the new version no longer has" \
	"$status $(ls -A "$app_dir/kept" | tr '\n' ' ')$(ls -d "$app_dir/gone" 2>/dev/null) $(tr '\0' '\n' < "$app_dir/.remnants-files" | grep -c '^gone\|^kept/old$' || true)" "0 mine  0"
check "and keeps the owner's file in a folder both have" "$(cat "$app_dir/kept/mine")" "mine"
user_uninstall
rm -r "$tarball_dir/kept"

mkdir -p "$tarball_dir/gone" "$work/upgrade-else"
touch "$tarball_dir/gone/file"
user_install "$work/home-upgrade2"
app_dir="$HOME/.local/lib/remnants"
echo mine > "$app_dir/gone/mine"
echo mine > "$work/upgrade-else/file"
echo mine > "$work/upgrade-else/keep"
printf 'linked/file\0../keep\0' >> "$app_dir/.remnants-files"
ln -s "$work/upgrade-else" "$app_dir/linked"
echo mine > "$HOME/.local/lib/keep"
rm -r "$tarball_dir/gone"
user_install "$work/home-upgrade2"
check "an update keeps the owner's file in a folder the new version no longer has" \
	"$status $(ls -A "$app_dir/gone" 2>/dev/null)" "0 mine"
check "an update deletes nothing through a link or outside the install" \
	"$(cat "$work/upgrade-else/file" "$work/upgrade-else/keep" "$HOME/.local/lib/keep" | tr '\n' ' ')" "mine mine mine "
# The list now names paths uninstall.sh refuses, so this install is cleared by hand.
rm -r "$app_dir" "$HOME/.local/lib/keep"

# The old files go only once the new ones are in, and one that cannot go stops nothing.
mkdir -p "$tarball_dir/gone"
touch "$tarball_dir/gone/file"
user_install "$work/home-upgrade3"
app_dir="$HOME/.local/lib/remnants"
rm -r "$tarball_dir/gone"
mkdir "$work/cut"
printf '#!/bin/sh\ncase "$1" in -x*) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v tar)" > "$work/cut/tar"
chmod +x "$work/cut/tar"
PATH="$work/cut:$PATH" user_install "$HOME"
check "an update cut off before the new files are in keeps the old ones" "$status $(ls -A "$app_dir/gone")" "1 file"
if [ "$(id -u)" != 0 ]; then
	mkdir -p "$app_dir/gone"
	touch "$app_dir/gone/file"
	chmod 555 "$app_dir/gone"
	user_install "$HOME"
	check "an update goes on past an old file it cannot remove, which stays listed" \
		"$status $(readlink "$HOME/.local/bin/remnants") $(tr '\0' '\n' < "$app_dir/.remnants-files" | grep -cx 'gone/file' || true)" \
		"0 $app_dir/bin/remnants 1"
	chmod 755 "$app_dir/gone"
fi
user_uninstall

# A user install writes no shell completions, so the owner's own under those names stay.
user_install "$work/home-completions"
mkdir -p "$HOME/.local/share/bash-completion/completions" "$HOME/.local/share/zsh/site-functions"
echo mine > "$HOME/.local/share/bash-completion/completions/remnants"
echo mine > "$HOME/.local/share/zsh/site-functions/_remnants"
user_uninstall
check "a user uninstall keeps the owner's shell completions" \
	"$status $(cat "$HOME/.local/share/bash-completion/completions/remnants" "$HOME/.local/share/zsh/site-functions/_remnants" 2>&1 | tr '\n' ' ')" "0 mine mine "

# Two installs side by side share one menu; the entries in it are those of the last one installed.
desktop=".local/share/applications/remnants.desktop"
handler=".local/share/applications/remnants-url-handler.desktop"
# What is left in the folders both installs share.
shared_files() { left_files "$HOME" | tr ' ' '\n' | grep '^\.local/' | tr '\n' ' ' || true; }
# The menu entries the uninstall says it left, without $HOME.
named() { sed -n '/^Menu entries left/,/^[^ ]/p' "$work/out" | grep '^  ' | sed "s|^  $HOME/||" | tr '\n' ' ' || true; }

for second in two 'one/two' 'od d "q" $x `y` 100%% a\d %f' one2; do
	name=${second/\//-}
	user_install "$work/home-side $name" --prefix "$work/home-side $name/one"
	user_install "$HOME" --prefix "$HOME/$second"
	before="$(snapshot "$HOME/.local/share/applications") $(shared_files)"
	user_uninstall --prefix "$HOME/one"
	check "removing the first of two installs keeps the menu of the second ($second)" \
		"$status $(snapshot "$HOME/.local/share/applications") $(shared_files) $("$HOME/.local/bin/remnants")" "0 $before cli"
	check "and names the entries that stay ($second)" \
		"$(grep -c '^Menu entries left.*: 2$' "$work/out") $(grep -c 'remnants\(-url-handler\)\?\.desktop$' "$work/out")" "1 2"
	user_uninstall --prefix "$HOME/$second"
	check "removing the second one after it leaves nothing ($second)" "$status $(left_files "$HOME") $(grep -c '^Menu' "$work/out")" "0  0"

	user_install "$HOME" --prefix "$HOME/one"
	user_install "$HOME" --prefix "$HOME/$second"
	user_uninstall --prefix "$HOME/$second"
	check "removing the second of two installs first removes its menu ($second)" \
		"$status $(shared_files) $("$HOME/one/bin/remnants")" "0  cli"
	user_uninstall --prefix "$HOME/one"
	check "removing the first one after it leaves nothing ($second)" "$status $(left_files "$HOME")" "0 "
done

# One entry of each install.
user_install "$work/home-mixed" --prefix "$work/home-mixed/one"
cp "$HOME/$handler" "$work/first-handler"
user_install "$HOME" --prefix "$HOME/two"
cp "$work/first-handler" "$HOME/$handler"
user_uninstall --prefix "$HOME/two"
check "each menu entry is looked at on its own" \
	"$status $(ls "$HOME/.local/share/applications" | grep remnants) $(named)$(ls "$HOME/.local/share/icons/hicolor/512x512/apps" | wc -l)" \
	"0 remnants-url-handler.desktop $handler 1"

# Installed through a home that is a symlink, removed by its real path.
mkdir "$work/real-home"
ln -s "$work/real-home" "$work/link-home"
user_install "$work/link-home"
user_uninstall --prefix "$work/real-home/.local/lib/remnants"
check "an entry that spells the same folder another way is the install's" "$status $(left_files "$work/real-home")" "0 "

# Entries nobody can read as this install's.
user_install "$work/home-unread"
start="$HOME/.local/lib/remnants/remnants"
for text in "" "[Desktop Entry]" "Exec=$start %F" "Exec=\"$start" "#Exec=\"$start\"" "Exec=\"remnants\"" \
	"Exec=\"$start-other\"" "Exec=env \"$start\"" "TryExec=\"$start\""; do
	user_install "$HOME"
	printf '%s\n' "$text" > "$HOME/$desktop"
	user_uninstall
	check "an entry with '${text/"$HOME"/}' stays and is named" \
		"$status $(cat "$HOME/$desktop" 2>&1) $(named)$(ls "$HOME/.local/share/icons/hicolor/512x512/apps" | wc -l) $(cat "$work/err")" "0 $text $desktop 1 "
done
user_install "$HOME"
ln -sfn "$work/nowhere" "$HOME/$desktop"
user_uninstall
check "an entry that is a link to nothing stays and is named" "$status $(readlink "$HOME/$desktop") $(named)" "0 $work/nowhere $desktop "
rm -f "$HOME/$desktop"
if [ "$(id -u)" != 0 ]; then
	user_install "$HOME"
	chmod 000 "$HOME/$desktop"
	user_uninstall
	check "an entry that cannot be opened stays and is named" "$status $(ls "$HOME/$desktop") $(named)$(cat "$work/err")" "0 $HOME/$desktop $desktop "
fi

# A backslash in the prefix is a character like any other. The folders a tar that reads it as an escape
# would unpack into are there, so a file that lands in one shows.
for name in 'a\b' 'a\n' 'a\\b' 'a\101' 'a\'; do
	user_install "$work/home-slashes" --prefix "$work/home-slashes/plain"
	mkdir -p "$HOME/$name" "$HOME/aA" "$HOME/a" "$HOME/a"$'\n' "$HOME/a"$'\b' "$HOME/a\\" "$HOME/a\\b"
	user_uninstall --prefix "$HOME/plain"
	prefix="$HOME/$name"
	around() { (cd "$HOME" && find . -path './.local' -prune -o -path "./${name//\\/\\\\}" -prune -o -printf '%P %y,') | tr '\n\b' '??'; }
	before=$(around)
	user_install "$HOME" --prefix "$prefix"
	first=$status
	user_install "$HOME" --prefix "$prefix"
	check "an install and one over it work with the prefix $name" \
		"$first $status $("$HOME/.local/bin/remnants" 2>&1) $(cd "$prefix" && find . ! -name .remnants-files -printf '%P %y %m %l\0' | sort -z | cksum)" \
		"0 0 cli $(cd "$tarball_dir" && find . \( -path ./share -o -path ./install.sh \) -prune -o -printf '%P %y %m %l\0' | sort -z | cksum)"
	check "and put nothing beside it ($name)" "$(around)" "$before"
	user_uninstall --prefix "$prefix"
	check "and the uninstall leaves nothing ($name)" "$status $(left_files "$HOME") $(ls -A "$prefix" 2> /dev/null) $(around)" "0   $before"
	rm -rf "$work/home-slashes"
done

# A guard, green before the fix too: the same for the folder the tarball was unpacked into.
mkdir "$work/from a\\b"
cp -r "$tarball_dir" "$work/from a\\b/"
export HOME="$work/home-from"
status=0
bash "$work/from a\\b/${tarball_dir##*/}/install.sh" --user > "$work/out" 2> "$work/err" || status=$?
check "an install out of a folder with a backslash runs" "$status $("$HOME/.local/bin/remnants" 2>&1)" "0 cli"

# The new list is a file of its own, whatever lies under its name.
echo mine > "$work/linked"
user_install "$work/home-newlist"
app="$HOME/.local/lib/remnants"
before=$(cksum < "$app/.remnants-files")
ln -s "$work/linked" "$app/.remnants-files.new"
user_install "$HOME"
check "an install does not write its list through a link" \
	"$status $(cat "$work/linked" | tr '\0' ' ') $(find "$app" -name '.remnants-files*' -printf '%P %y') $(cksum < "$app/.remnants-files")" \
	"0 mine .remnants-files f $before"

# Nor its menu entry.
mkdir -p "$work/home-menu/.local/share/applications"
echo mine > "$work/home-menu/mine"
ln -s "$work/home-menu/mine" "$work/home-menu/.local/share/applications/remnants.desktop"
user_install "$work/home-menu"
check "an install does not write its menu entry through a link" \
	"$status $(cat "$HOME/mine") $(grep -c '^\[Desktop Entry\]' "$HOME/.local/share/applications/remnants.desktop")" "0 mine 1"

# A program of the user's own under the launcher's name.
mkdir -p "$work/home-own/.local/bin"
echo mine > "$work/home-own/.local/bin/remnants"
user_install "$work/home-own"
check "an install stops at a file of the user's under the launcher's name" \
	"$status $(cat "$HOME/.local/bin/remnants") $(ls -A "$HOME/.local/lib/remnants" 2> /dev/null)" "1 mine "

# A link of the user's own under that name, to a wrapper of theirs.
mkdir -p "$work/home-ownlink/.local/bin"
printf '#!/bin/sh\necho mine\n' > "$work/home-ownlink/wrapper"
chmod +x "$work/home-ownlink/wrapper"
ln -s "$work/home-ownlink/wrapper" "$work/home-ownlink/.local/bin/remnants"
user_install "$work/home-ownlink"
check "an install stops at a link of the user's under the launcher's name" \
	"$status $(readlink "$HOME/.local/bin/remnants") $(ls -A "$HOME/.local/lib/remnants" 2> /dev/null)" "1 $HOME/wrapper "

# A link whose target is gone is replaced.
mkdir -p "$work/home-gone/.local/bin"
ln -s "$work/home-gone/nowhere" "$work/home-gone/.local/bin/remnants"
user_install "$work/home-gone"
check "an install replaces a launcher link that leads nowhere" "$status $("$HOME/.local/bin/remnants")" "0 cli"

# A link into an install made before the list existed, in another folder, is replaced too.
user_install "$work/home-older"
rm -f "$HOME/.local/lib/remnants/.remnants-files"
user_install "$HOME" --prefix "$HOME/new"
check "an install elsewhere replaces the launcher link of an install from before the list existed" \
	"$status $(readlink "$HOME/.local/bin/remnants")" "0 $HOME/new/bin/remnants"

# The same over an install made before the list existed.
user_install "$work/home-before"
app="$HOME/.local/lib/remnants"
rm -f "$app/.remnants-files"
before=$(snapshot "$HOME")
user_uninstall
check "an uninstall of an install without a list touches nothing and says what to do" \
	"$status $(snapshot "$HOME") $(grep -c 'install the current version into the same folder first' "$work/err")" "1 $before 1"
user_install "$work/home-before"
user_uninstall
check "after installing over it the uninstall leaves nothing" "$status $(left_files "$HOME") $(ls -A "$HOME/.local/lib")" "0  "

# The caches are left alone when their folder is gone.
user_install "$work/home-caches"
rm -r "$HOME/.local/share/mime" "$HOME/.local/share/icons"
PATH="$work/mime:$PATH" user_uninstall
check "an uninstall without the mime and icon folders finishes without an error" "$status $(cat "$work/err")" "0 "

# A tar that stops halfway through writing the archive.
mkdir "$work/halftar"
printf '#!/bin/sh\n[ "$1" = -czf ] && echo half > "$2"\nexit 2\n' > "$work/halftar/tar"
chmod +x "$work/halftar/tar"
status=0
PATH="$work/halftar:$PATH" bash "$odd/repo/build/linux/package-tarball.sh" x64 1.0.0 "$odd/half" > /dev/null 2>&1 || status=$?
check "a tarball stopped halfway leaves no archive behind" "$status $(ls -A "$odd/half" | tr '\n' ' ')" "2 "

# A run that fails before the archive is written, with a partial variable already in the environment.
touch "$odd/not-a-folder" "$odd/keep"
status=0
partial="$odd/keep" bash "$odd/repo/build/linux/package-tarball.sh" x64 1.0.0 "$odd/not-a-folder/out" > /dev/null 2>&1 || status=$?
check "a failed tarball run leaves the file an inherited partial variable names" "$status $(ls "$odd/keep")" "1 $odd/keep"

# package-dmg.sh with stand-ins for the macOS tools. A scanner reads in the mounted image, so only a
# forced detach takes it off.
mkdir -p "$work/mac" "$work/dmg/repo/build/darwin" "$work/dmg/VSCode-darwin-arm64/Remnants.app"
cp "$build/darwin/package-dmg.sh" "$work/dmg/repo/build/darwin/"
echo '{ "nameLong": "Remnants" }' > "$work/dmg/repo/product.json"
printf '#!/bin/sh\ncp -R "$1" "$2"\n' > "$work/mac/ditto"
printf '#!/bin/sh\nexit 0\n' > "$work/mac/codesign"
cat > "$work/mac/hdiutil" <<'EOF'
#!/usr/bin/env bash
case "$1" in
create) echo image > "${!#}" ;;
attach) mkdir "$4/Remnants.app" && ln -s /Applications "$4/Applications" ;;
detach) [ "$3" = "-force" ] || exit 16; rm -r "$2/Remnants.app" "$2/Applications" ;;
esac
EOF
chmod +x "$work/mac/"*
status=0
PATH="$work/mac:$PATH" bash "$work/dmg/repo/build/darwin/package-dmg.sh" arm64 1.0.0 "$work/dmg/out" > /dev/null 2>&1 || status=$?
check "a disk image another program still reads is finished" "$status $(ls "$work/dmg/out")" "0 Remnants-darwin-arm64-1.0.0.dmg"

export HOME=$real_home

exit "$failed"
