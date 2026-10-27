Prefix: ZZZ
Next: 5

### ZZZ-1 · P1 · A refused sleep still exits 0

- **Area:** Errors
- **Where:** `zzz.zig:42`, `zzz.zig:218`, `zzz.zig:235`
- **Problem:** `writeSysfs` returns on a failed `open` and ignores the `write` result. After that call, `main` always runs `/etc/zzz.d/resume`, writes `yawn.`, and returns. `main` is `void`, which is process status 0. The only status 1 path is `fatal`. The kernel handler for a write to `/sys/power/state` returns the error from `pm_suspend` or `hibernate`, `-EBUSY` when autosleep is active, or `-EINVAL`, and otherwise the byte count. Any of those failures looks like a successful sleep, and resume hooks still run. `-S` does not pre-check that `freeze` is present, so a rejected suspend-to-idle write has no other signal. No test covers the exit status.
- **Recommendation:** Treat a short or failed write to `/sys/power/disk` or `/sys/power/state` as failure. Skip resume hooks on that path, print a distinct stderr line, and exit 1. Keep the existing stderr text for the checks that already call `fatal`. Add one test that points the sysfs writes at a stand-in and expects a non-zero status when the write fails.
- **Fix with:** error-model
- **Effort:** S

### ZZZ-4 · P3 · Hook names do not set run order

- **Area:** Operability
- **Where:** `zzz.zig:134`
- **Problem:** `runHooks` walks `getdents64` and runs each accepted file immediately. Nothing sorts the names. Two hooks such as `00-sync` and `10-wifi` run in directory order, which is not name order and can change after create or delete. A hook that must run before another cannot rely on its name. No test covers order.
- **Recommendation:** Collect the accepted names, sort them lexicographically, then run that order for both `/etc/zzz.d/suspend` and `/etc/zzz.d/resume`. Add a two-file fixture that fails if the names run out of order.
- **Fix with:** os-boundaries
- **Effort:** S
