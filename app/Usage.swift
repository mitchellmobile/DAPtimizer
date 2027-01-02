import SwiftUI

/// Tells which features are used, only after the person said yes. usage.json lists every name that can be sent, and usage.py sends it.
@MainActor @Observable
final class Usage {
    static let shared = Usage()
    static let question = "Share which features you use?"
    static let what = "DAPtimizer can send the name of a feature when you use it, such as Sync, with the app's version and your system. Aptabase, the service that counts them, works out your country and region from your internet address. Songs, artists, files and folders are never sent."

    /// Nil until the person has answered.
    var share = UserDefaults.standard.object(forKey: "shareUsage") as? Bool { didSet { UserDefaults.standard.set(share, forKey: "shareUsage") } }
    var asking = false
    let available: Bool
    private let features: Set<String>
    private let session = UUID().uuidString  // a new one each time the app opens, never saved

    private init() {
        struct Known: Decodable { let key: String; let features: [String: String] }
        let known = Bundle.main.resourceURL.flatMap { try? Data(contentsOf: $0.appendingPathComponent("usage.json")) }.flatMap { try? JSONDecoder().decode(Known.self, from: $0) }
        features = Set(known?.features.keys.map { $0 } ?? [])
        available = known != nil && (known?.key != "" || ProcessInfo.processInfo.environment["DAPTIMIZER_TEST_USAGE"] != nil)
    }

    func answer(_ yes: Bool) {
        let first = yes && share != true
        share = yes; asking = false
        if first { note("open") }
    }

    /// A program of the engine did what it was asked. `last` is the last thing it said.
    func ran(_ script: String, _ args: [String], _ last: String) {
        guard let what = args.first(where: { $0 != "--app" }), !["edits", "exists", "there"].contains(last) else { return }  // only a preview or a question
        note("\(script) \(what)")
    }

    func note(_ feature: String) {
        guard available, share == true, features.contains(feature) else { return }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        Task { _ = await launch("usage.py", session, [feature, version], started: { _ in }) { _, _ in } }
    }
}

/// Asks once, after the guide and whatever else is open.
struct UsageQuestion: ViewModifier {
    let free: Bool
    func body(content: Content) -> some View {
        let u = Usage.shared
        content
            .onAppear { u.note("open") }
            .task(id: free) {
                guard free, u.available, u.share == nil, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                u.asking = true
            }
            .background {  // a view of its own, because a view shows only one alert
                Color.clear.alert(Usage.question, isPresented: Binding(get: { u.asking }, set: { if !$0 { u.asking = false } })) {
                    Button("Share") { u.answer(true) }
                    Button("Don't Share", role: .cancel) { u.answer(false) }.keyboardShortcut(.defaultAction)  // Return never says yes by accident
                } message: { Text(Usage.what + " You can change this in Settings.") }
            }
    }
}
