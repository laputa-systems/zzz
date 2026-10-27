Prefix: ZZZ
Next: 5

### ZZZ-1 · P1 · A refused sleep still exits 0

- **Area:** Errors
- **Where:** `zzz.zig:42`, `zzz.zig:134`, `zzz.zig:152`
- **Problem:** `writeSysfs` returns on a failed `open` and ignores the `write` result. After that call, `main` always runs `/etc/zzz.d/resume`, writes `yawn.`, and returns. `main` is `void`, which is process status 0. The only status 1 path is `fatal`. The kernel handler for a write to `/sys/power/state` returns the error from `pm_suspend` or `hibernate`, `-EBUSY` when autosleep is active, or `-EINVAL`, and otherwise the byte count. Any of those failures looks like a successful sleep, and resume hooks still run. `-S` does not pre-check that `freeze` is present, so a rejected suspend-to-idle write has no other signal. No test covers the exit status.
- **Recommendation:** Treat a short or failed write to `/sys/power/disk` or `/sys/power/state` as failure. Skip resume hooks on that path, print a distinct stderr line, and exit 1. Keep the existing stderr text for the checks that already call `fatal`. Add one test that points the sysfs writes at a stand-in and expects a non-zero status when the write fails.
- **Fix with:** error-model
- **Effort:** S

### ZZZ-2 · P2 · Hibernate leaves `/sys/power/disk` changed

- **Area:** Data
- **Where:** `zzz.zig:143`
- **Problem:** For `-Z`, `-R`, and `-H`, and for an argv0 of `ZZZ`, `zzz` writes `platform`, `reboot`, or `suspend` to `/sys/power/disk` and never reads the previous value back. Kernel docs for `/sys/power/disk` say the selected option stays selected, in square brackets, and is what the next `disk` write to `/sys/power/state` does after the image is saved. A later hibernate in the same boot, including one from another tool, reboots, hybrid-suspends, or replaces an administrator's `shutdown` choice. The write is not restored on resume or on a failed `state` write. No test covers it.
- **Recommendation:** Read `/sys/power/disk`, parse the bracketed mode, write the requested mode, and write that saved word back when the `state` write returns, including when it fails. The file's read format is a list with the active word in brackets, so writing the raw buffer back is not the restore. Do this in the boot that resumed. A fresh boot after power-off already starts from the kernel default.
- **Fix with:** durable-state
- **Effort:** S

### ZZZ-3 · P2 · Setuid hook gate uses the real user id

- **Area:** Security
- **Where:** `zzz.zig:69`, `zzz.zig:114`
- **Problem:** `runHooks` skips a file unless `linux.access` with `X_OK` returns 0. `access(2)` uses the real user id, not the effective id. The comment above the `/sys/power/state` check states that, which is why that check uses `open` for write instead. With the installed mode 4755, a root-owned hook mode 0700 is executable by this process and is still skipped, with no error, and the sleep continues. A failed `exec` is also ignored, so a hook that did not start is invisible. No test covers hook selection.
- **Recommendation:** Decide execute permission with the effective credentials (`faccessat` with `AT_EACCESS`, or `open` and `fstat`). Keep the caller's environment out of the hook. Surface an `exec` failure on stderr. Add a directory fixture with one root-owned mode 0700 executable and one non-executable, and assert which one runs.
- **Fix with:** os-boundaries
- **Effort:** S

### ZZZ-4 · P3 · Hook names do not set run order

- **Area:** Operability
- **Where:** `zzz.zig:55`
- **Problem:** `runHooks` walks `getdents64` and runs each accepted file immediately. Nothing sorts the names. Two hooks such as `00-sync` and `10-wifi` run in directory order, which is not name order and can change after create or delete. A hook that must run before another cannot rely on its name. No test covers order.
- **Recommendation:** Collect the accepted names, sort them lexicographically, then run that order for both `/etc/zzz.d/suspend` and `/etc/zzz.d/resume`. Add a two-file fixture that fails if the names run out of order.
- **Fix with:** os-boundaries
- **Effort:** S
