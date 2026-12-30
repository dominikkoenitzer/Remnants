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

asked=$prefix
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

# The real path of $1 goes into the variable $2; NUL-ended, so a line break at its end survives.
real_path() { IFS= read -r -d '' "$2" < <(realpath -mz -- "$1"); }

# Whether $1, a real path, is a folder other programs share, or holds one.
is_shared() {
	local home dir shared homes
	shared=(/ /opt /usr /usr/local /home /root /etc /var /bin /lib /tmp)
	shared+=(/boot /dev /lib64 /media /mnt /proc /run /sbin /srv /sys /usr/bin /usr/lib /usr/lib64 /usr/libexec /usr/sbin /usr/share /usr/local/bin /usr/local/lib /usr/local/sbin /usr/local/share /var/lib)
	# For the tests: the same folders under another root, on top of the real ones and never instead of them.
	if [ -n "${INSTALL_TEST_ROOT:-}" ]; then
		shared+=("${shared[@]/#/$INSTALL_TEST_ROOT}")
	fi
	# As root HOME can be root's, so every home the system knows counts. The caller of sudo is asked for by name, because a directory server may not list everyone.
	homes=("${HOME:-}")
	while IFS= read -r home; do
		homes+=("$home")
	done < <({ getent passwd "${SUDO_USER:-}" || true; getent passwd || true; } 2>/dev/null | cut -d: -f6)
	for home in "${homes[@]}"; do
		if [ -n "$home" ]; then
			shared+=("$home" "$home/.local" "$home/.local/lib" "$home/.local/share" "$home/.local/bin")
		fi
	done
	while IFS= read -r -d '' dir; do
		case "$dir/" in
		"${1%/}/"*) return 0 ;;
		esac
	done < <(realpath -mz -- "${shared[@]}")
	return 1
}

if ! real_path "$prefix" real; then
	echo "Could not work out the real path of $prefix, so nothing was installed." >&2
	exit 1
fi
if is_shared "$real"; then
	echo "$real is a folder other programs share, or holds one, so nothing was installed." >&2
	echo "Give $NAME a folder of its own, such as ${real%/}/$APP." >&2
	exit 1
fi
# The default keeps its spelling unless it is a symlink itself.
if [ -n "$asked" ] || [ -L "$prefix" ]; then
	prefix=$real
fi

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

# What goes under the prefix. install.sh and the staged share/ tree do not; share/ is placed separately below.
files=()
while IFS= read -r -d '' file; do
	files+=("${file#./}")
done < <(cd "$here" && find . \( -path ./install.sh -o -path ./share \) -prune -o ! -path . -print0)

# uninstall.sh deletes only what this list names: paths relative to the prefix, each ended by a NUL.
list="$prefix/.$APP-files"
# An install from before the list existed made its folders itself; its uninstall.sh gives it away.
unlisted=""
if [ ! -e "$list" ] && [ -f "$prefix/$APP" ] &&
	grep -qsF "Remove an $NAME install made by install.sh." "$prefix/uninstall.sh"; then
	unlisted=1
fi

# Only what an earlier install put there may be replaced. Anything else under one of these names is
# somebody's own, and it would be lost now and deleted by the uninstall later.
declare -A ours=()
previous=()
if [ -f "$list" ]; then
	while IFS= read -r -d '' file; do
		ours["/$file"]=1
		previous+=("$file")
	done <"$list"
fi
if [ -z "$unlisted" ]; then
	for file in "${files[@]}"; do
		path="$prefix/$file"
		if [ ! -e "$path" ] && [ ! -L "$path" ]; then
			continue
		fi
		if [ -n "${ours["/$file"]:-}" ]; then
			continue
		fi
		# A folder both have is shared, not replaced.
		if [ -d "$path" ] && [ ! -L "$path" ] && [ -d "$here/$file" ] && [ ! -L "$here/$file" ]; then
			continue
		fi
		printf 'Nothing was installed, because %s already has something else named %q.\n' "$prefix" "$file" >&2
		echo "Give $NAME a folder of its own, such as ${prefix%/}/$APP." >&2
		exit 1
	done
fi

