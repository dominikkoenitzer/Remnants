#!/usr/bin/env bash
# The "Write release notes and checksums" step in release.yml must stop when gh
# fails, never upload an empty or shortened SHA256SUMS. Runs against a stand-in gh.
#   bash build/release-checksums.test.sh
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
workflow="$repo/.github/workflows/release.yml"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The step's script, and the shell GitHub runs it with: pipefail only under an explicit `shell: bash`.
step=$(tr -d '\r' < "$workflow" | awk '/- name: Write release notes and checksums/ { on = 1 } on && /^      - name: / && !/checksums/ { exit } on { print }')
printf '%s\n' "$step" | awk '/^        run: \|/ { on = 1; next } on && /^        [a-z]/ { exit } on { sub(/^          /, ""); print }' > "$tmp/step.sh"
[ -s "$tmp/step.sh" ] || { echo "FAIL: step not found in release.yml" >&2; exit 1; }
if printf '%s\n' "$step" | grep -qE '^        shell: bash[[:space:]]*$'; then flags=(-eo pipefail); else flags=(-e); fi

mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "gh $*" >> "$GH_LOG"
case "$1 $2" in
	"release view") [ "$GH_VIEW" = fail ] && { echo "HTTP 502" >&2; exit 1; }; printf '%s\n' a.zip b.zip SHA256SUMS ;;
	"release download") echo "HTTP 502" >&2; exit 1 ;;
	"release upload") cp SHA256SUMS "$GH_LOG.uploaded" ;;
esac
GH
chmod +x "$tmp/bin/gh"

run_case() {
	local name=$1 view=$2 work="$tmp/$1"
	mkdir -p "$work/dist" "$work/build"
	echo a > "$work/dist/a.zip"
	printf 'echo notes\n' > "$work/build/release-notes.sh"
	local status=0
	(cd "$work" && PATH="$tmp/bin:$PATH" GH_LOG="$work/gh.log" GH_VIEW=$view VERSION=1.0.0 bash "${flags[@]}" "$tmp/step.sh" > "$work/out" 2>&1) || status=$?
	if [ "$status" -eq 0 ] || [ -e "$work/gh.log.uploaded" ]; then
		echo "FAIL ($name): the step went on after gh failed, exit $status, uploaded: $(cat "$work/gh.log.uploaded" 2>/dev/null | wc -l) lines" >&2
		return 1
	fi
	echo "OK ($name): the step stopped, nothing uploaded"
}

fail=0
run_case "release view fails" fail || fail=1
run_case "SHA256SUMS download fails" ok || fail=1
exit "$fail"
