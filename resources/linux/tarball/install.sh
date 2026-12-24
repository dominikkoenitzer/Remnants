#!/usr/bin/env bash
#
# Install @@NAME_LONG@@ from this tarball on any Linux distribution.
#
#   sudo ./install.sh                     system-wide (/opt/@@APPNAME@@)
#   ./install.sh --user                   just for you, no root (~/.local)
#   sudo ./install.sh --prefix /opt/foo   somewhere else
#
# On Arch, prefer the PKGBUILD from the release page so pacman owns the files.
set -euo pipefail

APP="@@APPNAME@@"
NAME="@@NAME_LONG@@"
ICON="@@ICON@@"
VERSION="@@VERSION@@"

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

usage() {
	cat <<EOF
Install $NAME $VERSION.

  --user            install under ~/.local, without root
  --system          install system-wide (default; needs root)
  --prefix DIR      install the application into DIR
  -h, --help        show this message
EOF
}

mode=system
prefix=""
while [ $# -gt 0 ]; do
	case "$1" in
	--user) mode=user ;;
	--system) mode=system ;;
	--prefix)
		prefix=${2:?--prefix needs a directory}
		shift
		;;
	--prefix=*) prefix=${1#*=} ;;
	-h | --help)
		usage
		exit 0
		;;
	*)
		echo "unknown option: $1" >&2
		usage >&2
		exit 2
		;;
	esac
	shift
done

if [ "$mode" = user ]; then
	: "${prefix:=$HOME/.local/lib/$APP}"
	bindir="$HOME/.local/bin"
	sharedir="$HOME/.local/share"
else
	: "${prefix:=/opt/$APP}"
	bindir="/usr/local/bin"
	sharedir="/usr/share"
	if [ "$(id -u)" != 0 ]; then
		echo "A system-wide install writes to $prefix and $sharedir." >&2
		echo "Re-run it with sudo, or install just for yourself with: ./install.sh --user" >&2
		exit 1
	fi
fi

# A trailing slash would put a double slash into the launcher link, which uninstall.sh compares as a string.
while [ "${#prefix}" -gt 1 ] && [ "${prefix%/}" != "$prefix" ]; do
	prefix=${prefix%/}
done

# A minimal system can be missing libraries Electron links against, and the
# loader's own error names a path inside the install rather than what to fetch.
# ldd names the libraries themselves, before anything has been copied anywhere.
if command -v ldd >/dev/null 2>&1; then
	missing=$(ldd "$here/$APP" 2>/dev/null | awk '/not found/ { print $1 }' | sort -u) || true
	if [ -n "$missing" ]; then
		echo "These shared libraries are missing on this system:" >&2
		echo "$missing" | sed 's/^/  /' >&2
		echo >&2
		echo "$NAME will not start until they are installed. The .deb and .rpm packages" >&2
		echo "on the release page pull them in for you; this tarball cannot." >&2
		echo >&2
	fi
fi

echo "Installing $NAME $VERSION into $prefix"

# Every target folder is made and checked first, so one it cannot write stops the install before anything is copied.
for dir in "$sharedir/applications" "$sharedir/icons/hicolor/512x512/apps" "$sharedir/metainfo" \
	"$sharedir/mime/packages" "$bindir" "$prefix"; do
	if ! install -d "$dir" 2>/dev/null || [ ! -w "$dir" ]; then
		echo "Cannot write to $dir." >&2
		exit 1
	fi
done

# tar rather than cp so symlinks and the executable bits survive. install.sh,
# uninstall.sh and the staged share/ tree are placed separately below.
tar -cf - -C "$here" --exclude=./install.sh --exclude=./uninstall.sh --exclude=./share . |
	tar -xf - -C "$prefix"
install -m755 "$here/uninstall.sh" "$prefix/uninstall.sh"

# Exec splits on spaces, so the path is quoted and escaped as the desktop entry spec asks.
exec_path=$prefix/$APP
exec_path=${exec_path//\\/'\\\\'}
exec_path=${exec_path//\"/'\\"'}
exec_path=${exec_path//\`/'\\`'}
exec_path=${exec_path//\$/'\\$'}
exec_path=\"${exec_path//%/%%}\"
# The shipped .desktop files point at the default prefix; retarget them if this
# install went elsewhere.
retarget() {
	local line
	while IFS= read -r line || [ -n "$line" ]; do
		printf '%s\n' "${line//"/opt/$APP/$APP"/"$exec_path"}"
	done <"$1"
}

retarget "$here/share/applications/$APP.desktop" >"$sharedir/applications/$APP.desktop"
retarget "$here/share/applications/$APP-url-handler.desktop" >"$sharedir/applications/$APP-url-handler.desktop"
chmod 644 "$sharedir/applications/$APP.desktop" "$sharedir/applications/$APP-url-handler.desktop"
install -m644 "$here/share/icons/hicolor/512x512/apps/$ICON.png" "$sharedir/icons/hicolor/512x512/apps/$ICON.png"
install -m644 "$here/share/metainfo/$APP.appdata.xml" "$sharedir/metainfo/$APP.appdata.xml"
install -m644 "$here/share/mime/packages/$APP-workspace.xml" "$sharedir/mime/packages/$APP-workspace.xml"

if [ "$mode" = system ]; then
	install -Dm644 "$here/share/bash-completion/completions/$APP" "$sharedir/bash-completion/completions/$APP"
	install -Dm644 "$here/share/zsh/site-functions/_$APP" "$sharedir/zsh/site-functions/_$APP"
fi

ln -sfn "$prefix/bin/$APP" "$bindir/$APP"

# Chromium falls back to this helper when the kernel denies unprivileged user
# namespaces. Most distros allow them, so it usually goes unused, but the setuid
# bit keeps Remnants launching on hardened kernels that turn them off. Only
# possible as root; a --user install runs with the namespace sandbox instead.
if [ "$mode" = system ] && [ -f "$prefix/chrome-sandbox" ]; then
	chown root:root "$prefix/chrome-sandbox"
	chmod 4755 "$prefix/chrome-sandbox"
fi

# Best effort: a missing tool here only delays the menu entry showing up.
command -v update-desktop-database >/dev/null && update-desktop-database -q "$sharedir/applications" || true
command -v update-mime-database >/dev/null && update-mime-database "$sharedir/mime" || true
command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -qtf "$sharedir/icons/hicolor" || true

uninstall_cmd="$prefix/uninstall.sh"
if [ "$mode" = user ]; then
	uninstall_cmd="$uninstall_cmd --user"
fi

echo
echo "$NAME is installed."
echo "  launch:     $APP            (or pick $NAME from your application menu)"
echo "  uninstall:  $uninstall_cmd"

case ":$PATH:" in
*":$bindir:"*) ;;
*)
	echo
	echo "Note: $bindir is not on your PATH. Add it to your shell profile:"
	echo "  export PATH=\"$bindir:\$PATH\""
	;;
esac
