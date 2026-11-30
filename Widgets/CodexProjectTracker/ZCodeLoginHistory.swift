import Foundation
import AppKit

// ZCode's SQLite rows carry a trace and turn, but no login. Its host logs
// record the authenticated profile and the header handoff for each request.
struct GLMTrace: Hashable {
    let session: String
    let turn: String
    let trace: String
    let provider: String
    let model: String
}

struct HeaderHandoff {
    let trace: GLMTrace
    let login: String?
}

struct GLMAllowance {
    let remaining: Double
    let total: Double
    let expires: Date
}

struct GLMBalanceEvent {
    let date: Date
    let login: String?
    var allowances: [String: GLMAllowance] = [:]

    mutating func load(_ message: Substring) {
        guard let json = try? JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any],
              json["success"] as? Bool == true, let payload = json["payload"] as? [String: Any],
              let data = payload["data"] as? [String: Any], let balances = data["balances"] as? [[String: Any]] else { return }
        for row in balances {
            guard row["meter"] as? String == "model_usage", row["unit_type"] as? String == "token",
                  let capabilities = row["capabilities"] as? [String],
                  let end = row["period_end"] as? Double, let total = row["total_units"] as? Double,
                  let left = row["remaining_units"] as? Double, total > 0, (0...total).contains(left) else { continue }
            let expires = Date(timeIntervalSince1970: min(end, row["expires_at"] as? Double ?? end))
            guard expires > date else { continue }
            for model in ["glm-5.3", "glm-5.4"] where capabilities.contains("model:" + model) {
                let existing = allowances[model]
                allowances[model] = GLMAllowance(remaining: (existing?.remaining ?? 0) + left,
                    total: (existing?.total ?? 0) + total, expires: min(existing?.expires ?? expires, expires))
            }
        }
    }
}

struct LoginLog {
    var balanceEvents: [String: GLMBalanceEvent] = [:]
    private static let logTime: DateFormatter = {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return parser
    }()
    var profiles: [String: String] = [:]
    var pending: [String: HeaderHandoff] = [:]
    var applied: [String: HeaderHandoff] = [:]
    var offset: UInt64 = 0
    var inode: UInt64 = 0

    mutating func refresh(_ file: URL) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        let number = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let length = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        if number != inode || length < offset { self = LoginLog(); inode = number }
        guard length > offset else { return }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        var buffer = Data()
        while let chunk = try handle.read(upToCount: 262144), !chunk.isEmpty {
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer[..<end]
                // Only decode host records relevant to attribution.
                if line.range(of: Self.marker) != nil {
                    consume(String(decoding: line, as: UTF8.self))
                }
                offset += UInt64(line.count + 1)
                buffer = buffer.suffix(from: end + 1)
            }
        }
    }

    private static let marker = Data("[host-log] (local-1) [host] ".utf8)
    private static let prefix = try! NSRegularExpression(pattern:
        #"^\[[0-9 .:-]+\] \[info\] \[pid:(\d+)\] \[main\] \[host-log\] \(local-1\) \[host\] \[([0-9 .:-]+)\] \[pid:(\d+)\] "#)
    mutating func consume(_ line: String) {
        guard line.contains("provider runtime headers") || line.contains("oauthService") || line.contains("oauth.logout") || line.contains("[usage-stats] billing/balance") else { return }
        let ns = line as NSString
        guard let m = Self.prefix.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return }
        let host = ns.substring(with: m.range(at: 1)) + "/" + ns.substring(with: m.range(at: 3))
        let event = ns.substring(from: NSMaxRange(m.range))
        let pid = ns.substring(with: m.range(at: 1))
        func balanceEvent(login: String?) -> GLMBalanceEvent? {
            Self.logTime.date(from: ns.substring(with: m.range(at: 2))).map { GLMBalanceEvent(date: $0, login: login) }
        }
        let balancePrefix = "[usage-stats] billing/balance 请求完成 "
        if event.hasPrefix(balancePrefix) {
            var balance = balanceEvent(login: profiles[host])
            balance?.load(event.dropFirst(balancePrefix.count))
            balanceEvents[pid] = balance
            return
        }
        let restore = "[oauthService] restoreCachedSession restored: zai "
        if event.hasPrefix(restore) {
            profiles[host] = UUID(uuidString: String(event.dropFirst(restore.count)))?.uuidString.lowercased()
            balanceEvents[pid] = balanceEvent(login: profiles[host])
        } else if event.hasPrefix("[oauthService] restoreCachedSession skipped:") ||
                    event.hasPrefix("[oauthService][trace:OAuth polling flow completed]") ||
                    event.hasPrefix("[oauthService][trace:OAuth polling flow started]") ||
                    event.hasPrefix("[zcode-host] [rpc:call] oauth.logout") {
            profiles[host] = nil
            balanceEvents[pid] = balanceEvent(login: nil)
        } else if event.hasPrefix("[zcode-agent-service]") {
            guard let json = event.firstIndex(of: "{"),
                  let fields = try? JSONSerialization.jsonObject(with: Data(event[json...].utf8)) as? [String: Any],
                  let id = fields["requestId"] as? String else { return }
            let request = host + "/" + id
            let label = event[..<json]
            if label.hasSuffix("收到 ZCode provider runtime headers 请求 "),
               let start = label.range(of: "[trace:"), let end = label[start.upperBound...].firstIndex(of: "]"),
               let model = fields["modelId"] as? String, ["glm-5.3", "glm-5.4"].contains(model.lowercased()),
               let session = fields["sessionId"] as? String, let turn = fields["turnId"] as? String,
               let provider = fields["providerId"] as? String, provider.hasPrefix("account:zai-") {
                let trace = GLMTrace(session: session, turn: turn, trace: String(label[start.upperBound..<end]),
                                     provider: provider, model: model.lowercased())
                pending[request] = HeaderHandoff(trace: trace, login: profiles[host])
            } else if label == "[zcode-agent-service] ZCode provider runtime headers 已应用 ",
                      let handoff = pending.removeValue(forKey: request) {
                applied[request] = HeaderHandoff(trace: handoff.trace,
                                                 login: handoff.login == profiles[host] ? handoff.login : nil)
            }
        }
    }
}

