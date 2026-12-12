# Roadmap

This is the single plan for this repository: all current and future work, and the handoff for resuming it. Campaigns are sections below, and their items interleave in **Sequence**. "Resume the roadmap" means continue from **Status**.

## Status

No active campaign. Open backlog: the 2026-10-27 review on parked branch `docs/ultrareview` (`fc5ad85`, not rebased onto master).

- Hook selection still uses `access()`, which checks the real user id, so the setuid binary skips a root-owned mode 0700 hook without an error. The branch decides with effective credentials and reports a failed `exec`.
- A refused sleep still exits 0: `writeSysfs` ignores failed writes to `/sys/power/state` and `/sys/power/disk`, and resume hooks still run. The branch files this as ZZZ-1 without a fix.
- The branch restores `/sys/power/disk` after a one-shot hibernate. Master's help now says the selected disk mode stays in effect, so this needs an owner decision before it lands.
