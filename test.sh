#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
cleanup() {
  cd "$root"
  rm -f "$work"/{decision,hold,runs,fail,dispatches,output,fail-after-first} "$work/shard/track.json" \
    "$work/catalog/scripts/query-source-inventories.sh" "$work/bin"/{git,gh,uv} \
    "$work/runner"/{appledb-commit,discovery-args}
  rmdir "$work"/{bin,runner,shard,catalog/scripts,catalog} "$work"
}
trap cleanup EXIT
cd "$work"
mkdir -p shard catalog/scripts bin runner
cat > shard/track.json << 'JSON'
{"id":"ios-17","device":"iPad7,5","appledb_platform":"iPadOS","major_version":17}
JSON
cat > catalog/scripts/query-source-inventories.sh << 'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ "$APPLEDB_PLATFORM" == iPadOS && "$DEVICE" == iPad7,5 ]]
[[ "$MAJOR_VERSION" == 17 && "$OTA_FALLBACK" == false ]]
printf '%040d\n' 1 > "$RUNNER_TEMP/appledb-commit"
printf '%s\n' --ipsw-sources ipsw.json > "$RUNNER_TEMP/discovery-args"
MOCK
cat > bin/git << 'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == -C && "$2" == shard ]]
MOCK
cat > bin/uv << 'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ "$*" == *"ipsw-diff-catalog discover"* && "$*" == *"--ipsw-sources ipsw.json" ]]
cat decision
if [[ -e fail-after-first ]]; then
  echo '{"status":"unknown"}' > decision
fi
MOCK
cat > bin/gh << 'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
  "issue list") cat hold ;;
  "workflow run")
    [[ "$*" == "workflow run discover.yml --repo ipsw-diffs/ios-17 --ref main -f poll=false" ]]
    echo dispatched >> dispatches
    [[ ! -f fail ]]
    ;;
  "run list") cat runs ;;
  *) exit 2 ;;
esac
MOCK
chmod +x bin/*
poll() {
  env PATH="$work/bin:$PATH" GITHUB_OUTPUT="$work/output" RUNNER_TEMP="$work/runner" POLL_INTERVAL=1 POLL_DURATION="$1" \
    GITHUB_REPOSITORY=ipsw-diffs/ios-17 GITHUB_RUN_ID=42 bash "$root/poll.sh"
}
echo '{"status":"current"}' > decision
poll 1
echo '{"status":"candidate","edges":[{"to":{"build":"B2"}}]}' > decision
echo 1 > hold
poll 1
[[ ! -e dispatches ]]
echo 0 > hold
echo '[{"databaseId":42,"status":"in_progress"},{"databaseId":43,"status":"queued"}]' > runs
poll 3
[[ $(wc -l < dispatches) -eq 1 ]]
echo '[{"databaseId":42,"status":"in_progress"},{"databaseId":43,"status":"completed"}]' > runs
poll 2
[[ $(wc -l < dispatches) -eq 3 ]]
touch fail
if poll 2; then
  echo "Dispatch failure went unnoticed" >&2; exit 1
fi
[[ $(wc -l < dispatches) -eq 5 ]]
echo '{"status":"unknown"}' > decision
if poll 1; then
  echo "Invalid discovery result accepted" >&2; exit 1
fi
echo '{"status":"current"}' > decision
touch fail-after-first
: > output
if poll 3; then
  echo "An early success masked subsequent failures" >&2
  exit 1
fi
grep -Fx 'finished=true' output
pins=$(sed -nE 's|.*ipsw-diffs/catalog/.*@([a-f0-9]{40})$|\1|p' "$root/.github/workflows/diff.yml")
pin=$(awk '/^        ref: / {print $2}' "$root/action.yml")
[[ "$pin" =~ ^[0-9a-f]{40}$ && "$pins" == "$pin"$'\n'"$pin" ]]
echo "Passed firmware polling and catalog pin checks"
