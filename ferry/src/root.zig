//! Ferry, a core for apps to embed: a transporter of libraries, naming no
//! content type; each app brings its own content types.

/// The API: an app's whole way in.
pub const api = @import("api/api.zig");
/// What an app's front-end serves and fetches with, beside the API:
/// Ferry's server (a host advertised or not, handlers chained), requests to
/// other hosts with their deadlines, URLs, names looked up, and the web's
/// local check.
pub const net = struct {
    pub const host = @import("net/host.zig");
    pub const serve = @import("net/serve.zig");
    pub const client = @import("net/client.zig");
    pub const deadline = @import("net/deadline.zig");
    /// Errors let go without losing a task's cancelation.
    pub const cancel = @import("net/cancel.zig");
    /// A thread lowered beneath an app's interface, as Ferry's tasks
    /// lower theirs.
    pub const priority = @import("net/priority.zig");
    pub const url = @import("net/url.zig");
    pub const web = @import("net/web.zig");
    /// A host's name looked up as DNS-SD resolves it (`.local` names too).
    pub const lookup = @import("net/discover.zig").lookup;
    /// An `Io` connecting as Ferry does, around Zig 0.17.1's panic on an
    /// interrupted connect in Debug builds (connecting.zig says how), for an
    /// app connecting with its own `Io`; `Suite.open` takes its so.
    pub const connecting = @import("net/connecting.zig");
};
/// This machine's model, as an app names its device by it.
pub const model = @import("library/model.zig");
/// The strings an app gives, and what Ferry makes of them, for an app
/// to check its own against what it released.
pub const strings = @import("app/strings.zig");
pub const version = @import("build_options").version;
/// An app's build, as its build stamped it (build.zig's `stamp`), and as a
/// session's version answers it.
pub const build = @import("app/build.zig");
/// For tests alone: a sample app and content type, and what tests need
/// that the API doesn't give (another device's writes, at its clocks).
pub const sample = @import("app/sample.zig");
pub const testkit = @import("testkit.zig");
/// For an app's own C interface beside Ferry's: its results in an arena
/// kept before each, which `ferry_free` frees whole, and C's arguments taken
/// as Zig's (its errors are told by `ferry_set_error`).
pub const cresult = @import("api/cresult.zig");
/// A command-line app's frame (its command line parsed, its commands run,
/// usage, and failures in words) and Ferry's commands, for an app's own
/// command line to register beside its own.
pub const cli = @import("cli/cli.zig");

test {
    _ = @import("app/app.zig");
    _ = @import("app/build.zig");
    _ = @import("net/connecting.zig");
    _ = @import("app/id.zig");
    _ = @import("app/content_type.zig");
    _ = @import("app/owned.zig");
    _ = @import("library/signed.zig");
    _ = @import("api/api.zig");
    _ = @import("app/service.zig");
    _ = @import("app/suite_name.zig");
    _ = @import("app/sample.zig");
    _ = @import("api/cresult.zig");
    _ = @import("cli/cli.zig");
    _ = @import("shown.zig");
    _ = @import("library/keys.zig");
    _ = @import("library/migrate.zig");
    _ = @import("replica/common_dir.zig");
    _ = @import("net/libraries.zig");
    _ = @import("net/links.zig");
    _ = @import("net/cancel.zig");
    _ = @import("net/priority.zig");
    _ = @import("library/browsers.zig");
    _ = @import("net/routes.zig");
    _ = @import("net/web.zig");
    _ = @import("replica/replica.zig");
    _ = @import("replica/op.zig");
    _ = @import("replica/hlc.zig");
    _ = @import("replica/merkle.zig");
    _ = @import("replica/frames.zig");
    _ = @import("net/sync.zig");
    _ = @import("net/session.zig");
    _ = @import("replica/sqlite.zig");
    _ = @import("net/pair.zig");
    _ = @import("library/store.zig");
    _ = @import("net/discover.zig");
    _ = @import("net/host.zig");
    _ = @import("net/serve.zig");
    _ = @import("net/client.zig");
    _ = @import("net/deadline.zig");
    _ = @import("net/url.zig");
    _ = @import("library/lists.zig");
    _ = @import("replica/reads.zig");
    _ = @import("library/model.zig");
    _ = @import("testkit.zig");
    _ = @import("library/names.zig");
    _ = @import("app/strings.zig");
    _ = @import("api/progress.zig");
    _ = @import("replica/replica_tests.zig");
}
