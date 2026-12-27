import Darwin

/// Whether the app that wrote this `ready` event still runs; an event with no pid counts as running.
public func appRuns(_ ready: Event) -> Bool {
    guard let pid = ready.pid else { return true }
    return appRuns(pid: pid, startedBy: ready.t)
}

/// Whether the app that had this process number at `time`, in seconds since 1970, still runs.
///
/// `kill(pid, 0)` cannot tell: it also succeeds for an app that ended and that the simulator has not collected yet,
/// and for a later program with the same number. `proc_pidinfo` finds no ended process, and the start time tells the
/// app from a program that took over its number later.
public func appRuns(pid: Int, startedBy time: Double) -> Bool {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid_t(pid), PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
    return Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000 <= time
}
