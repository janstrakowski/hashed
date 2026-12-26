const std = @import("std");

pub const SandboxError = error{
    SandboxEscape,
    CapabilityDenied,
    NotInGitRepo,
    OutOfMemory,
};

pub const CapabilityPolicy = union(enum) {
    /// Path Mode: unrestricted host filesystem and ambient capabilities.
    path_mode,
    /// Project Mode: confined strictly to `git_root` mapped as virtual `/`.
    project_mode: struct {
        /// Canonical absolute path to `<git-root>`.
        git_root: []const u8,
    },

    pub fn isProjectMode(self: CapabilityPolicy) bool {
        return self == .project_mode;
    }

    pub fn canSpawnSubprocess(self: CapabilityPolicy) bool {
        return self == .path_mode;
    }

    pub fn canAccessHostEnv(self: CapabilityPolicy) bool {
        return self == .path_mode;
    }

    pub fn canAccessRawNetwork(self: CapabilityPolicy) bool {
        return self == .path_mode;
    }

    pub fn canAccessHostHeaders(self: CapabilityPolicy) bool {
        return self == .path_mode;
    }
};

/// Normalizes a POSIX path lexically (collapses `.`, `..`, and duplicate `/`).
/// Always returns a path starting with `/` if `input` is absolute.
pub fn normalizePath(allocator: std.mem.Allocator, input: []const u8) ![]u8 {
    const is_abs = input.len > 0 and input[0] == '/';
    var parts: std.ArrayListUnmanaged([]const u8) = .empty;
    defer parts.deinit(allocator);

    var it = std.mem.splitScalar(u8, input, '/');
    while (it.next()) |seg| {
        if (seg.len == 0 or std.mem.eql(u8, seg, ".")) continue;
        if (std.mem.eql(u8, seg, "..")) {
            if (parts.items.len > 0 and !std.mem.eql(u8, parts.items[parts.items.len - 1], "..")) {
                _ = parts.pop();
            } else if (!is_abs) {
                try parts.append(allocator, "..");
            }
            // In absolute virtual `/` mode, `..` above root clamps at `/`,
            // though callers checking escapes should check raw segments first!
            continue;
        }
        try parts.append(allocator, seg);
    }

    var out: std.ArrayListUnmanaged(u8) = .empty;
    if (is_abs) try out.append(allocator, '/');
    for (parts.items, 0..) |p, i| {
        if (i > 0) try out.append(allocator, '/');
        try out.appendSlice(allocator, p);
    }
    if (out.items.len == 0) {
        try out.append(allocator, if (is_abs) '/' else '.');
    }
    return try out.toOwnedSlice(allocator);
}

/// Checks whether lexical traversal of `req_path` escapes above virtual root `/`.
fn escapesVirtualRoot(req_path: []const u8) bool {
    var depth: isize = 0;
    var it = std.mem.splitScalar(u8, req_path, '/');
    while (it.next()) |seg| {
        if (seg.len == 0 or std.mem.eql(u8, seg, ".")) continue;
        if (std.mem.eql(u8, seg, "..")) {
            depth -= 1;
            if (depth < 0) return true;
        } else {
            depth += 1;
        }
    }
    return false;
}

/// Resolves `req_path` under `policy` (spec §2.2.1).
/// - In Path Mode: returns `req_path` unchanged.
/// - In Project Mode: maps virtual `/` to `git_root`, rejects `..` escapes,
///   canonicalizes existing prefixes/symlinks, and guarantees result is inside `git_root`.
pub fn resolvePath(
    io: ?std.Io,
    allocator: std.mem.Allocator,
    policy: CapabilityPolicy,
    req_path: []const u8,
) SandboxError![]u8 {
    switch (policy) {
        .path_mode => return try allocator.dupe(u8, req_path),
        .project_mode => |pm| {
            // Reject any lexical escape above virtual `/` (e.g. `../../etc/passwd`).
            if (escapesVirtualRoot(req_path)) return error.SandboxEscape;

            // Strip leading `/` so virtual `/src/foo.hd` joins under `git_root`.
            const rel = if (req_path.len > 0 and req_path[0] == '/')
                req_path[1..]
            else
                req_path;

            const joined = try std.fs.path.join(allocator, &.{ pm.git_root, rel });
            defer allocator.free(joined);
            const norm = try normalizePath(allocator, joined);
            defer allocator.free(norm);

            const norm_root = try normalizePath(allocator, pm.git_root);
            defer allocator.free(norm_root);

            if (!isPathInside(norm, norm_root)) {
                return error.SandboxEscape;
            }

            // If we have a live Io handle, also canonicalize symlinks via realpath.
            if (io) |live_io| {
                const real_root_z = std.Io.Dir.cwd().realPathFileAlloc(live_io, norm_root, allocator) catch null;
                defer if (real_root_z) |rz| allocator.free(rz);
                const real_root: []const u8 = if (real_root_z) |rz| rz else norm_root;

                if (std.Io.Dir.cwd().realPathFileAlloc(live_io, norm, allocator)) |real_target_z| {
                    defer allocator.free(real_target_z);
                    if (!isPathInside(real_target_z, real_root)) {
                        return error.SandboxEscape;
                    }
                    return try allocator.dupe(u8, real_target_z);
                } else |_| {
                    // Target may not exist yet; check its closest existing ancestor for symlink escapes.
                    var ancestor: []const u8 = norm;
                    while (std.fs.path.dirname(ancestor)) |parent| {
                        if (std.Io.Dir.cwd().realPathFileAlloc(live_io, parent, allocator)) |real_parent_z| {
                            defer allocator.free(real_parent_z);
                            if (!isPathInside(real_parent_z, real_root)) {
                                return error.SandboxEscape;
                            }
                            break;
                        } else |_| {}
                        if (std.mem.eql(u8, parent, ancestor)) break;
                        ancestor = parent;
                    }
                }
            }

            return try allocator.dupe(u8, norm);
        },
    }
}

