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

/// Every app that a launch of the session in this folder left running, on whichever simulator.
///
/// They are found by the STOKE_SESSION they were launched with. The bundle id would also find an app that another
/// working copy runs, and the last `ready` is gone once a `start` has emptied the log and then failed to build.
public func apps(launchedFor session: String) -> [pid_t] {
    // It answers in bytes, so this has room for processes that start meanwhile.
    var pids = [pid_t](repeating: 0, count: Int(proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)))
    let size = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
    let variable = Array("STOKE_SESSION=\(session)".utf8)
    return pids.prefix(Int(size) / MemoryLayout<pid_t>.stride).filter { pid in
        pid > 0 && launchStrings(of: pid).contains { $0.elementsEqual(variable) }
    }
}

/// The arguments and the environment a process was launched with, or nothing once it has ended.
private func launchStrings(of pid: pid_t) -> [ArraySlice<UInt8>] {
    var name = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&name, UInt32(name.count), nil, &size, nil, 0) == 0 else { return [] }
    var bytes = [UInt8](repeating: 0, count: size)
    guard sysctl(&name, UInt32(name.count), &bytes, &size, nil, 0) == 0 else { return [] }
    return bytes.prefix(size).split(separator: 0)
}
