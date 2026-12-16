#!/usr/bin/env bash
set -euo pipefail

: "${POLL_INTERVAL:?missing poll interval}"
: "${POLL_DURATION:?missing poll duration}"
: "${RUNNER_TEMP:?missing runner directory}"
: "${GITHUB_REPOSITORY:?missing shard repository}"

# Resolve policy on every sample so an edit on main takes effect during a long job.
discover() {
  local policy="$PWD/shard/track.json" platform device major ota commit
  git -C shard fetch --quiet --depth 1 origin main || return 1
  git -C shard checkout --quiet --detach FETCH_HEAD || return 1
  jq -e --arg id "${GITHUB_REPOSITORY##*/}" '
    .id == $id and (.ota_fallback // false | type == "boolean")' "$policy" > /dev/null || return 1
  platform=$(jq -er .appledb_platform "$policy") || return 1
  device=$(jq -er .device "$policy") || return 1
  major=$(jq -er .major_version "$policy") || return 1
  ota=$(jq -r '.ota_fallback // false' "$policy") || return 1
  APPLEDB_PLATFORM="$platform" DEVICE="$device" MAJOR_VERSION="$major" OTA_FALLBACK="$ota" \
    bash catalog/scripts/query-source-inventories.sh || return 1
  commit=$(cat "$RUNNER_TEMP/appledb-commit") || return 1
  local inventories=()
  mapfile -t inventories < "$RUNNER_TEMP/discovery-args" || return 1
  uv run --directory catalog --frozen --no-dev ipsw-diff-catalog discover \
    --policy "$policy" --manifests-dir "$PWD/shard/manifests" \
    --appledb-repo "$RUNNER_TEMP/ipsw-config/appledb" \
    --appledb-commit "$commit" "${inventories[@]}"
}

sample() {
  local decision build paused busy
  decision=$(discover) || return 1
  build=$(jq -er '
    if .status == "current" then ""
    elif .status == "candidate" then .edges[0].to.build | select(test("^[A-Za-z0-9]+$"))
    else error("invalid discovery decision") end' <<< "$decision") || return 1
  if [[ -z "$build" ]]; then
    dispatched=""
    return 0
  fi
  paused=$(gh issue list --repo "$GITHUB_REPOSITORY" --label generation-failed \
    --state open --json number --jq length) || return 1
  [[ "$paused" =~ ^[0-9]+$ ]] || return 1
  if ((paused)); then
    echo "::notice::Generation on hold for $build"
    dispatched=""
    return 0
  fi
  # An accepted dispatch can still fail before generation. Retry when the caller is idle.
  if [[ "$dispatched" == "$build" ]]; then
    busy=$(gh run list --repo "$GITHUB_REPOSITORY" --workflow discover.yml \
      --event workflow_dispatch --branch main --json databaseId,status |
      jq -er --arg self "$GITHUB_RUN_ID" '
        [.[] | select((.databaseId | tostring) != $self and .status != "completed")] |
        length') || return 1
    if ((busy)); then return 0; fi
  fi
  gh workflow run discover.yml --repo "$GITHUB_REPOSITORY" --ref main -f poll=false || return 1
  dispatched="$build"
  echo "::notice::Dispatched discovery for $build"
}

dispatched=""
healthy=false
end=$((SECONDS + POLL_DURATION))
while ((SECONDS < end)); do
  next=$((SECONDS + POLL_INTERVAL))
  if sample; then
    healthy=true
  else
    healthy=false
    echo "::warning::Firmware check failed for $GITHUB_REPOSITORY. Retrying next interval."
  fi
  if ((next > end)); then next=$end; fi
  delay=$((next - SECONDS))
  if ((delay > 0)); then sleep "$delay"; fi
done
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then echo 'finished=true' >> "$GITHUB_OUTPUT"; fi
if [[ "$healthy" != true ]]; then
  echo "::error::The last firmware check failed for $GITHUB_REPOSITORY"
  exit 1
fi
