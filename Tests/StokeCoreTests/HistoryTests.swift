import Foundation
import XCTest

@testable import StokeCore

final class HistoryTests: XCTestCase {
    /// The task's ask: `stoke totals` prints what a report on a task's hot reload use needs, from a history that
    /// outlives sessions: the starts and their seconds, the reloads and their median, and the exit 1, 2 and 3 counts.
    ///
    /// The history the test app's sessions wrote for a cold start, a reload waited for twice, a compile error, a
    /// second reload, a stored property edit, a third reload, a warm start, and a wait after the app was ended.
    func testTotalsCountEachReloadOnceAndEachFailingExit() throws {
        let history = """
            {"cold":true,"kind":"start","seconds":11.684925079345703,"t":1796982351.9775372}
            {"exit":0,"kind":"wait","reloadedAt":1796982352.730929,"seconds":0.7303729057312012,"t":1796982352.76902}
            {"exit":0,"kind":"wait","reloadedAt":1796982352.730929,"seconds":0.7303729057312012,"t":1796982352.779632}
            {"exit":1,"kind":"wait","t":1796982353.2309542}
            {"exit":0,"kind":"wait","reloadedAt":1796982353.94816,"seconds":0.7129120826721191,"t":1796982353.965689}
            {"exit":2,"kind":"wait","t":1796982354.034862}
            {"exit":0,"kind":"wait","reloadedAt":1796982354.780953,"seconds":0.7429025173187256,"t":1796982354.816805}
            {"cold":false,"kind":"start","seconds":5.063660144805908,"t":1796982363.9561}
            {"exit":3,"kind":"wait","t":1796982364.144973}
            """
        let entries = try history.split(separator: "\n").map {
            try JSONDecoder().decode(HistoryEntry.self, from: Data($0.utf8))
        }

        XCTAssertEqual(
            HistoryTotals(entries).lines,
            [
                "starts: 2, 16.7 s in all",
                "  cold 11.7 s, warm 5.1 s",
                "reloads: 3, median 0.7 s from save to reload",
                "exit 1, compile error: 1",
                "exit 2, rebuild needed: 1",
                "exit 3, stale or no answer: 1",
            ])
    }
}
