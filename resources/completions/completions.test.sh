#!/usr/bin/env bash
# Tests the bash completion as the packages render it, with stand-ins for bash-completion: bash resources/completions/completions.test.sh
set -euo pipefail
export LC_ALL=C

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

sed 's|@@APPNAME@@|remnants|g' "$here/bash/code" > "$work/remnants"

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

# What the function offers for a word: $1 the word before it, $2 the word itself.
offer() {
	bash --norc --noprofile -c '
		_init_completion() { cur=$CUR; prev=$PREV; words=(remnants "$PREV" "$CUR"); cword=2; split=false; }
		_expand() { return 0; }
		_filedir() { COMPREPLY=(FILES); }
		compopt() { :; }
		source "$1"
		_remnants
		printf "%s " "${COMPREPLY[@]}"
	' _ "$work/remnants" | sed 's/ $//'
}

check "a log level is completed from what is typed" "$(CUR=tr PREV=--log offer)" "trace"
check "every log level is offered for an empty word" "$(CUR= PREV=--log offer)" "critical error warn info debug trace off"
check "a locale is completed from what is typed" "$(CUR=zh- PREV=--locale offer)" "zh-CN zh-TW"
check "a value that matches no locale offers none" "$(CUR=xx PREV=--locale offer)" ""
check "an option is completed from what is typed" "$(CUR=--ver PREV=remnants offer)" "--version --verbose"

exit $failed
