import Foundation
import SQLite3

@main
enum WidgetRevisionTests {
    static func main() async throws {
        try await verifyLoginAttribution()
        verifyGPT6Models()
        let source = """
        # keep this comment
        model="gpt-5.6-sol" # root selection
        model_reasoning_effort = 'medium'
        [profiles.work]
        model = "gpt-5.6-luna"
        model_reasoning_effort = "high"
        [tools]
        enabled = true
        """
        let result = CodexConfigStore.replacingDefaults(in: source, model: "gpt-5.6-terra", reasoningEffort: "max")
        precondition(CodexConfigStore.tomlStringValue(for: "model", in: result) == "gpt-5.6-terra")
        precondition(CodexConfigStore.tomlStringValue(for: "model_reasoning_effort", in: result) == "max")
        precondition(result.components(separatedBy: "[profiles.work]")[1] == source.components(separatedBy: "[profiles.work]")[1])
        precondition(result.contains("# keep this comment"))
        let nestedOnly = "[profiles.work]\nmodel = \"gpt-5.6-sol\"\n"
        precondition(CodexConfigStore.tomlStringValue(for: "model", in: nestedOnly) == nil)
        let inserted = CodexConfigStore.replacingDefaults(in: nestedOnly, model: "gpt-6-astra", reasoningEffort: "medium")
        precondition(inserted.hasSuffix(nestedOnly))
        precondition(CodexConfigStore.tomlStringValue(for: "model", in: inserted) == "gpt-6-astra")
        precondition(CodexModelSettings(model: "gpt-5.6-terra", reasoningEffort: "low").reasoningLabel == "Light")
        precondition(CodexModelSettings(model: "gpt-5.6-terra", reasoningEffort: "medium").shortModelName == "Terra")
        precondition(Set(CodexTheme.allCases.map(\.rawValue)) == ["Astra", "Luna", "Sol", "Terra", "Golden Gate", "Rainbow", "Neon Fold", "Citrus"])
        precondition(CodexConfigStore.normalizedReasoningEffort("instant") == "low")
        precondition(CodexConfigStore.normalizedReasoningEffort("low") == "low")

        let telemetryFixture = """
        {"timestamp":"2026-09-07T16:00:00Z","ordinal":1,"type":"turn_context","payload":{"model":"gpt-6-astra","effort":"low"}}
        {"timestamp":"2026-09-07T16:00:10Z","ordinal":2,"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":90,"cached_input_tokens":20,"output_tokens":10,"reasoning_output_tokens":2,"total_tokens":100},"total_token_usage":{"input_tokens":90,"cached_input_tokens":20,"output_tokens":10,"reasoning_output_tokens":2,"total_tokens":100},"model_context_window":1000}}}
        {"timestamp":"2026-09-07T16:00:40Z","ordinal":3,"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model":"gpt-5.6-terra","reasoning_effort":"max"}}}
        {"timestamp":"2026-09-07T16:00:50Z","ordinal":4,"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":120,"cached_input_tokens":30,"output_tokens":20,"reasoning_output_tokens":6,"total_tokens":140},"total_token_usage":{"input_tokens":220,"cached_input_tokens":60,"output_tokens":40,"reasoning_output_tokens":8,"total_tokens":260},"model_context_window":1000}}}
        """
        let telemetryNow = ISO8601DateFormatter().date(from: "2026-09-07T16:01:00Z")!
        let telemetry = CodexTokenTelemetryReader.read(
            sources: [CodexTokenLogSource(id: "fixture", projectName: "Widget", contents: telemetryFixture)],
            now: telemetryNow
        )
        precondition(telemetry.observedUsage.effectiveTotalTokens == 260)
        precondition(telemetry.todayUsage.effectiveTotalTokens == 260)
        precondition(telemetry.attributedEventCount == 2)
        precondition(telemetry.currentModel == "gpt-5.6-terra")
        precondition(telemetry.currentReasoningEffort == "max")
        precondition(telemetry.contextPercent == 0.14)
        precondition(telemetry.modelBreakdowns.count == 2)
        precondition(telemetry.modelBreakdowns.contains { $0.modelLabel == "Astra" && $0.usage.effectiveTotalTokens == 100 })
        precondition(telemetry.modelBreakdowns.contains { $0.modelLabel == "Terra" && $0.usage.effectiveTotalTokens == 160 })
        precondition(telemetry.tokensPerMinute(window: 60, now: telemetryNow) == 260)
        print("Passed: root TOML edits, nested-profile preservation, root insertion, comments, Terra and Light labels, theme identities, token deltas, model/effort attribution, and context burn.")
    }

