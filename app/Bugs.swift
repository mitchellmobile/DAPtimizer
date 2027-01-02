import SwiftUI

/// Bug reports. A filled-in form opens on GitHub in the browser, where the person reads it and posts it themselves.
/// Reports are public, so they say only what kind of error it was and where in the code. Never its message, which can hold a song, a folder or a name.
@MainActor enum Bugs {
    static let form = "https://github.com/mitchellmobile/DAPtimizer/issues/new?template=problem.yml"
    static let longest = 1900  // Windows cuts off longer links, and both apps make the same ones
    static var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    private static var last: (text: String, what: String, detail: String)?

    /// Keeps what an engine program said about its error, in case the person wants to report it.
    static func note(_ script: String, _ args: [String], text: String, detail: String?, said: String, code: Int32?) {
        guard text != "Stopped." else { return }
        let word = (args.first == "--app" ? args.dropFirst().first : args.first).flatMap { $0.allSatisfy { $0.isASCII && $0.isLowercase } ? $0 : nil }
        last = (text, [script, word].compactMap { $0 }.joined(separator: " "), detail ?? trace(said) ?? code.map { "Ended with code \($0)" } ?? "Ended early")
    }

    /// The same for a program that broke before it could say so itself: the kind of error and the places from what Python printed.
    static func trace(_ said: String) -> String? {
        let places = said.matches(of: #/File "(?:[^"\n]*[\/\\])?([^"\/\\\n]+)", line (\d+), in (\S+)/#).map { "\($0.1):\($0.2) \($0.3)" }
        guard !places.isEmpty else { return nil }
        let end = said.split(whereSeparator: \.isNewline).last.flatMap { $0.prefixMatch(of: #/[A-Za-z_][\w.]*/#) }.map { String($0.0) }
        return ([end ?? "Error"] + places.suffix(10)).joined(separator: "\n")
    }

    /// Opens the form for the message on screen, or for the last error when it's chosen from the menu.
    static func report(_ text: String? = nil) {
        if let last, text == nil || text == last.text { open(link("\(last.what): \(last.detail.prefix { $0 != "\n" })", last.what + "\n" + last.detail)) }
        else { open(link("Problem in DAPtimizer \(version)", "")) }
    }
    static func report(crash: String) { open(link("Crash: \(crash.prefix { $0 != "\n" })", crash)) }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown" }

    static func link(_ title: String, _ detail: String) -> URL {
        #if arch(arm64)
        let chip = "Apple silicon"
        #else
        let chip = "Intel"
        #endif
        let os = ProcessInfo.processInfo.operatingSystemVersion, dap = Daps.shared.dap
        var lines = ["DAPtimizer \(version)", "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(chip)", [dap.player?.name, dap.format?.name].compactMap { $0 }.joined(separator: ", ")]
        let must = lines.count
        if !detail.isEmpty { lines += [""] + detail.components(separatedBy: "\n").map { String($0.prefix(160)) } }
        func made() -> String {
            func safe(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? "" }
            return "\(form)&title=\(safe(String(title.prefix(100))))&details=\(safe(lines.joined(separator: "\n")))"
        }
        while made().count > longest && lines.count > must { lines.removeLast() }
        return URL(string: made()) ?? URL(string: form)!
    }

    /// What macOS wrote down if the app crashed since the last look. It can take macOS a while, so this looks twice.
    static func crashed() async -> String? {
        let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        guard let seen = UserDefaults.standard.object(forKey: "crashSeen") as? Date else { UserDefaults.standard.set(Date(), forKey: "crashSeen"); return nil }
        for wait in [1, 15] {
            try? await Task.sleep(for: .seconds(wait))
            if let (text, date) = await Task.detached(operation: { newest(in: logs, after: seen) }).value { UserDefaults.standard.set(date, forKey: "crashSeen"); return text }
        }
        return nil
    }

    nonisolated static func newest(in folder: URL, after: Date) -> (String, Date)? {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return all.filter { $0.lastPathComponent.hasPrefix("DAPtimizer") && $0.pathExtension == "ips" }
            .compactMap { u in (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { (u, $0) } }
            .filter { $0.1 > after }.sorted { $0.1 > $1.1 }.lazy
            .compactMap { u, date in (try? String(contentsOf: u, encoding: .utf8)).flatMap(crash).map { ($0, date) } }.first
    }

    /// The kind of crash and the functions it was in, from one of macOS's crash reports: a line of JSON about the app, then the report as JSON.
    nonisolated static func crash(_ report: String) -> String? {
        func json(_ s: Substring) -> [String: Any]? { try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] }
        guard let cut = report.firstIndex(of: "\n"), let head = json(report[..<cut]), head["bundleID"] as? String == "local.daptimizer", head["bug_type"] as? String == "309", let body = json(report[cut...]) else { return nil }
        let kind = body["exception"] as? [String: Any] ?? [:], threads = body["threads"] as? [[String: Any]] ?? [], at = body["faultingThread"] as? Int ?? 0
        let images = (body["usedImages"] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? "?" }
        let frames = body["lastExceptionBacktrace"] as? [[String: Any]] ?? (threads.indices.contains(at) ? threads[at]["frames"] as? [[String: Any]] : nil) ?? []
        let places = frames.prefix(12).map { f in
            let image = (f["imageIndex"] as? Int).flatMap { images.indices.contains($0) ? images[$0] : nil } ?? "?"
            return image + " " + (f["symbol"] as? String ?? "+\(f["imageOffset"] as? Int ?? 0)")
        }
        return ([[kind["type"], kind["signal"]].compactMap { $0 as? String }.joined(separator: " "), "Version \(head["app_version"] as? String ?? "unknown")"] + places).joined(separator: "\n")
    }
}

/// Offers to report a crash the next time the app opens.
struct CrashAlert: ViewModifier {
    @State private var crash: String?
    func body(content: Content) -> some View {
        content.task { crash = await Bugs.crashed() }
            .alert("DAPtimizer closed unexpectedly", isPresented: Binding(get: { crash != nil }, set: { if !$0 { crash = nil } }), presenting: crash) { c in
                Button("Report") { Bugs.report(crash: c) }
                Button("Not Now", role: .cancel) {}
            } message: { _ in Text("A report helps get this fixed. It opens on GitHub in your browser, and you can read it before you post it. Reports are public, and you need a free GitHub account.") }
    }
}

extension View {
    /// The message for everything that fails, with a way to report it.
    func wentWrong(_ error: Binding<String?>) -> some View {
        alert("Something went wrong", isPresented: Binding(get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } }), presenting: error.wrappedValue) { text in
            Button("OK") {}.keyboardShortcut(.defaultAction)
            Button("Report a Problem") { Bugs.report(text) }
        } message: { Text($0) }
    }
}
