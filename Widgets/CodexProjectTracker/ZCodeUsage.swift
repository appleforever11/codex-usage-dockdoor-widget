import Foundation
import SQLite3

enum UsageSource: String, CaseIterable, Identifiable {
    case chatGPT = "ChatGPT", glm53 = "GLM 5.3", glm54 = "GLM 5.4"
    static let key = "widget.codex-project-tracker.usageSource"
    static let loginKey = "widget.codex-project-tracker.zcodeLogin"
    var id: Self { self }
    var model: String { rawValue.lowercased().replacingOccurrences(of: " ", with: "-") }
}

struct GLMPeriod {
    var tokens: Int64 = 0
    var requests: Int64 = 0
}

struct GLMTotals {
    var windowTokens: Int64 = 0
    var day = GLMPeriod()
    var week = GLMPeriod()
}

struct GLMReport {
    static let all = "all", unknown = "unknown"
    var balance: GLMBalanceEvent?
    var hours = CodexTrackerStore.usageWindowHours()
    var budget = CodexTrackerStore.usageBudgetTokens()
    var roster: [String]
    var models: [String: [String: GLMTotals]]
    func totals(_ model: String, login: String) -> GLMTotals { models[model]?[login] ?? GLMTotals() }
    static func name(_ login: String) -> String {
        if login == all { return "All logins" }
        if login == unknown { return "Unattributed" }
        return "Login · " + login.suffix(8).uppercased()
    }
}

actor ZCodeUsageStore {
    static let shared = ZCodeUsageStore()
    let root: URL
    private var history = LoginHistory()
    private var cached: GLMReport?
    private var lastRead = Date.distantPast

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zcode")) {
        self.root = root
    }

    func read(now: Date = Date()) -> GLMReport? {
        if (0..<10).contains(now.timeIntervalSince(lastRead)) { return cached }
        lastRead = now
        cached = collect(now: now)
        return cached
    }

    private func collect(now: Date) -> GLMReport? {
        let week = now.addingTimeInterval(-7 * 86400), day = now.addingTimeInterval(-86400)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let path = root.appendingPathComponent("cli/db/db.sqlite").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(db, 400)
        // Count all attempts for receipt reconciliation, including attempts outside the
        // window for traces crossing the cutoff. Only completed requests contribute usage.
        let hours = CodexTrackerStore.usageWindowHours()
        let sql = """
        WITH recent AS (
            SELECT DISTINCT trace_id FROM model_usage WHERE started_at BETWEEN ?1 AND ?2
                AND lower(model_id) IN ('glm-5.3','glm-5.4')
        )
        SELECT session_id, turn_id, trace_id, provider_id, lower(model_id), count(*),
          sum(CASE WHEN started_at BETWEEN ?1 AND ?2 AND status='completed' THEN 1 ELSE 0 END),
          sum(CASE WHEN started_at BETWEEN ?1 AND ?2 AND status='completed' THEN coalesce(provider_total_tokens,computed_total_tokens) ELSE 0 END),
          sum(CASE WHEN started_at BETWEEN ?3 AND ?2 AND status='completed' THEN 1 ELSE 0 END),
          sum(CASE WHEN started_at BETWEEN ?3 AND ?2 AND status='completed' THEN coalesce(provider_total_tokens,computed_total_tokens) ELSE 0 END)
        , sum(CASE WHEN started_at BETWEEN ?4 AND ?2 AND status='completed' THEN coalesce(provider_total_tokens,computed_total_tokens) ELSE 0 END)
        FROM model_usage WHERE (trace_id IN (SELECT trace_id FROM recent) OR
            (trace_id IS NULL AND started_at BETWEEN ?1 AND ?2)) AND lower(model_id) IN ('glm-5.3','glm-5.4')
        GROUP BY session_id, turn_id, trace_id, provider_id, lower(model_id)
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        for (i, date) in [week, now, day, now.addingTimeInterval(-hours * 3600)].enumerated() {
            sqlite3_bind_int64(stmt, Int32(i + 1), Int64(date.timeIntervalSince1970 * 1000))
        }
        let attribution = history.read(root: root, since: week.addingTimeInterval(-86400))
        var report = GLMReport(balance: history.currentBalance(now: now), hours: hours, roster: attribution.roster, models: [:])
        func field(_ n: Int32) -> String { sqlite3_column_text(stmt, n).map { String(cString: $0) } ?? "" }
        var result = sqlite3_step(stmt)
        while result == SQLITE_ROW {
            let trace = GLMTrace(session: field(0), turn: field(1), trace: field(2), provider: field(3), model: field(4))
            let owners = attribution.owners[trace] ?? []
            let owner: String
            if owners.count == sqlite3_column_int64(stmt, 5), let first = owners.first ?? nil,
               owners.allSatisfy({ $0 == first }) { owner = first } else { owner = GLMReport.unknown }
            for key in [GLMReport.all, owner] {
                var total = report.totals(trace.model, login: key)
                total.windowTokens += sqlite3_column_int64(stmt, 10)
                total.week.requests += sqlite3_column_int64(stmt, 6)
                total.week.tokens += sqlite3_column_int64(stmt, 7)
                total.day.requests += sqlite3_column_int64(stmt, 8)
                total.day.tokens += sqlite3_column_int64(stmt, 9)
                report.models[trace.model, default: [:]][key] = total
            }
            result = sqlite3_step(stmt)
        }
        return result == SQLITE_DONE ? report : nil
    }
}
