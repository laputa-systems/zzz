const std = @import("std");
const linux = std.os.linux;

const Mode = enum {
    noop,
    standby,
    @"suspend",
    hibernate,
};

const HibernateMode = enum {
    platform,
    reboot,
    suspend_hybrid,
};

const sys_power = "/sys/power";

fn fatal(msg: []const u8) noreturn {
    _ = linux.write(2, msg.ptr, msg.len);
    linux.exit(1);
}

fn prognam(arg0: []const u8) []const u8 {
    return if (std.mem.lastIndexOfScalar(u8, arg0, '/')) |i|
        arg0[i + 1 ..]
    else
        arg0;
}

fn stateSupports(needle: []const u8) bool {
    const fd = linux.open(sys_power ++ "/state", .{}, 0);
    if (fd >= ~@as(usize, 4095)) return false;
    defer _ = linux.close(@intCast(fd));

    var buf: [256]u8 = undefined;
    const n = linux.read(@intCast(fd), &buf, buf.len);
    if (n >= ~@as(usize, 4095)) return false;
    return std.mem.indexOf(u8, buf[0..n], needle) != null;
}

fn writeSysfs(path: [*:0]const u8, value: []const u8) void {
    const fd = linux.open(path, .{ .ACCMODE = .WRONLY }, 0);
    if (fd >= ~@as(usize, 4095)) return;
    defer _ = linux.close(@intCast(fd));
    _ = linux.write(@intCast(fd), value.ptr, value.len);
}

fn readSysfs(path: [*:0]const u8, buf: []u8) ?[]const u8 {
    const fd = linux.open(path, .{}, 0);
    if (fd >= ~@as(usize, 4095)) return null;
    defer _ = linux.close(@intCast(fd));
    const n = linux.read(@intCast(fd), buf.ptr, buf.len);
    if (n >= ~@as(usize, 4095) or n > buf.len) return null;
    return buf[0..n];
}

const Creds = struct {
    euid: u32,
    egid: u32,
    groups: []const u32,
};

fn activeDiskMode(contents: []const u8, out: []u8) ?[]const u8 {
    const open = std.mem.indexOfScalar(u8, contents, '[') orelse return null;
    const close = std.mem.indexOfScalarPos(u8, contents, open + 1, ']') orelse return null;
    const word = contents[open + 1 .. close];
    if (word.len == 0 or word.len > out.len) return null;
    if (std.mem.indexOfAny(u8, word, " \t\r\n") != null) return null;
    @memcpy(out[0..word.len], word);
    return out[0..word.len];
}

fn hibernateDisk(io: anytype, requested: []const u8) void {
    var read_buf: [256]u8 = undefined;
    var saved_buf: [64]u8 = undefined;
    const saved: ?[]const u8 = if (io.readDisk(&read_buf)) |got|
        activeDiskMode(got, &saved_buf)
    else
        null;
    io.writeDisk(requested);
    io.writeState("disk");
    if (saved) |word| io.writeDisk(word);
}

const LinuxPower = struct {
    fn readDisk(_: @This(), buf: []u8) ?[]const u8 {
        return readSysfs(sys_power ++ "/disk", buf);
    }

    fn writeDisk(_: @This(), value: []const u8) void {
        writeSysfs(sys_power ++ "/disk", value);
    }

    fn writeState(_: @This(), value: []const u8) void {
        writeSysfs(sys_power ++ "/state", value);
    }
};

fn gidMatches(gid: u32, creds: Creds) bool {
    if (creds.egid == gid) return true;
    for (creds.groups) |g| if (g == gid) return true;
    return false;
}

fn hookIsRunnable(mode: u32, uid: u32, gid: u32, creds: Creds) bool {
    const perms = mode & 0o777;
    if (perms & 0o111 == 0) return false;
    if (creds.euid == 0) return true;
    if (creds.euid == uid) return perms & 0o100 != 0;
    if (perms & 0o010 != 0 and gidMatches(gid, creds)) return true;
    return perms & 0o001 != 0;
}

fn readGroups(buf: []u32) []const u32 {
    const n = linux.getgroups(buf.len, @ptrCast(buf.ptr));
    if (n >= ~@as(usize, 4095) or n > buf.len) return buf[0..0];
    return buf[0..n];
}

