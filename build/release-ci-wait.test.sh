#!/usr/bin/env bash
# The "Wait for CI" lookup in release.yml: it finds the newest push or manual CI run of a commit,
# and a query that fails or comes back cut off stops it. Runs against a stand-in gh.
#   bash build/release-ci-wait.test.sh
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Stand-in gh: `run list` with --event, --limit, --json and --jq, applied the way the real one does.
# $GH_FAIL names an event whose query answers 502; $GH_CUT one whose answer stops in the middle.
mkdir "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
set -euo pipefail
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
if [ "$event" = "${GH_FAIL:-}" ]; then
	echo "HTTP 502: Bad Gateway (https://api.github.com/repos/o/r/actions/workflows/ci.yml/runs)" >&2
	exit 1
fi
out=$(jq -c --arg event "$event" --argjson limit "$limit" --arg fields "$fields" '
	[.[] | select($event == "" or .event == $event)][:$limit]
	| map(with_entries(select(.key as $k | $fields | split(",") | index($k))))' "$RUNS" | jq -r "$filter")
if [ "$event" = "${GH_CUT:-}" ]; then
	printf '%s' "${out:0:$((${#out} / 2))}"
	exit 0
fi
printf '%s\n' "$out"
GH
chmod +x "$tmp/bin/gh"

# The lookup as the step runs it, from its run= line up to the wait, under the step's shell, bash -e.
lookup=$(sed -n '/^[[:space:]]*run=\$(/,/echo "Waiting for CI run/p' "$repo/.github/workflows/release.yml" |
	sed -E 's/^[[:space:]]+//' | sed '$d')
[ -n "$lookup" ] || { echo "FAIL: no run= line in release.yml" >&2; exit 1; }

failed=0
# The run the lookup settles on for the runs in $1, or "stop" when the step stops; extra arguments go into the environment.
found() {
	local runs=$1 out status=0
	shift
	out=$(env "$@" PATH="$tmp/bin:$PATH" RUNS="$runs" GITHUB_SHA=abc123 bash -e -c "$lookup"'
printf %s "$run"' 2> "$tmp/err") || status=$?
	printf '%s\n' "$out" > "$tmp/out"
	if [ "$status" != 0 ]; then echo stop; else echo "$out"; fi
}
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

# One push run five days ago, then 24 timer runs on the same commit, newest first as GitHub lists them.
{
	for i in $(seq 24 -1 1); do
		printf '{"databaseId":%d,"event":"schedule","conclusion":"success","createdAt":"2026-12-%02dT%02d:35:00Z"}\n' $((1000 + i)) $((10 + i / 4)) $(( (i % 4) * 6 ))
	done
	printf '{"databaseId":111,"event":"push","conclusion":"success","createdAt":"2026-12-10T00:00:00Z"}\n'
} | jq -s 'sort_by(.createdAt) | reverse' > "$tmp/timers.json"
check "the push run is found behind 24 timer runs" "$(found "$tmp/timers.json")" 111

# A green push run, and a manual run after it that went red.
jq -n '[
	{databaseId: 222, event: "workflow_dispatch", conclusion: "failure", createdAt: "2026-12-12T00:00:00Z"},
	{databaseId: 111, event: "push", conclusion: "success", createdAt: "2026-12-10T00:00:00Z"}
]' > "$tmp/both.json"
check "both there, the newer one, red, is taken" "$(found "$tmp/both.json")" 222
check "a failed query for the newer red run stops, the green one is not taken" \
	"$(found "$tmp/both.json" GH_FAIL=workflow_dispatch) $(grep -c 'HTTP 502' "$tmp/err")" "stop 1"
check "a failed first query stops" "$(found "$tmp/both.json" GH_FAIL=push) $(grep -c 'HTTP 502' "$tmp/err")" "stop 1"
check "an answer cut off in the middle stops" "$(found "$tmp/both.json" GH_CUT=push)" stop
check "an answer cut off in the middle of the last query stops" "$(found "$tmp/both.json" GH_CUT=workflow_dispatch)" stop

echo '[]' > "$tmp/none.json"
check "no run for either event stops and says CI never ran" \
	"$(found "$tmp/none.json") $(grep -c '::error::CI never ran on abc123' "$tmp/out")" "stop 1"

exit "$failed"
