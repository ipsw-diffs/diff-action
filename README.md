# ipsw-diffs/diff-action

One reusable GitHub Actions workflow coordinates firmware checks for the ipsw-diffs shards.
The shard owns its schedule, `track.json`, reports, manifests and payload tags.
[Catalog](https://github.com/ipsw-diffs/catalog) owns release selection, input verification,
diff generation, pull request publication, the central index and social posting.

## Use in a shard

Use the [catalog caller template][template] to create `.github/workflows/discover.yml` with
a full published commit SHA. The filename and boolean `poll` input are part of the contract.
From a clean catalog checkout with this repository beside it, run the following in zsh or Fish.

```sh
bash scripts/prepare-shard.sh /path/to/ios-27
```

The caller grants the maximum permissions the nested jobs need. Each job narrows them.
Pull requests only run read-only discovery. Dispatch from main without checking **poll**
for one immediate discovery and possible generation. Enable **poll** to start the monitor.
The existing hourly schedule can restart a stopped monitor. No local service is needed.

## Runtime

- The reusable workflow calls the root composite action at its own revision using
  [GitHub's self-repository reference][self].
- The monitor reads main every five minutes, including the device and release policy.
  It uses the pinned catalog CLI, AppleDB and the track's configured OTA sources.
  A candidate dispatches a separate check on main so generation uses a fresh checkout.
- A generation hold suppresses dispatch. The check job also reads the hold before generation.
  A still-active check suppresses repeated dispatches. A completed check that leaves the
  same build outstanding can be retried. Catalog validates any existing branch and tag.
- After 5 hours 30 minutes the monitor starts its successor even if the final sample
  failed. A failed final sample marks the run failed. Monitor and discovery
  use different concurrency groups. Failed setup and cancellation do not start a new worker.
  Each enabled shard occupies approximately one GitHub-hosted Linux runner continuously.
- The catalog workflow selects Linux for IPSW inputs or macOS for supported full OTAs.
  Publication and social posting run in the catalog repository on their own schedules.

## Maintenance

Update the catalog revision in `action.yml` and both nested calls in
`.github/workflows/diff.yml` together. Run `bash test.sh` with Bash 5 and jq.
The tests use simulated Git, GitHub and firmware inventories. Then publish this
repository and refresh the single pin in each caller. Existing callers remain pinned
until updated. Keep the catalog publication monitor separate from shard generation.

[template]: https://github.com/ipsw-diffs/catalog/blob/main/automation/discover.yml.in
[self]: https://github.blog/changelog/2026-07-30-reference-same-repository-actions-with-self-repository-syntax/
