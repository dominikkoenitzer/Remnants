#!/usr/bin/env bash
# The "Wait for CI" lookup in release.yml must find the push run of a commit
# that has since collected many timer runs. Runs against a stand-in gh.
#   bash build/release-ci-wait.test.sh
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# One push run five days ago, then 24 timer runs on the same commit, newest first as GitHub lists them.
{
	for i in $(seq 24 -1 1); do
		printf '{"databaseId":%d,"event":"schedule","createdAt":"2026-12-%02dT%02d:35:00Z"}\n' $((1000 + i)) $((10 + i / 4)) $(( (i % 4) * 6 ))
	done
	printf '{"databaseId":111,"event":"push","createdAt":"2026-12-10T00:00:00Z"}\n'
} | jq -s 'sort_by(.createdAt) | reverse' > "$tmp/runs.json"

# Stand-in gh: `run list` with --event, --limit, --json and --jq, applied the way the real one does.
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
set -euo pipefail
if [ -n "${GH_FAIL:-}" ] && [[ "$*" == *"--event $GH_FAIL "* ]]; then echo "HTTP 502" >&2; exit 1; fi
[ "$1 $2" = "run list" ] || { echo "stand-in gh: unexpected $*" >&2; exit 2; }
shift 2
event="" limit=20 fields="" filter="."
while [ $# -gt 0 ]; do
	case "$1" in
		--event) event=$2; shift 2 ;;
		--limit) limit=$2; shift 2 ;;
		--json) fields=$2; shift 2 ;;
		--jq) filter=$2; shift 2 ;;
		*) shift 2 ;;
	esac
done
jq -c --arg event "$event" --argjson limit "$limit" --arg fields "$fields" '
	[.[] | select($event == "" or .event == $event)][:$limit]
	| map(with_entries(select(.key as $k | $fields | split(",") | index($k))))' "$RUNS" | jq -r "$filter"
GH
chmod +x "$tmp/bin/gh"

line=$(grep -m1 -E '^[[:space:]]*run=\$\(' "$repo/.github/workflows/release.yml" | sed -E 's/^[[:space:]]+//')
[ -n "$line" ] || { echo "FAIL: no run= line in release.yml" >&2; exit 1; }

# The shell GitHub runs the step with: pipefail only under an explicit `shell: bash`.
step=$(awk '/- name: Wait for CI to pass/ { on = 1; next } on && /^        run:/ { exit } on { print }' "$repo/.github/workflows/release.yml")
if grep -qE '^        shell: bash[[:space:]]*$' <<< "$step"; then flags=(-eo pipefail); else flags=(-e); fi

lookup() { PATH="$tmp/bin:$PATH" RUNS="$tmp/runs.json" GITHUB_SHA=abc123 GH_FAIL=${1:-} bash "${flags[@]}" -c "$line"$'\nprintf %s "$run"' 2> /dev/null; }

run=$(lookup)
if [ "$run" != 111 ]; then
	echo "FAIL: expected the push run 111, got '${run}'" >&2
	exit 1
fi
echo "OK: the push run is found behind 24 timer runs"

for event in push workflow_dispatch; do
	if run=$(lookup "$event"); then
		echo "FAIL: the step went on with '${run}' after the lookup of $event runs failed" >&2
		exit 1
	fi
done
echo "OK: a failed lookup stops the step"
