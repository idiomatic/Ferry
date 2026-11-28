//! Ferry's own threads beneath an app's interface: a task of Ferry's
//! (serving, a link, a crawl's worker) lowers its thread to utility as it
//! begins, on Apple platforms, where a thread takes the priority of the
//! one that made it, so one begun from the main thread (serving is) ran
//! as the interface's equal, and a sync starved it.

const std = @import("std");
const builtin = @import("builtin");

/// Lowers the calling thread to the system's utility class (Apple
/// platforms; elsewhere, nothing).
pub fn background() void {
    if (comptime builtin.os.tag.isDarwin()) _ = pthread_set_qos_class_self_np(qos_class_utility, 0);
}

const qos_class_utility: c_uint = 0x11;
extern "c" fn pthread_set_qos_class_self_np(qos_class: c_uint, relative_priority: c_int) c_int;

test "a thread lowered goes on" {
    background();
}
