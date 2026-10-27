# zzz

Linux setuid program that writes `/sys/power` to suspend or hibernate. Usage, hooks, and exit text are in README.md.

## Commands

- `make` builds `zzz`. Defaults are `TARGET=x86_64-linux-musl`, `CPU=baseline`, and `-OReleaseSmall -fstrip -fno-unwind-tables`.
- `make install` installs `$(DESTDIR)$(PREFIX)/bin/zzz` mode 4755. `PREFIX` defaults to `/usr/local`.
- `make clean` deletes the `zzz` binary.
- CI (`.github/workflows/ci.yml`) runs `make TARGET=x86_64-linux-musl CPU=x86_64_v3` after downloading Zig 0.16.0.
- Release (`.github/workflows/release.yml`) runs only on `workflow_dispatch`. It builds `x86_64-linux-musl` with `x86_64_v3` and `aarch64-linux-musl` with `cortex_a53`, then publishes a pre-release tagged `release-<git sha>`.
- There is no `make` test target. `zig test zzz.zig` runs the disk-mode restore and hook-gate tests. Those tests do not write `/sys/power`.

## Invariants

- The sleep write is `/sys/power/state` (`freeze`, `mem`, or `disk`). Hibernate writes `/sys/power/disk` (`platform`, `reboot`, or `suspend`) first, then writes the previous bracketed mode back after that state write returns, including when the write fails.
- Hold the exclusive non-blocking flock on the `/sys/power` directory across both hook runs and the sleep write.
- Do not pass the caller's environment to a hook, and do not execute a path taken from an argument. Hook directories are `/etc/zzz.d/suspend` and `/etc/zzz.d/resume`.
- Do not use `access(2)` to decide what this setuid process may do. It checks the real user id. The `/sys/power/state` permission check opens that file for write. Hook selection uses the file mode with the effective user, group, and supplementary groups.