# Whether the link $1 leads nowhere, or into this prefix or another install, with its list or from before the list existed.
leads_to_install() {
	local dir
	[ -e "$1" ] || return 0
	real_path "$1" dir || return 1
	while [ "$dir" != "${dir%/*}" ]; do
		dir=${dir%/*}
		if [ "$dir" = "$real" ] || [ -f "$dir/.$APP-files" ] ||
			{ [ -f "$dir/$APP" ] && grep -qsF "Remove an $NAME install made by install.sh." "$dir/uninstall.sh"; }; then
			return 0
		fi
	done
	return 1
}

# The launcher is a link, so a file or folder under its name is somebody else's, and so is a link that leads elsewhere.
if { [ -L "$bindir/$APP" ] && ! leads_to_install "$bindir/$APP"; } || { [ -e "$bindir/$APP" ] && [ ! -L "$bindir/$APP" ]; }; then
	echo "$bindir/$APP is there already and is not a link to $NAME, so nothing was installed. Move it away first." >&2
	exit 1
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

# A link under this name would send the list somewhere else.
rm -f "$list.new"
{
	if [ -f "$list" ]; then
		while IFS= read -r -d '' file; do
			if [ -e "$prefix/$file" ] || [ -L "$prefix/$file" ]; then
				printf '%s\0' "$file"
			fi
		done <"$list"
	fi
	for file in "${files[@]}"; do
		# A folder that was already there is not the install's to remove.
		if [ -n "$unlisted" ] || [ ! -d "$prefix/$file" ] || [ -L "$prefix/$file" ]; then
			printf '%s\0' "$file"
		fi
	done
} | LC_ALL=C sort -zu >"$list.new"
mv -f "$list.new" "$list"

# tar rather than cp so symlinks and the executable bits survive. It copies the
# names collected above and no others. cd rather than -C, where tar can read a
# backslash in the folder's name as an escape.
# --no-same-owner: under sudo the files belong to root, not to the owner the archive records.
printf '%s\0' . "${files[@]/#/./}" |
	(cd "$here" && tar -cf - --null --no-recursion -T -) |
	(cd "$prefix" && tar -xf - --no-same-owner)
install -m755 "$here/uninstall.sh" "$prefix/uninstall.sh"

# What an earlier install put here and this tarball lacks goes once the new files are in, as a deb or rpm upgrade
# drops it. The list is sorted, so backwards every folder comes after what is in it; a folder that still holds
# something stays, and what cannot be removed stays listed for the uninstall.
declare -A shipped=()
for file in "${files[@]}"; do
	shipped["/$file"]=1
done
for ((i = ${#previous[@]} - 1; i >= 0; i--)); do
	file=${previous[i]}
	if [ -n "${shipped["/$file"]:-}" ]; then
		continue
	fi
	# The checks of uninstall.sh: nothing outside the prefix, nothing through a link.
	case "/$file/" in
	//* | */../* | */./*) continue ;;
	esac
	parent=$file
	linked=""
	while [ "$parent" != "${parent%/*}" ]; do
		parent=${parent%/*}
		if [ -L "$prefix/$parent" ]; then
			linked=1
		fi
	done
	path="$prefix/$file"
	if [ -n "$linked" ]; then
		continue
	elif [ -d "$path" ] && [ ! -L "$path" ]; then
		rmdir --ignore-fail-on-non-empty -- "$path" || true
	elif [ -e "$path" ] || [ -L "$path" ]; then
		rm -f -- "$path" || true
	fi
done
if [ "${#previous[@]}" != 0 ]; then
	rm -f "$list.new"
	while IFS= read -r -d '' file; do
		if [ -e "$prefix/$file" ] || [ -L "$prefix/$file" ]; then
			printf '%s\0' "$file"
		fi
	done <"$list" >"$list.new"
	mv -f "$list.new" "$list"
fi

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

# Written anew, not through a link that leads to another file.
rm -f "$sharedir/applications/$APP.desktop" "$sharedir/applications/$APP-url-handler.desktop"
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

# A path as one word for the shell, so the printed command can be pasted as it is.
word() {
	local quote="'\\''"
	case "$1" in
	*[!A-Za-z0-9_./-]*) printf "'%s'" "${1//\'/"$quote"}" ;;
	*) printf '%s' "$1" ;;
	esac
}

uninstall_cmd=$(word "$prefix/uninstall.sh")
if [ "$mode" = user ]; then
	uninstall_cmd="$uninstall_cmd --user"
fi
# uninstall.sh looks in the default folder unless it is told another.
if [ -n "$asked" ]; then
	uninstall_cmd="$uninstall_cmd --prefix $(word "$prefix")"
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