fn runHooks(dirpath: [*:0]const u8) void {
    const dirfd = linux.open(dirpath, .{ .DIRECTORY = true }, 0);
    if (dirfd >= ~@as(usize, 4095)) return;
    defer _ = linux.close(@intCast(dirfd));

    var group_buf: [64]u32 = undefined;
    const creds: Creds = .{
        .euid = linux.geteuid(),
        .egid = linux.getegid(),
        .groups = readGroups(&group_buf),
    };

    var buf: [4096]u8 align(@alignOf(linux.dirent64)) = undefined;
    while (true) {
        const n = linux.getdents64(@intCast(dirfd), &buf, buf.len);
        if (n >= ~@as(usize, 4095) or n == 0) break;
        var pos: usize = 0;
        while (pos < n) {
            const d: *linux.dirent64 = @ptrCast(@alignCast(&buf[pos]));
            pos += d.reclen;
            const name = std.mem.sliceTo(@as([*:0]u8, @ptrCast(&d.name)), 0);
            if (name[0] == '.') continue;
            if (d.type != linux.DT.REG and d.type != linux.DT.UNKNOWN) continue;

            var stx: linux.Statx = std.mem.zeroes(linux.Statx);
            const want: u32 = @bitCast(linux.STATX{ .MODE = true, .UID = true, .GID = true });
            const rc = linux.statx(@intCast(dirfd), name.ptr, 0, @bitCast(want), &stx);
            if (rc >= ~@as(usize, 4095)) continue;
            if ((@as(u32, @bitCast(stx.mask)) & want) != want) continue;
            if (!hookIsRunnable(stx.mode, stx.uid, stx.gid, creds)) continue;

            var path_buf: [512]u8 = undefined;
            const path = std.fmt.bufPrintZ(&path_buf, "{s}/{s}", .{ dirpath, name }) catch continue;

            const pid = linux.fork();
            if (pid == 0) {
                _ = linux.execve(path, @ptrCast(&[_:null]?[*:0]u8{ @ptrCast(path.ptr), null }), @ptrCast(&[_:null]?[*:0]u8{null}));
                linux.exit(1);
            }
            if (pid != ~@as(usize, 0)) {
                var status: u32 = 0;
                _ = linux.wait4(@intCast(pid), &status, 0, null);
            }
        }
    }
}

pub fn main(init: std.process.Init.Minimal) void {
    var args_iter = std.process.Args.iterate(init.args);

    const arg0 = args_iter.next() orelse "zzz";
    const name = prognam(arg0);

    var mode: Mode = if (std.mem.eql(u8, name, "ZZZ")) .hibernate else .@"suspend";
    var hiber_mode: HibernateMode = .platform;

    while (args_iter.next()) |arg| {
        if (arg.len < 2 or arg[0] != '-') fatal("bad arg\n");
        for (arg[1..]) |c| {
            switch (c) {
                'n' => mode = .noop,
                'S' => mode = .standby,
                'z' => mode = .@"suspend",
                'Z' => mode = .hibernate,
                'R' => { mode = .hibernate; hiber_mode = .reboot; },
                'H' => { mode = .hibernate; hiber_mode = .suspend_hybrid; },
                else => fatal("bad arg\n"),
            }
        }
    }

    switch (mode) {
        .@"suspend" => if (!stateSupports("mem")) fatal("suspend not supported\n"),
        .hibernate => if (!stateSupports("disk")) fatal("hibernate not supported\n"),
        else => {},
    }

    // Use open() rather than access() — access() checks real UID, so it
    // rejects setuid-root binaries even though the actual writes would
    // succeed. open(WRONLY) tests the effective UID instead.
    const checkfd = linux.open(sys_power ++ "/state", .{ .ACCMODE = .WRONLY }, 0);
    if (checkfd >= ~@as(usize, 4095))
        fatal("sleep permission denied\n");
    _ = linux.close(@intCast(checkfd));

    const lockfd = linux.open(sys_power, .{}, 0);
    if (lockfd >= ~@as(usize, 4095)) fatal("cannot open /sys/power\n");
    defer _ = linux.close(@intCast(lockfd));

    if (linux.flock(@intCast(lockfd), 2 | 4) != 0)
        fatal("another instance of zzz is running\n");
    defer _ = linux.flock(@intCast(lockfd), 8);

    _ = linux.write(1, "Zzzz... ", 8);

    runHooks("/etc/zzz.d/suspend");

    switch (mode) {
        .standby => writeSysfs(sys_power ++ "/state", "freeze"),
        .@"suspend" => writeSysfs(sys_power ++ "/state", "mem"),
        .hibernate => {
            const disk_mode: []const u8 = switch (hiber_mode) {
                .platform => "platform",
                .reboot => "reboot",
                .suspend_hybrid => "suspend",
            };
            hibernateDisk(LinuxPower{}, disk_mode);
        },
        .noop => {
            var ts: linux.timespec = .{ .sec = 5, .nsec = 0 };
            _ = linux.nanosleep(&ts, null);
        },
    }

    runHooks("/etc/zzz.d/resume");

    _ = linux.write(1, "yawn.\n", 6);
}

const disk_listing = "platform [shutdown] reboot suspend\n";

