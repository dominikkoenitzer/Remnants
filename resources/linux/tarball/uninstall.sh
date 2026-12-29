#!/usr/bin/env bash
#
# Remove an @@NAME_LONG@@ install made by install.sh.
#
#   sudo /opt/@@APPNAME@@/uninstall.sh          system-wide install
#   ~/.local/lib/@@APPNAME@@/uninstall.sh --user
#
# Your settings and profiles live in ~/.config/@@NAME_SHORT@@, your extensions in
# ~/.@@APPNAME@@. Both are left alone; delete them too if you want a clean slate.
set -euo pipefail

APP="@@APPNAME@@"
NAME="@@NAME_LONG@@"
ICON="@@ICON@@"

usage() {
	cat <<EOF
Uninstall $NAME.

  --user            remove a ~/.local install
  --system          remove a system-wide install (default; needs root)
  --prefix DIR      the directory the application was installed into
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
		echo "Removing a system-wide install needs root; re-run it with sudo." >&2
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
	echo "Could not work out the real path of $prefix, so nothing was removed." >&2
	exit 1
fi
if is_shared "$real"; then
	echo "$real is a folder other programs share, or holds one, so nothing was removed." >&2
	echo "Name the folder $NAME itself was installed into." >&2
	exit 1
fi
# The default keeps its spelling unless it is a symlink itself.
if [ -n "$asked" ] || [ -L "$prefix" ]; then
	prefix=$real
fi

if [ -z "$asked" ] && [ ! -e "$prefix" ]; then
	echo "$NAME is not installed in $prefix, so there is nothing to remove."
	exit 0
fi

# install.sh wrote down what it put under the prefix; nothing else is deleted.
list="$prefix/.$APP-files"
entries=()
if [ -f "$list" ]; then
	while IFS= read -r -d '' entry; do
		entries+=("$entry")
	done <"$list"
fi
if [ "${#entries[@]}" = 0 ]; then
	echo "Nothing was removed, because $prefix has no list of what the install put there; if an older version of $NAME is in it, install the current version into the same folder first and then uninstall." >&2
	exit 1
fi

# Every entry is checked before the first one is deleted.
refuse() {
	printf 'Nothing was removed, because the list in %s names a path outside the install: %q\n' "$prefix" "$1" >&2
	exit 1
}
for entry in "${entries[@]}"; do
	case "/$entry/" in
	//* | */../* | */./*) refuse "$entry" ;;
	esac
	parent=$entry
	while [ "$parent" != "${parent%/*}" ]; do
		parent=${parent%/*}
		if [ -L "$prefix/$parent" ]; then
			refuse "$entry"
		fi
	done
done

echo "Removing $NAME from $prefix"

# Only unlink the symlink if it still points into this install, so a second
# install elsewhere is not disturbed.
real_path "$bindir/$APP" launcher
real_path "$prefix/bin/$APP" target
if [ -L "$bindir/$APP" ] && [ "$launcher" = "$target" ]; then
	rm -f "$bindir/$APP"
fi

# The real path of the program the menu entry $1 starts goes into the variable $2.
# It undoes the quoting of install.sh; an entry written any other way fails.
started_by() {
	local text path=""
	[ -f "$1" ] || return 1
	text=$(cat -- "$1" 2>/dev/null) || return 1
	text=$'\n'$text
	case "$text" in
	*$'\nExec="/'*) text=${text#*$'\nExec="'} ;;
	*) return 1 ;;
	esac
	text=${text//'\\'/'\'}
	while [ -n "$text" ]; do
		case "$text" in
		\"*)
			real_path "${path//%%/%}" "$2"
			return 0
			;;
		\\?*) text=${text:1} ;;
		esac
		path+=${text:0:1}
		text=${text:1}
	done
	return 1
}

# The same for the menu entries.
real_path "$prefix/$APP" target
menu=()
for entry in "$sharedir/applications/$APP.desktop" "$sharedir/applications/$APP-url-handler.desktop"; do
	if started_by "$entry" started && [ "$started" = "$target" ]; then
		rm -f "$entry"
	elif [ -e "$entry" ] || [ -L "$entry" ]; then
		menu+=("$entry")
	fi
done
# These name no install, and an entry that stays still needs them.
if [ "${#menu[@]}" = 0 ]; then
	rm -f \
		"$sharedir/icons/hicolor/512x512/apps/$ICON.png" \
		"$sharedir/metainfo/$APP.appdata.xml" \
		"$sharedir/mime/packages/$APP-workspace.xml"
	# Only a system-wide install writes the shell completions.
	if [ "$mode" = system ]; then
		rm -f "$sharedir/bash-completion/completions/$APP" "$sharedir/zsh/site-functions/_$APP"
	fi
fi

# The list is sorted, so backwards every folder comes after what is in it.
files=()
dirs=()
for ((i = ${#entries[@]} - 1; i >= 0; i--)); do
	path="$prefix/${entries[i]}"
	if [ -d "$path" ] && [ ! -L "$path" ]; then
		dirs+=("$path")
	elif [ -e "$path" ] || [ -L "$path" ]; then
		files+=("$path")
	fi
done
if [ "${#files[@]}" != 0 ]; then
	printf '%s\0' "${files[@]}" | xargs -0 rm -f --
fi
if [ "${#dirs[@]}" != 0 ]; then
	printf '%s\0' "${dirs[@]}" | xargs -0 rmdir --ignore-fail-on-non-empty --
fi
# The list goes last, so an uninstall that was cut off can be run again.
rm -f "$list" "$list.new"

stayed=()
while IFS= read -r -d '' path; do
	stayed+=("$path")
done < <(find "$prefix" -mindepth 1 \( ! -type d -o -empty \) -print0)
if [ "${#stayed[@]}" = 0 ]; then
	rmdir "$prefix"
else
	echo "Left in $prefix, because the install did not put them there: ${#stayed[@]}"
	printf '  %q\n' "${stayed[@]:0:10}"
	if [ "${#stayed[@]}" -gt 10 ]; then
		echo "  and $((${#stayed[@]} - 10)) more"
	fi
fi

if [ "${#menu[@]}" != 0 ]; then
	echo "Menu entries left, because they do not start the $NAME in $prefix: ${#menu[@]}"
	printf '  %q\n' "${menu[@]}"
fi

command -v update-desktop-database >/dev/null && update-desktop-database -q "$sharedir/applications" || true
command -v update-mime-database >/dev/null && [ -d "$sharedir/mime/packages" ] && update-mime-database "$sharedir/mime" || true
command -v gtk-update-icon-cache >/dev/null && [ -d "$sharedir/icons/hicolor" ] && gtk-update-icon-cache -qtf "$sharedir/icons/hicolor" || true

echo "$NAME removed. Your settings in ~/.config/@@NAME_SHORT@@ and your extensions in ~/.$APP were kept."
