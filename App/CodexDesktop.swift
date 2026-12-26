import Foundation
import SQLite3

enum CodexDesktop {
    // The desktop app can publish an unread result without running a local Stop hook.
    static func unreadSessions(since cutoff: Date, home: URL = CodexSource.home) -> [AgentSession] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        let state = home.appendingPathComponent("state_5.sqlite")
        guard sqlite3_open_v2(state.path, &db, flags, nil) == SQLITE_OK else { return [] }

        var attach: OpaquePointer?
        let history = home.appendingPathComponent("thread_history_1.sqlite").absoluteString + "?mode=ro"
        let attached = history.withCString { path in
            defer { sqlite3_finalize(attach) }
            return sqlite3_prepare_v2(db, "ATTACH DATABASE ? AS history", -1, &attach, nil) == SQLITE_OK
                && sqlite3_bind_text(attach, 1, path, -1, nil) == SQLITE_OK
                && sqlite3_step(attach) == SQLITE_DONE
        }
        guard attached else { return [] }

        let query = """
            SELECT t.id, t.cwd, COALESCE(NULLIF(t.name, ''), substr(t.first_user_message, 1, 120)),
                   result.completed_at
            FROM thread_read_receipts AS receipt
            JOIN threads AS t ON t.id = receipt.thread_id
            JOIN history.thread_turns AS result
              ON result.thread_id = t.id AND result.turn_id = receipt.last_published_turn
            WHERE t.archived = 0 AND t.attached_thread_parent_id IS NULL
              AND t.source IN ('vscode', '{"custom":"atlas"}', '{"custom":"chatgpt"}')
              AND receipt.first_unread_turn IS NOT NULL
              AND result.completed_at > ? AND result.status = 'completed'
              AND NOT EXISTS (
                  SELECT 1 FROM history.thread_turns AS newer
                  WHERE newer.thread_id = t.id AND newer.rollout_ordinal > result.rollout_ordinal
              )
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, cutoff.timeIntervalSince1970)
        var sessions: [AgentSession] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return sessions
            case SQLITE_ROW: break
            default: return []
            }
            guard let id = sqlite3_column_text(stmt, 0), let cwd = sqlite3_column_text(stmt, 1) else { continue }
            let sessionID = String(cString: id)
            guard UUID(uuidString: sessionID) != nil else { continue }
            let title = sqlite3_column_text(stmt, 2).map { String(cString: $0) }
            let finished = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3))
            sessions.append(AgentSession(agent: "codex", sessionId: sessionID, cwd: String(cString: cwd),
                                         title: title, state: .yourTurn, since: finished, updated: finished))
        }
    }
}