    private static func verifyLoginAttribution() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["cli/db", "v2/logs"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        var balanceLog = LoginLog()
        let testPrefix = "[2026-11-30 12:00:00.000] [info] [pid:1] [main] [host-log] (local-1) [host] [2026-11-30 12:00:00.000] [pid:2] "
        let balanceJSON = #"{"success":true,"payload":{"data":{"balances":[{"meter":"model_usage","unit_type":"token","capabilities":["model:glm-5.4"],"period_end":1893456000,"total_units":200,"remaining_units":50},{"meter":"model_usage","unit_type":"token","capabilities":["model:glm-5.3-flash"],"period_end":1893456000,"total_units":200,"remaining_units":75}]}}}"#
        balanceLog.consume(testPrefix + "[usage-stats] billing/balance 请求完成 " + balanceJSON)
        let allowance = balanceLog.balanceEvents["1"]?.allowances["glm-5.4"]
        precondition(allowance?.remaining == 50 && allowance?.total == 200)
        precondition(balanceLog.balanceEvents["1"]?.allowances["glm-5.3"] == nil)
        balanceLog.consume(testPrefix + "[zcode-host] [rpc:call] oauth.logout OK")
        precondition(balanceLog.balanceEvents["1"]?.allowances.isEmpty == true)
        let first = UUID().uuidString.lowercased(), second = UUID().uuidString.lowercased()
        let prefix = "[2026-11-30 12:00:00.000] [info] [pid:1] [main] [host-log] (local-1) [host] [2026-11-30 12:00:00.000] [pid:2] "
        var records: [String] = []
        func event(_ message: String) { records.append(prefix + message) }
        func receipt(_ trace: String, _ id: String) {
            let fields = #"{"sessionId":"s","turnId":"t","providerId":"account:zai-plan","modelId":"GLM-5.3","requestId":"\#(id)"}"#
            event("[zcode-agent-service][trace:\(trace)] 收到 ZCode provider runtime headers 请求 " + fields)
            event("[zcode-agent-service] ZCode provider runtime headers 已应用 " + fields)
        }
        event("[oauthService] restoreCachedSession restored: zai " + first)
        receipt("one", "1")
        receipt("mixed", "2")
        event("[zcode-host] [rpc:call] oauth.logout OK (1.0ms)")
        receipt("signed-out", "3")
        event("[oauthService] restoreCachedSession restored: zai " + second)
        receipt("two", "4")
        receipt("mixed", "5")
        let log = root.appendingPathComponent("v2/logs/day.log")
        try (records.joined(separator: "\n") + "\n").write(to: log, atomically: true, encoding: .utf8)
        var db: OpaquePointer?
        precondition(sqlite3_open(root.appendingPathComponent("cli/db/db.sqlite").path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let now = Date()
        let stamp = Int64(now.timeIntervalSince1970 * 1000)
        func execute(_ sql: String) { precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK) }
        execute("CREATE TABLE model_usage(session_id,turn_id,trace_id,provider_id,model_id,started_at INTEGER,status,provider_total_tokens INTEGER,computed_total_tokens INTEGER)")
        for (trace, model, status, amount) in [("one","GLM-5.3","completed",10), ("two","glm-5.3","completed",20),
            ("signed-out","GLM-5.3","completed",30), ("mixed","GLM-5.3","completed",40),
            ("mixed","GLM-5.3","completed",50), ("extra","GLM-5.3-Flash","completed",999),
            ("failed","GLM-5.3","error",777), ("other","glm-5.4","completed",80)] {
            execute("INSERT INTO model_usage VALUES ('s','t','\(trace)','account:zai-plan','\(model)',\(stamp),'\(status)',NULL,\(amount))")
        }
        let store = ZCodeUsageStore(root: root)
        guard let report = await store.read(now: now) else { preconditionFailure("Missing report") }
        precondition(report.totals("glm-5.3", login: first).day.tokens == 10)
        precondition(report.totals("glm-5.3", login: second).day.tokens == 20)
        precondition(report.totals("glm-5.3", login: GLMReport.unknown).week.tokens == 120)
        precondition(report.totals("glm-5.3", login: GLMReport.all).week.tokens == 150)
        precondition(report.totals("glm-5.4", login: GLMReport.all).day.tokens == 80)
        let later = await store.read(now: now.addingTimeInterval(90000))
        precondition(report.totals("glm-5.3", login: first).windowTokens == 10)
        precondition(later?.totals("glm-5.3", login: first).windowTokens == 0)
        precondition(later?.totals("glm-5.3", login: first).day.tokens == 0)
        precondition(later?.totals("glm-5.3", login: first).week.tokens == 10)
        print("Passed: login changes, mixed traces, unattributed usage, model isolation, and rolling windows.")
    }

    private static func verifyGPT6Models() {
        precondition(CodexModelSettings.default.model == "gpt-6-luna")
        precondition(CodexModelIdentity.selectableModels == ["gpt-6-luna", "gpt-6-sol", "gpt-5.6-terra", "gpt-6-astra", "gpt-6.2-sol", "gpt-6.2-astra"])
        let source = "model = \"gpt-5.6-luna\"\nmodel_reasoning_effort = \"medium\"\n[profiles.work]\nmodel = \"gpt-5.6-sol\"\n"
        for (model, label) in [("gpt-6-luna", "Luna-6"), ("gpt-6-sol", "Sol-6"), ("gpt-6.2-sol", "Sol-6.2"), ("gpt-6.2-astra", "Astra-6.2")] {
            let output = CodexConfigStore.replacingDefaults(in: source, model: model, reasoningEffort: "max")
            precondition(CodexConfigStore.tomlStringValue(for: "model", in: output) == model)
            precondition(output.hasSuffix("[profiles.work]\nmodel = \"gpt-5.6-sol\"\n"))
            precondition(CodexModelSettings(model: model, reasoningEffort: "max").shortModelName == label)
            precondition(CodexModelIdentity.label(model.uppercased()) == label)
            precondition(CodexModelIdentity.label(model + "-2026-09-22") == label)
        }
        for legacy in ["gpt-5.6-luna", "gpt-5.6-sol"] {
            do {
                try CodexConfigStore.update(model: legacy, reasoningEffort: "medium")
                preconditionFailure("Legacy defaults must be rejected before touching config.toml")
            } catch {
                precondition((error as NSError).code == CocoaError.validationMissingMandatoryProperty.rawValue)
            }
        }
        precondition(CodexModelIdentity.label("gpt-5.6-luna") == "Luna-5.6")
        precondition(CodexModelIdentity.label("gpt-5.6-sol") == "Sol-5.6")
        precondition(CodexModelIdentity.label(nil) == "Unknown model")
        precondition(CodexModelIdentity.label("custom-model") == "custom-model")
        precondition(CodexTheme.named("Luna") == .luna && CodexTheme.named("Luna-6") == .luna)
        precondition(CodexTheme.named("Sol") == .sol && CodexTheme.named("Sol-6") == .sol)
        precondition(CodexTheme.luna.displayName == "Luna-6" && CodexTheme.sol.displayName == "Sol-6")
        print("Passed: GPT-6 selection, labels, legacy write rejection, historical generation labels, and saved palettes.")
    }
}
