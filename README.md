# zzz

`zzz` suspends or hibernates a Linux machine by writing `/sys/power`. Install it setuid root so a local user can sleep the machine without a root shell.

## Install

The `build` workflow in `.github/workflows/release.yml` is manual. It publishes a pre-release static binary for x86_64 and for aarch64, tagged `release-<git sha>`. Those binaries do not need Zig.

From a checkout, the `zig` compiler has to be on `PATH`. The workflows pin Zig 0.16.0. The Makefile does not pin a version.

```
make
make install
```

`make install` copies `zzz` to `$(DESTDIR)$(PREFIX)/bin/zzz` with mode 4755. `PREFIX` defaults to `/usr/local`. Run the install as root so the owner is root. A setuid bit on a binary you own runs as you, not as root.

## Usage

`zzz` takes the file name it was started as, then its flags, left to right. Flags can be clustered, as in `-nS`. There is no help flag. `-h` prints `bad arg` and exits 1.

`-n`, `-S`, `-z`, and `-Z` set the sleep. `-R` and `-H` set hibernate and the disk mode. `-Z` does not clear a disk mode already set by `-R` or `-H`, so `-RZ` still hibernates with `reboot`.

| Invocation | Action |
| --- | --- |
| `zzz`, or `-z` | Write `mem` to `/sys/power/state` (suspend to RAM). |
| `ZZZ`, or `-Z` | Write `platform` to `/sys/power/disk`, then `disk` to `/sys/power/state`. |
| `-S` | Write `freeze` to `/sys/power/state` (suspend to idle). |
| `-R` | Write `reboot` to `/sys/power/disk`, then `disk` to `/sys/power/state`. |
| `-H` | Write `suspend` to `/sys/power/disk`, then `disk` to `/sys/power/state` (hybrid). |
| `-n` | Do not write a sleep state. `nanosleep` for 5 seconds, once. |

`-z` is the default when the file name is not exactly `ZZZ`. Every hibernate path reads `/sys/power/disk`, writes the requested mode, and writes the previous bracketed mode back after the `/sys/power/state` write returns, including when that write fails. The file lists modes with the active one in square brackets, so the restored write is that word alone. A power-off does not return to this process; a fresh boot keeps the kernel default.

Before the hooks, `zzz` checks support and permission. `-n` still needs both the write check and the lock.

- Suspend exits 1 with `suspend not supported` when the bytes read from `/sys/power/state` do not contain `mem`. A missing file or a failed read is the same message.
- Hibernate exits 1 with `hibernate not supported` when those bytes do not contain `disk`. A missing file or a failed read is the same message.
- `-S` and `-n` do not read the state file.
- If `/sys/power/state` cannot be opened for write, `zzz` exits 1 with `sleep permission denied`.
- `zzz` takes an exclusive non-blocking lock on the `/sys/power` directory. If that lock is busy, it exits 1 with `another instance of zzz is running`. If the directory cannot be opened, it exits 1 with `cannot open /sys/power`.

Stdout is `Zzzz... ` before the hooks and the sleep, then `yawn.` after the resume hooks. A normal return exits 0.

A failed write to `/sys/power/disk` or `/sys/power/state` does not change that result. `zzz` still runs the resume hooks, prints `yawn.`, and exits 0.

## Hooks

`zzz` runs files in `/etc/zzz.d/suspend` before the sleep and in `/etc/zzz.d/resume` after it. If a directory cannot be opened, that hook set is skipped. That includes a missing directory. It is not an error.

- A name that starts with `.` is skipped.
- A directory entry that is not a regular file is skipped when the filesystem reports the type. An unknown type is still tried.
- The effective user, group, and supplementary groups must be allowed to execute it. `access(2)` is not used. With the installed mode 4755 the effective user is root, so a root-owned mode 0700 hook runs. A file with no execute bit does not.
- Order is `getdents` order, not name order.
- The hook is executed with an empty environment. Its only argument is its path. `ZZZ_MODE` is not set.
- The hook exit status is ignored. A failed `exec` is ignored.

Create these directories root-owned and writable only by root. Every hook runs as root.

## Messages

Stderr and exit 1 are `bad arg`, `suspend not supported`, `hibernate not supported`, `sleep permission denied`, `cannot open /sys/power`, and `another instance of zzz is running`.

This repository has no license file.