test "active disk mode is the bracketed word" {
    var out: [64]u8 = undefined;
    const word = activeDiskMode(disk_listing, &out) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("shutdown", word);
    try std.testing.expect(activeDiskMode("platform shutdown reboot\n", &out) == null);
}

test "one-shot hibernate restores the bracketed disk mode" {
    const io = std.testing.io;
    const samples = [_]struct { requested: []const u8, fail_state: bool }{
        .{ .requested = "reboot", .fail_state = true },
        .{ .requested = "suspend", .fail_state = false },
        .{ .requested = "platform", .fail_state = true },
    };
    for (samples) |sample| {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.writeFile(io, .{ .sub_path = "disk", .data = disk_listing });
        try tmp.dir.writeFile(io, .{ .sub_path = "state", .data = "mem" });

        const files = DiskFiles{ .dir = tmp.dir, .fail_state = sample.fail_state };
        hibernateDisk(&files, sample.requested);

        var got: [128]u8 = undefined;
        const disk = try tmp.dir.openFile(io, "disk", .{});
        defer disk.close(io);
        const n = try disk.readPositionalAll(io, &got, 0);
        try std.testing.expectEqualStrings("shutdown", got[0..n]);

        var sbuf: [16]u8 = undefined;
        const state = try tmp.dir.openFile(io, "state", .{});
        defer state.close(io);
        const sn = try state.readPositionalAll(io, &sbuf, 0);
        const want_state = if (sample.fail_state) "mem" else "disk";
        try std.testing.expectEqualStrings(want_state, sbuf[0..sn]);
    }
}

test "hibernate does not write the raw disk file back" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "disk", .data = "reboot\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "state", .data = "mem" });
    const files = DiskFiles{ .dir = tmp.dir, .fail_state = true };
    hibernateDisk(&files, "platform");

    var got: [128]u8 = undefined;
    const disk = try tmp.dir.openFile(io, "disk", .{});
    defer disk.close(io);
    const n = try disk.readPositionalAll(io, &got, 0);
    try std.testing.expectEqualStrings("platform", got[0..n]);
}

const DiskFiles = struct {
    dir: std.Io.Dir,
    fail_state: bool,

    fn readDisk(self: @This(), buf: []u8) ?[]const u8 {
        const file = self.dir.openFile(std.testing.io, "disk", .{}) catch return null;
        defer file.close(std.testing.io);
        const n = file.readPositionalAll(std.testing.io, buf, 0) catch return null;
        return buf[0..n];
    }

    fn writeDisk(self: @This(), value: []const u8) void {
        self.dir.writeFile(std.testing.io, .{ .sub_path = "disk", .data = value }) catch unreachable;
    }

    fn writeState(self: @This(), value: []const u8) void {
        if (self.fail_state) return;
        self.dir.writeFile(std.testing.io, .{ .sub_path = "state", .data = value }) catch unreachable;
    }
};

test "effective root runs a root-owned 0700 hook and skips a non-executable" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    var root_only = try tmp.dir.createFile(io, "root-only", .{});
    try root_only.setPermissions(io, @enumFromInt(0o700));
    root_only.close(io);
    var plain = try tmp.dir.createFile(io, "plain", .{});
    try plain.setPermissions(io, @enumFromInt(0o644));
    plain.close(io);

    const root_mode: u32 = (try tmp.dir.statFile(io, "root-only", .{})).permissions.toMode();
    const plain_mode: u32 = (try tmp.dir.statFile(io, "plain", .{})).permissions.toMode();
    try std.testing.expectEqual(@as(u32, 0o700), root_mode & 0o777);
    try std.testing.expectEqual(@as(u32, 0o644), plain_mode & 0o777);

    const setuid_root: Creds = .{ .euid = 0, .egid = 0, .groups = &.{} };
    try std.testing.expect(hookIsRunnable(root_mode, 0, 0, setuid_root));
    try std.testing.expect(!hookIsRunnable(plain_mode, 0, 0, setuid_root));
}

test "hook gate follows the effective user and group" {
    const grouped: Creds = .{ .euid = 1000, .egid = 1000, .groups = &.{20} };
    try std.testing.expect(hookIsRunnable(0o750, 0, 20, grouped));
    try std.testing.expect(!hookIsRunnable(0o700, 0, 0, grouped));
    const owner: Creds = .{ .euid = 1000, .egid = 1000, .groups = &.{} };
    try std.testing.expect(!hookIsRunnable(0o077, 1000, 1000, owner));
    const root: Creds = .{ .euid = 0, .egid = 0, .groups = &.{} };
    try std.testing.expect(hookIsRunnable(0o077, 1000, 1000, root));
    try std.testing.expect(!hookIsRunnable(0o644, 0, 0, root));
}
