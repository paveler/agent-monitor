// Usage data sources. Run only in the (non-sandboxed) menu bar app.
import Foundation

struct HTTPError: Error {
    let status: Int
    let retryAfter: TimeInterval?
}

enum FetchOutcome {
    case ok(AgentUsage)
    /// `auth`: the user has to act (sign in, open Claude Code); old numbers would only hide that.
    case failed(reason: String, rateLimited: Bool = false, retryAfter: TimeInterval? = nil, auth: Bool = false)
}

enum Fetch {
    static func json(_ req: URLRequest) async throws -> [String: Any] {
        let (data, resp) = try await URLSession.shared.data(for: req)
        let http = resp as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        guard code == 200 else {
            let retry = (http?.value(forHTTPHeaderField: "Retry-After")).flatMap(TimeInterval.init)
            throw HTTPError(status: code, retryAfter: retry)
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "json", code: 0)
        }
        return obj
    }

    static func num(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    static func isoDate(_ v: Any?) -> Date? {
        guard let s = v as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

enum ClaudeSource {
    /// Claude Code keeps its OAuth credentials in the Keychain ("Claude Code-credentials").
    /// The CLI refreshes them only while it runs, so people who live in the Claude desktop app end up
    /// with an expired token. When it has expired, we refresh it the same way the CLI does and write
    /// it back, so the CLI keeps working with the rotated refresh token.
    static let service = "Claude Code-credentials"
    static let tokenURL = URL(string: "https://platform.claude.com/v1/oauth/token")!
    static let clientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    private static var lastRefreshAttempt = Date.distantPast

    enum TokenResult { case ok(String), missing, expired }

    /// The Keychain account the CLI uses: $USER (or the login name), "claude-code-user" if it has odd characters.
    /// There can be several items with this service (other tools leave ones under "unknown"), so always pass it.
    static let account: String = {
        let n = ProcessInfo.processInfo.environment["USER"].flatMap { $0.isEmpty ? nil : $0 } ?? NSUserName()
        return n.range(of: "^[a-zA-Z0-9._-]+$", options: .regularExpression) != nil ? n : "claude-code-user"
    }()

    private static func readRaw() -> Data? {
        guard let out = security(["find-generic-password", "-a", account, "-s", service, "-w"]), out.status == 0 else { return nil }
        return out.data
    }

    static func readCredentials() -> [String: Any]? {
        readRaw().flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    static func token() async -> TokenResult {
        guard let creds = readCredentials(), let oauth = creds["claudeAiOauth"] as? [String: Any],
              let tok = oauth["accessToken"] as? String else { return .missing }
        let expiresAt = Fetch.num(oauth["expiresAt"]).map { Date(timeIntervalSince1970: $0 / 1000) }
        guard let expiresAt, expiresAt < Date() else { return .ok(tok) }
        return await refresh() ?? .expired
    }

    /// Only after expiry (a running CLI refreshes a few minutes before), at most every 10 minutes.
    private static func refresh() async -> TokenResult? {
        guard Date().timeIntervalSince(lastRefreshAttempt) > 600 else { return nil }
        lastRefreshAttempt = Date()
        // Re-read right before: the CLI may have just refreshed it.
        guard let original = readRaw(),
              var creds = try? JSONSerialization.jsonObject(with: original) as? [String: Any], var oauth = creds["claudeAiOauth"] as? [String: Any],
              let refreshToken = oauth["refreshToken"] as? String else { return nil }
        if let e = Fetch.num(oauth["expiresAt"]), e / 1000 > Date().timeIntervalSince1970,
           let tok = oauth["accessToken"] as? String { return .ok(tok) }

        var body: [String: Any] = ["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID]
        if let scopes = oauth["scopes"] as? [String], !scopes.isEmpty { body["scope"] = scopes.joined(separator: " ") }
        var req = URLRequest(url: tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 30
        guard let j = try? await Fetch.json(req), let access = j["access_token"] as? String,
              let expiresIn = Fetch.num(j["expires_in"]) else { return nil }

        oauth["accessToken"] = access
        if let r = j["refresh_token"] as? String { oauth["refreshToken"] = r }
        oauth["expiresAt"] = Int64((Date().timeIntervalSince1970 + expiresIn) * 1000)
        creds["claudeAiOauth"] = oauth
        guard let data = try? JSONSerialization.data(withJSONObject: creds, options: [.withoutEscapingSlashes]),
              (try? JSONSerialization.jsonObject(with: data)) != nil else { return .ok(access) }
        // Write the whole item back and check it reads back intact; if not, put the original back.
        // (Via argv like the CLI does for long items: `security -i` truncates lines over ~4 KB.)
        if !write(data) || readCredentials().map(NSDictionary.init) != NSDictionary(dictionary: creds) {
            NSLog("AgentMonitor: couldn't save the refreshed Claude token, restoring the Keychain item")
            _ = write(original.trimmingTrailingNewline)
        }
        return .ok(access)
    }

    private static func write(_ data: Data) -> Bool {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        return security(["add-generic-password", "-U", "-a", account, "-s", service, "-X", hex])?.status == 0
    }

    private static func security(_ args: [String], input: Data? = nil) -> (status: Int32, data: Data)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = args
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        if input != nil { p.standardInput = inp }
        do { try p.run() } catch { return nil }
        if let input { inp.fileHandleForWriting.write(input); try? inp.fileHandleForWriting.close() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, data)
    }

    static func fetch() async -> FetchOutcome {
        let tok: String
        switch await token() {
        case .ok(let t): tok = t
        case .missing: return .failed(reason: "Not signed in to Claude Code", auth: true)
        case .expired: return .failed(reason: "Token expired: run claude in Terminal", auth: true)
        }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.timeoutInterval = 15
        do {
            let j = try await Fetch.json(req)
            func lim(_ k: String) -> Limit {
                let w = j[k] as? [String: Any]
                return Limit(percent: Fetch.num(w?["utilization"]), resetsAt: Fetch.isoDate(w?["resets_at"]))
            }
            return .ok(AgentUsage(fiveHour: lim("five_hour"), week: lim("seven_day"), fetchedAt: Date()))
        } catch let e as HTTPError where e.status == 401 {
            return .failed(reason: "Token expired: run claude in Terminal", auth: true)
        } catch let e as HTTPError where e.status == 429 {
            return .failed(reason: "Rate limited", rateLimited: true, retryAfter: e.retryAfter)
        } catch let e as HTTPError {
            return .failed(reason: "Server error \(e.status)")
        } catch {
            return .failed(reason: "Offline")
        }
    }
}

enum CodexSource {
    static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")


    /// Live data from the ChatGPT backend (the same one Codex CLI uses).
    static func fetchAPI() async -> AgentUsage? {
        guard let data = try? Data(contentsOf: home.appendingPathComponent("auth.json")),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = obj["tokens"] as? [String: Any],
              let tok = tokens["access_token"] as? String else { return nil }
        var req = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!)
        req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        if let acc = tokens["account_id"] as? String { req.setValue(acc, forHTTPHeaderField: "ChatGPT-Account-Id") }
        req.setValue("codex_cli_rs", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        guard let j = try? await Fetch.json(req),
              let rl = j["rate_limit"] as? [String: Any] else { return nil }
        func lim(_ k: String) -> Limit {
            let w = rl[k] as? [String: Any]
            var reset: Date?
            if let at = Fetch.num(w?["reset_at"]) { reset = Date(timeIntervalSince1970: at) }
            else if let after = Fetch.num(w?["reset_after_seconds"]) { reset = Date().addingTimeInterval(after) }
            return Limit(percent: Fetch.num(w?["used_percent"]), resetsAt: reset)
        }
        let u = AgentUsage(fiveHour: lim("primary_window"), week: lim("secondary_window"), fetchedAt: Date())
        return u.fiveHour.percent == nil && u.week.percent == nil ? nil : u
    }

    /// Fallback: the latest rate_limits event from local Codex session logs.
    static func fromLogs() -> AgentUsage? {
        let dir = home.appendingPathComponent("sessions")
        guard let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return nil }
        var files: [(URL, Date)] = []
        for case let url as URL in en where url.pathExtension == "jsonl" {
            let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            files.append((url, d))
        }
        for (url, modified) in files.sorted(by: { $0.1 > $1.1 }).prefix(5) {
            guard let fh = try? FileHandle(forReadingFrom: url) else { continue }
            let size = (try? fh.seekToEnd()) ?? 0
            try? fh.seek(toOffset: size > 1_000_000 ? size - 1_000_000 : 0)
            let data = fh.readDataToEndOfFile()
            try? fh.close()
            guard let text = String(data: data, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let rl = findRateLimits(obj) else { continue }
                func lim(_ k: String) -> Limit {
                    let w = rl[k] as? [String: Any]
                    let at = Fetch.num(w?["resets_at"]).map { Date(timeIntervalSince1970: $0) }
                    return Limit(percent: Fetch.num(w?["used_percent"]), resetsAt: at)
                }
                // "as of" is the event's own time: later unrelated writes move the file's mtime,
                // which would make old numbers look newer than the last API fetch.
                return AgentUsage(fiveHour: lim("primary"), week: lim("secondary"),
                                  fetchedAt: Fetch.isoDate(obj["timestamp"]) ?? modified,
                                  staleReason: "from local logs")
            }
        }
        return nil
    }

    static func findRateLimits(_ v: Any) -> [String: Any]? {
        if let d = v as? [String: Any] {
            if let rl = d["rate_limits"] as? [String: Any] { return rl }
            for (_, x) in d { if let r = findRateLimits(x) { return r } }
        } else if let a = v as? [Any] {
            for x in a { if let r = findRateLimits(x) { return r } }
        }
        return nil
    }
}

enum KimiSource {
    /// Kimi Code keeps its OAuth token in ~/.kimi-code/credentials/<name>.json. The access token lives
    /// 15 minutes and Kimi refreshes it only while it runs, so we refresh it ourselves the same way,
    /// under Kimi's own refresh lock (proper-lockfile: a `<name>.lock` directory next to oauth/<name>),
    /// and write the rotated tokens back so Kimi keeps working.
    static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".kimi-code")
    static let clientID = "17e5f671-d194-4dfb-9706-5516cb48c098"
    private static var lastRefreshAttempt = Date.distantPast

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: home.path) }

    /// base_url / oauth_host of the managed provider (the region differs: api.kimi.ai vs api.kimi.com).
    private static func config() -> (base: String, oauth: String) {
        let text = (try? String(contentsOf: home.appendingPathComponent("config.toml"), encoding: .utf8)) ?? ""
        func first(_ pattern: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let r = Range(m.range(at: 1), in: text) else { return nil }
            return String(text[r])
        }
        let base = first(#"base_url\s*=\s*"(https://[^"]+/coding/v1)/?""#) ?? "https://api.kimi.com/coding/v1"
        let oauth = first(#"oauth_host\s*=\s*"(https://[^"]+?)/?""#) ?? "https://auth.kimi.com"
        return (base, oauth)
    }

    /// The newest credentials file (there is one per signed-in profile).
    private static func credentialsFile() -> URL? {
        let dir = home.appendingPathComponent("credentials")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "json" }.max { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
    }

    private static func read(_ url: URL) -> [String: Any]? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    enum TokenResult { case ok(String), missing, expired }

    static func token() async -> TokenResult {
        guard let file = credentialsFile(), let creds = read(file), let tok = creds["access_token"] as? String else { return .missing }
        if let exp = Fetch.num(creds["expires_at"]), exp > Date().timeIntervalSince1970 + 60 { return .ok(tok) }
        return await refresh(file) ?? .expired
    }

    private static func refresh(_ file: URL) async -> TokenResult? {
        guard Date().timeIntervalSince(lastRefreshAttempt) > 60 else { return nil }
        lastRefreshAttempt = Date()
        let name = file.deletingPathExtension().lastPathComponent
        let target = home.appendingPathComponent("oauth/\(name)")
        guard let unlock = lock(target) else { return nil }   // Kimi is refreshing right now: next round
        defer { unlock() }

        // Re-read under the lock: Kimi may have just refreshed it.
        guard var creds = read(file), let refreshToken = creds["refresh_token"] as? String else { return nil }
        if let exp = Fetch.num(creds["expires_at"]), exp > Date().timeIntervalSince1970 + 60,
           let tok = creds["access_token"] as? String { return .ok(tok) }

        var req = URLRequest(url: URL(string: config().oauth + "/api/oauth/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let id = try? String(contentsOf: home.appendingPathComponent("device_id"), encoding: .utf8) {
            req.setValue(id.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "X-Msh-Device-Id")
        }
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func enc(_ v: String) -> String { v.addingPercentEncoding(withAllowedCharacters: safe) ?? v }
        req.httpBody = "client_id=\(enc(clientID))&grant_type=refresh_token&refresh_token=\(enc(refreshToken))".data(using: .utf8)
        req.timeoutInterval = 20
        guard let j = try? await Fetch.json(req), let access = j["access_token"] as? String,
              let newRefresh = j["refresh_token"] as? String, let expiresIn = Fetch.num(j["expires_in"]) else {
            NSLog("AgentMonitor: Kimi token refresh failed")
            return nil
        }
        creds["access_token"] = access
        creds["refresh_token"] = newRefresh
        creds["expires_in"] = Int(expiresIn)
        creds["expires_at"] = Int(Date().timeIntervalSince1970 + expiresIn)
        if let s = j["scope"] as? String { creds["scope"] = s }
        if let t = j["token_type"] as? String { creds["token_type"] = t }
        if let data = try? JSONSerialization.data(withJSONObject: creds, options: [.withoutEscapingSlashes]) {
            do {
                try data.write(to: file, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            } catch {
                NSLog("AgentMonitor: couldn't save the refreshed Kimi token: \(error)")
            }
        }
        return .ok(access)
    }

    /// proper-lockfile compatible: mkdir `<target>.lock`; a lock untouched for over 5 s is stale.
    private static func lock(_ target: URL) -> (() -> Void)? {
        let fm = FileManager.default
        try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: target.path) { fm.createFile(atPath: target.path, contents: Data()) }
        let lockPath = target.path + ".lock"
        if mkdir(lockPath, 0o755) != 0 {
            let m = (try? fm.attributesOfItem(atPath: lockPath)[.modificationDate] as? Date) ?? .distantPast
            guard Date().timeIntervalSince(m) > 5 else { return nil }
            rmdir(lockPath)
            guard mkdir(lockPath, 0o755) == 0 else { return nil }
        }
        return { rmdir(lockPath) }
    }

    static func fetch() async -> FetchOutcome {
        let tok: String
        switch await token() {
        case .ok(let t): tok = t
        case .missing: return .failed(reason: "Not signed in to Kimi Code", auth: true)
        case .expired: return .failed(reason: "Token expired: open Kimi Code")
        }
        var req = URLRequest(url: URL(string: config().base + "/usages")!)
        req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 15
        do {
            let j = try await Fetch.json(req)
            let u = j["usages"] as? [String: Any] ?? [:]
            func lim(_ k: String) -> Limit? {
                guard let w = u[k] as? [String: Any], let r = Fetch.num(w["used_ratio"]) else { return nil }
                return Limit(percent: r * 100, resetsAt: Fetch.isoDate(w["reset_time"]))
            }
            // Plans have a 5-hour window plus either a weekly or a monthly one.
            var usage = AgentUsage(fiveHour: lim("limit_5h") ?? Limit(), fetchedAt: Date())
            if let w = lim("limit_7d") { usage.week = w }
            else if let m = lim("limit_month_total") ?? lim("limit_month_code") { usage.week = m; usage.longLabel = "month" }
            return usage.hasData ? .ok(usage) : .failed(reason: "No usage data")
        } catch let e as HTTPError where e.status == 401 {
            return .failed(reason: "Signed out: run /login in Kimi Code", auth: true)
        } catch let e as HTTPError where e.status == 429 {
            return .failed(reason: "Rate limited", rateLimited: true, retryAfter: e.retryAfter)
        } catch let e as HTTPError {
            return .failed(reason: "Server error \(e.status)")
        } catch {
            return .failed(reason: "Offline")
        }
    }
}

enum GrokSource {
    /// Grok CLI keeps an OIDC login in ~/.grok/auth.json (access token in "key", 6 h, plus a refresh token).
    /// It refreshes only while it runs, so we refresh it ourselves under Grok's own lock
    /// (flock on auth.json.lock, "pid:time" inside, and auth.json.commit.lock around the write).
    static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok")
    static let billingURL = URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits")!
    private static var lastRefreshAttempt = Date.distantPast

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: home.appendingPathComponent("auth.json").path) }

    private static var authFile: URL { home.appendingPathComponent("auth.json") }

    private static func readAuth() -> (all: [String: Any], key: String, entry: [String: Any])? {
        guard let d = try? Data(contentsOf: authFile),
              let all = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        // One entry per login ("<issuer>::<client id>"); take the OIDC one.
        guard let (k, v) = all.first(where: { ($0.value as? [String: Any])?["refresh_token"] != nil }),
              let entry = v as? [String: Any] else { return nil }
        return (all, k, entry)
    }

    private static func expiry(_ e: [String: Any]) -> Date? {
        Fetch.isoDate(e["expires_at"]) ?? Fetch.isoDate((e["expires_at"] as? String).map {
            // Grok writes microseconds ("…16.336312Z"); ISO8601DateFormatter handles at most milliseconds.
            $0.replacingOccurrences(of: #"(\.\d{3})\d+"#, with: "$1", options: .regularExpression)
        })
    }

    enum TokenResult { case ok(String), missing, signedOut, unavailable }

    static func token() async -> TokenResult {
        guard let a = readAuth(), let tok = a.entry["key"] as? String else { return .missing }
        if let exp = expiry(a.entry), exp > Date().addingTimeInterval(60) { return .ok(tok) }
        return await refresh()
    }

    private static func refresh() async -> TokenResult {
        guard Date().timeIntervalSince(lastRefreshAttempt) > 60 else { return .unavailable }
        lastRefreshAttempt = Date()
        guard let lock = FileLock(home.appendingPathComponent("auth.json.lock")) else { return .unavailable }   // Grok is refreshing
        defer { lock.release() }
        lock.stamp()

        guard var a = readAuth(), let refreshToken = a.entry["refresh_token"] as? String else { return .missing }
        if let exp = expiry(a.entry), exp > Date().addingTimeInterval(60), let tok = a.entry["key"] as? String { return .ok(tok) }
        let issuer = (a.entry["oidc_issuer"] as? String) ?? "https://auth.x.ai"
        guard let clientID = a.entry["oidc_client_id"] as? String else { return .missing }

        var req = URLRequest(url: URL(string: issuer + "/oauth2/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = formBody(["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID])
        req.timeoutInterval = 20
        let j: [String: Any]
        do { j = try await Fetch.json(req) }
        catch let e as HTTPError where e.status == 400 || e.status == 401 { return .signedOut }   // invalid_grant
        catch { return .unavailable }
        guard let access = j["access_token"] as? String, let expiresIn = Fetch.num(j["expires_in"]) else { return .unavailable }

        a.entry["key"] = access
        if let r = j["refresh_token"] as? String { a.entry["refresh_token"] = r }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        a.entry["expires_at"] = f.string(from: Date().addingTimeInterval(expiresIn))
        a.all[a.key] = a.entry
        if let data = try? JSONSerialization.data(withJSONObject: a.all, options: [.prettyPrinted, .withoutEscapingSlashes]) {
            let commit = FileLock(home.appendingPathComponent("auth.json.commit.lock"), wait: true)
            defer { commit?.release() }
            do {
                try data.write(to: authFile, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: authFile.path)
            } catch {
                NSLog("AgentMonitor: couldn't save the refreshed Grok token: \(error)")
            }
        }
        return .ok(access)
    }

    private static func clientVersion() -> String {
        guard let d = try? Data(contentsOf: home.appendingPathComponent("version.json")),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let v = j["version"] as? String else { return "1.0.0" }
        return v
    }

    static func fetch() async -> FetchOutcome {
        let tok: String
        switch await token() {
        case .ok(let t): tok = t
        case .missing: return .failed(reason: "Not signed in to Grok", auth: true)
        case .signedOut: return .failed(reason: "Signed out: run grok login", auth: true)
        case .unavailable: return .failed(reason: "Token expired: open Grok")
        }
        var req = URLRequest(url: billingURL)
        req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        req.setValue(clientVersion(), forHTTPHeaderField: "x-grok-client-version")
        req.setValue("cli", forHTTPHeaderField: "x-grok-client-mode")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 15
        do {
            let j = try await Fetch.json(req)
            guard let config = j["config"] as? [String: Any] else { return .failed(reason: "No usage data") }
            // Proto3 JSON leaves out zero values: no creditUsagePercent means nothing used yet.
            let percent = Fetch.num(config["creditUsagePercent"]) ?? 0
            let period = config["currentPeriod"] as? [String: Any]
            let reset = date(period?["end"]) ?? date(config["billingPeriodEnd"])
            let weekly = (period?["type"] as? String)?.contains("WEEKLY") ?? false
            return .ok(AgentUsage(week: Limit(percent: percent, resetsAt: reset), fetchedAt: Date(),
                                  longLabel: weekly ? nil : "month"))
        } catch let e as HTTPError where e.status == 401 || e.status == 403 {
            return .failed(reason: "Signed out: run grok login", auth: true)
        } catch let e as HTTPError where e.status == 429 {
            return .failed(reason: "Rate limited", rateLimited: true, retryAfter: e.retryAfter)
        } catch let e as HTTPError {
            return .failed(reason: "Server error \(e.status)")
        } catch {
            return .failed(reason: "Offline")
        }
    }

    /// ISO string or epoch seconds/milliseconds.
    private static func date(_ v: Any?) -> Date? {
        if let d = Fetch.isoDate(v) { return d }
        guard let n = Fetch.num(v) else { return nil }
        return Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n)
    }
}

/// An exclusive, non-blocking flock (or blocking with `wait`), like Rust's fs2/fd-lock.
final class FileLock {
    private let fd: Int32
    init?(_ url: URL, wait: Bool = false) {
        fd = open(url.path, O_RDWR | O_CREAT, 0o644)
        guard fd >= 0 else { return nil }
        if flock(fd, LOCK_EX | (wait ? 0 : LOCK_NB)) != 0 { close(fd); return nil }
    }
    /// "pid:unix time", which Grok reads to tell a live holder from a stuck one.
    func stamp() {
        let s = "\(getpid()):\(Int(Date().timeIntervalSince1970))"
        ftruncate(fd, 0)
        _ = s.withCString { pwrite(fd, $0, strlen($0), 0) }
    }
    func release() { flock(fd, LOCK_UN); close(fd) }
}

func formBody(_ params: [String: String]) -> Data? {
    let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return params.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe) ?? $0.value)" }
        .joined(separator: "&").data(using: .utf8)
}

private extension Data {
    var trimmingTrailingNewline: Data { last == 0x0A ? dropLast() : self }
}