struct LoginHistory {
    var files: [URL: LoginLog] = [:]
    func currentBalance(now: Date) -> GLMBalanceEvent? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "dev.zcode.app")
        guard apps.count == 1, let app = apps.first else { return nil }
        // Electron can omit its Launch Services launchDate. Read the kernel's
        // start time so a reused PID cannot inherit an old login's snapshot.
        var info = kinfo_proc()
        var length = MemoryLayout.size(ofValue: info)
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, app.processIdentifier]
        guard sysctl(&mib, 4, &info, &length, nil, 0) == 0, length == MemoryLayout.size(ofValue: info) else { return nil }
        let launch = Date(timeIntervalSince1970: Double(info.kp_proc.p_starttime.tv_sec) +
                            Double(info.kp_proc.p_starttime.tv_usec) / 1_000_000)
        let pid = String(app.processIdentifier)
        guard let event = files.values.compactMap({ $0.balanceEvents[pid] }).max(by: { $0.date < $1.date }),
              event.date >= launch, (0...3600).contains(now.timeIntervalSince(event.date)) else { return nil }
        return event
    }
    mutating func read(root: URL, since: Date) -> (owners: [GLMTrace: [String?]], roster: [String]) {
        let directory = root.appendingPathComponent("v2/logs")
        let onboarding = root.appendingPathComponent("v2/onboarding-record.json")
        let data = try? Data(contentsOf: onboarding)
        let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let decisions = object?["decisions"] as? [[String: Any]] ?? []
        let roster = decisions.compactMap { ($0["userId"] as? String).flatMap(UUID.init(uuidString:))?.uuidString.lowercased() }
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let recent = urls.filter { $0.pathExtension == "log" &&
            ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >= since }
        files = files.filter { recent.contains($0.key) }
        var receipts: [String: HeaderHandoff] = [:]
        for url in recent {
            do {
                try files[url, default: LoginLog()].refresh(url)
                for (id, receipt) in files[url]!.applied { receipts[id] = receipt }
            } catch { files[url] = nil }
        }
        let owners = Dictionary(grouping: receipts.values, by: \.trace).mapValues { $0.map(\.login) }
        return (owners, Array(Set(roster).union(receipts.values.compactMap(\.login))).sorted())
    }
}
