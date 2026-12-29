#!/usr/bin/env bash
# Pins what package() in the PKGBUILD template packages, on a made-up tarball tree, without makepkg: bash resources/linux/arch/pkgbuild.test.sh
set -euo pipefail
export LC_ALL=C

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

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

sed -e 's|@@APPNAME@@|remnants|g' -e 's|@@PKGVER@@|1.0.0|g' -e 's|@@PKGDESC@@|test|g' \
	-e 's|@@ARCHES@@|x86_64 aarch64|g' -e 's|@@URL@@|https://example.com|g' -e '/@@SOURCES@@/d' \
	"$here/PKGBUILD.template" > "$work/PKGBUILD"

# A tarball tree as build/linux/package-tarball.sh lays it out; $1 is x64 or arm64.
tarball() {
	local t="$work/src/Remnants-linux-$1"
	mkdir -p "$t/bin" "$t/resources/app" "$t/share/applications" "$t/share/icons/hicolor/512x512/apps" \
		"$t/share/metainfo" "$t/share/mime/packages" "$t/share/bash-completion/completions" "$t/share/zsh/site-functions"
	echo "$1" > "$t/remnants"
	echo cli > "$t/bin/remnants"
	echo sandbox > "$t/chrome-sandbox"
	echo licence > "$t/resources/app/LICENSE.txt"
	echo install > "$t/install.sh"
	echo uninstall > "$t/uninstall.sh"
	for f in applications/remnants.desktop applications/remnants-url-handler.desktop icons/hicolor/512x512/apps/remnants.png \
		metainfo/remnants.appdata.xml mime/packages/remnants-workspace.xml bash-completion/completions/remnants zsh/site-functions/_remnants; do
		echo "$f" > "$t/share/$f"
	done
}
tarball x64
tarball arm64

# Runs package() for the architecture $1 into a fresh $work/pkg; prints its exit status.
package_for() {
	rm -rf "$work/pkg" "$work/setuid"
	mkdir "$work/pkg"
	(
		cd "$work"
		# shellcheck disable=SC1091
		source "$work/PKGBUILD"
		# Records a setuid request, which a test machine may refuse; makepkg grants it under fakeroot.
		chmod() { if [ "$1" = 4755 ]; then echo "${2#"$work/pkg"}" >>"$work/setuid"; command chmod 755 "$2"; else command chmod "$@"; fi; }
		srcdir="$work/src" pkgdir="$work/pkg" CARCH=$1 package
	) > "$work/out" 2>&1 && echo 0 || echo $?
}

listing() { (cd "$work/pkg" && find . ! -type d | sort | tr '\n' ' '); }

expected="./opt/remnants/bin/remnants ./opt/remnants/chrome-sandbox ./opt/remnants/remnants ./opt/remnants/resources/app/LICENSE.txt"
expected+=" ./usr/bin/remnants ./usr/share/applications/remnants-url-handler.desktop ./usr/share/applications/remnants.desktop"
expected+=" ./usr/share/bash-completion/completions/remnants ./usr/share/icons/hicolor/512x512/apps/remnants.png"
expected+=" ./usr/share/licenses/remnants-bin/LICENSE.txt ./usr/share/metainfo/remnants.appdata.xml"
expected+=" ./usr/share/mime/packages/remnants-workspace.xml ./usr/share/zsh/site-functions/_remnants "

check "an x86_64 package is built" "$(package_for x86_64)" 0
check "it holds the app, its launcher, its menu entries, icon, completions and licence, and nothing else" "$(listing)" "$expected"
check "the app is the x64 one" "$(cat "$work/pkg/opt/remnants/remnants")" x64
check "the launcher links to the app's own command" "$(readlink "$work/pkg/usr/bin/remnants")" /opt/remnants/bin/remnants
check "the sandbox helper is made setuid" "$(cat "$work/setuid")" /opt/remnants/chrome-sandbox
check "the menu entry is the tarball's" "$(cat "$work/pkg/usr/share/applications/remnants.desktop")" applications/remnants.desktop

check "an aarch64 package is built" "$(package_for aarch64)" 0
check "the app is the arm64 one" "$(cat "$work/pkg/opt/remnants/remnants")" arm64
check "it holds the same files" "$(listing)" "$expected"

check "another architecture stops" "$(package_for armv7h)" 1
check "and says why" "$(cat "$work/out")" "unsupported architecture: armv7h"

exit $failed
