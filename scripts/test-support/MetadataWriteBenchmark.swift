import Foundation
import SQLite3

@main struct Active {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        var writer: OpaquePointer?
        precondition(sqlite3_open(root.appendingPathComponent("logs_2.sqlite").path, &writer) == SQLITE_OK)
        defer { sqlite3_close(writer) }
        func sql(_ command: String) {
            precondition(sqlite3_exec(writer, command, nil, nil, nil) == SQLITE_OK)
        }
        let schema = "PRAGMA journal_mode=WAL; CREATE TABLE logs(id INTEGER PRIMARY KEY, ts INTEGER, ts_nanos INTEGER, target TEXT, module_path TEXT, file TEXT, thread_id TEXT, feedback_log_body TEXT); CREATE INDEX idx_logs_ts ON logs(ts DESC,ts_nanos DESC,id DESC); CREATE INDEX thread_ts ON logs(thread_id,ts DESC,ts_nanos DESC,id DESC);"
        sql(schema)
        let epoch = 1_800_000_000
        func start(_ thread: Int, _ tick: Int) {
            let handler = "codex_core::session::handlers"
            let text = "session_loop{thread_id=s\(thread)}: Submission sub=Submission { id: \"t\(tick)\", op: TurnInput { request: TurnInputRequest { input: UserInput { content: [Text { text: \"fixture\", text_elements: [] }] }, start: TurnStartOptions { turn_trigger: Some(\"memory_consolidation\"), final_output_json_schema: None }, additional_context: {} }, mode: StartIfIdle } }"
            sql("INSERT INTO logs VALUES(NULL,\(epoch+tick),0,'\(handler)','\(handler)','core/src/session/handlers.rs','s\(thread)','\(text)')")
        }
        let service = CodexLocalExecutionMetadata.Service(codexHome: root)
        var latest = [Int](repeating: 0, count: 24)
        let preferred = latest.indices.map { CodexLocalExecutionMetadata.Execution(sessionHash: CodexActivityPrivacy.hashIdentifier("s\($0)"), turnHash: nil) }
        for i in latest.indices { start(i, 0) }
        var cpu: clock_t = 0
        var latency = [Double]()
        for tick in 0...300 {
            sql("INSERT INTO logs VALUES(NULL,\(epoch+tick),0,'other','','',NULL,'fixture')")
            if tick > 0 && tick % 5 == 0 {
                let i = (tick / 5) % 24
                latest[i] = tick
                start(i, tick)
            }
            let stamp = Date(timeIntervalSince1970: Double(epoch + tick))
            let before = clock()
            let time = ProcessInfo.processInfo.systemUptime
            let result = await service.refresh(preferred: preferred, now: stamp, fullSweep: tick % 15 == 0)
            if tick > 0 {
                latency.append(ProcessInfo.processInfo.systemUptime - time)
                cpu += clock() - before
            }
            precondition(result.status == .complete && result.identities.count == 24)
            let turns = Dictionary(uniqueKeysWithValues: result.identities.map { ($0.threadID, $0.turnHash) })
            for i in latest.indices { precondition(turns["s\(i)"] == CodexActivityPrivacy.hashIdentifier("t\(latest[i])")) }
        }
        print("polls=300 checks=7200 cpu_ms=\(Double(cpu)*1000/Double(CLOCKS_PER_SEC)) p95_us=\(latency.sorted()[284]*1e6)")
    }
}
