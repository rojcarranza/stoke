import Darwin

/// Whether the app that wrote this `ready` event still runs; an event with no pid counts as running.
///
/// `kill(pid, 0)` cannot tell: it also succeeds for an app that ended and that the simulator has not collected yet,
/// and for a later program with the same number. `proc_pidinfo` finds no ended process, and the start time tells the
/// app, which ran before it reported ready, from a program that took over its number.
public func appRuns(_ ready: Event) -> Bool {
    guard let pid = ready.pid else { return true }
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid_t(pid), PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
    return Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000 <= ready.t
}