pub fn isPathInside(candidate: []const u8, root: []const u8) bool {
    if (std.mem.eql(u8, candidate, root)) return true;
    if (std.mem.eql(u8, root, "/")) return candidate.len > 0 and candidate[0] == '/';
    if (!std.mem.startsWith(u8, candidate, root)) return false;
    return candidate.len > root.len and candidate[root.len] == '/';
}

/// Walks upward from `start_dir` to find the enclosing Git repository root (containing `.git`).
pub fn findGitRoot(io: std.Io, allocator: std.mem.Allocator, start_dir: []const u8) SandboxError![]u8 {
    const start_z = std.Io.Dir.cwd().realPathFileAlloc(io, start_dir, allocator) catch return error.NotInGitRepo;
    var cur = try allocator.dupe(u8, start_z);
    allocator.free(start_z);
    while (true) {
        const git_path = try std.fs.path.join(allocator, &.{ cur, ".git" });
        defer allocator.free(git_path);
        if (std.Io.Dir.cwd().statFile(io, git_path, .{})) |_| {
            return cur;
        } else |_| {}
        const parent = std.fs.path.dirname(cur) orelse break;
        if (std.mem.eql(u8, parent, cur)) break;
        const next = try allocator.dupe(u8, parent);
        allocator.free(cur);
        cur = next;
    }
    allocator.free(cur);
    return error.NotInGitRepo;
}

test "sandbox: Project Mode maps virtual / and blocks escapes" {
    const alloc = std.testing.allocator;
    const policy: CapabilityPolicy = .{ .project_mode = .{ .git_root = "/tmp/myproj" } };

    const p1 = try resolvePath(null, alloc, policy, "/src/module.hd");
    defer alloc.free(p1);
    try std.testing.expectEqualStrings("/tmp/myproj/src/module.hd", p1);

    const p2 = try resolvePath(null, alloc, policy, "src/../bin/app");
    defer alloc.free(p2);
    try std.testing.expectEqualStrings("/tmp/myproj/bin/app", p2);

    // Lexical escapes must fail!
    try std.testing.expectError(error.SandboxEscape, resolvePath(null, alloc, policy, "../../etc/passwd"));
    try std.testing.expectError(error.SandboxEscape, resolvePath(null, alloc, policy, "/src/../../etc/passwd"));

    // Ambient host capabilities denied in Project Mode.
    try std.testing.expect(!policy.canSpawnSubprocess());
    try std.testing.expect(!policy.canAccessHostEnv());
    try std.testing.expect(!policy.canAccessRawNetwork());
    try std.testing.expect(!policy.canAccessHostHeaders());

    // Path Mode allows everything.
    const host: CapabilityPolicy = .path_mode;
    const p3 = try resolvePath(null, alloc, host, "/etc/passwd");
    defer alloc.free(p3);
    try std.testing.expectEqualStrings("/etc/passwd", p3);
    try std.testing.expect(host.canSpawnSubprocess());
    try std.testing.expect(host.canAccessHostHeaders());
}

test "sandbox: Project Mode blocks symlink escaping git_root" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const io = std.testing.io;
    const alloc = std.testing.allocator;
    const root_path_z = try tmp.dir.realPathFileAlloc(io, ".", alloc);
    defer alloc.free(root_path_z);
    const root_path: []const u8 = root_path_z;

    // Create a symlink inside tmp pointing to /etc
    try tmp.dir.symLink(io, "/etc", "escape_link", .{ .is_directory = true });

    const policy: CapabilityPolicy = .{ .project_mode = .{ .git_root = root_path } };
    try std.testing.expectError(error.SandboxEscape, resolvePath(io, alloc, policy, "/escape_link/passwd"));
}
