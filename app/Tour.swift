import SwiftUI

/// The guide shown the first time the app opens. It walks through the real window, one part at a time.
@MainActor @Observable
final class Tour {
    static let shared = Tour()
    struct Step { let spot: String?; let title, text, icon: String; var page: Filter? }

    var at: Int?
    var spots: [String: CGRect] = [:]
    private var before: Filter?

    let steps: [Step] = [
        Step(spot: nil, title: "Welcome to DAPtimizer", text: "It gets your music ready for your player: covers that fit its screen, cleaner artist names and even volume. This guide takes about a minute, and nothing changes while you're in it.", icon: "hand.wave"),
        Step(spot: "player", title: "Set up your DAP", text: "Give your player a name and pick its company, then its model. If you have more than one, open this menu to add another or switch between them. The app remembers their settings and music, and fits songs to each one as it copies them. For the Q2, M1 Plus and DAP Neo, it can also install another firmware: click Flash, then follow the picture or the steps to start it on the player.", icon: "headphones", page: .all),
        Step(spot: "folder", title: "Choose your music folder", text: "This is your library, on this Mac or another drive. Don't pick the player itself. To change it later, open Music location in the sidebar.", icon: "folder", page: .gather),
        Step(spot: "page", title: "Music in several places?", text: "If your songs are spread over different folders and drives, the rest of this page finds them and copies them into one tidy folder. The originals stay where they are. Skip it if your music is already together.", icon: "tray.and.arrow.down", page: .gather),
        Step(spot: "page", title: "Choose what gets optimized", text: "Covers, artist names and tags are set for each DAP. Looking for missing covers and volume are for your whole library. The usual choices are already on, so you can leave it as it is and come back later.", icon: "slider.horizontal.3", page: .options),
        Step(spot: "albums", title: "Check your music", text: "Music health shows every album. The tiles count what needs work, what's ready and what isn't included; click one to see only those, and sort by album title or artist name. Click an album to see what it needs, with every song and its current tags, and press Esc to close that. Choose Cover lets you pick another cover or use your own picture, Edit Details changes titles, artists and other tags, and Combine Discs joins the discs of one album.", icon: "waveform.path.ecg", page: .all),
        Step(spot: "bar", title: "Optimize", text: "When albums need work, a Review Changes button appears here. It lists what will change in each album, and nothing happens until you click Apply. Optimizing resizes covers, finds missing ones and levels the volume. The sound itself isn't changed, and Undo Last Run puts everything back.", icon: "wand.and.stars", page: .all),
        Step(spot: "sidebar", title: "Your artists", text: "Click an artist to see their covers and every song. Click Library maintenance, Playlists or Artists to fold that part away. Drag an artist or an album onto another artist here to change who it's listed under. You can also right-click and choose Change Artist.", icon: "hand.draw", page: .all),
        Step(spot: "page", title: "Make playlists", text: "Let the app pick songs by artist or broad genre, from hits to deep cuts, or build your own: drag songs, albums or artists onto New playlist in the sidebar. You can also right-click them, or import a list. Sync to Player puts one on your player.", icon: "music.note.list", page: .newPlaylist),
        Step(spot: "options", title: "Sync to your player", text: "Sync DAP is at the top left, under your DAP. Connect the player or its card and say which DAP it's for. After that, the app loads that DAP by itself. Choose what to copy and click Check the Card. You see every change before anything is copied. Format Card erases a card so you can start fresh, and tells you first what's on it. DAP music and DAP playlists, under it, show what's on your player and what isn't. Tick several playlists there to sync them together.", icon: "arrow.triangle.2.circlepath", page: .sync),
        Step(spot: "switches", title: "Three switches for each player", text: "Track what's synced remembers what's on your DAP, for DAP music and DAP playlists. Sync automatically starts when you connect it. Bring music in copies songs from the player to your library. Set each one the way you like.", icon: "switch.2", page: .sync),
        Step(spot: nil, title: "Make it yours", text: "Click the gear at the top right to choose how the app looks: Modern, Material You or Original, on a light or dark page, in colors you like.", icon: "gearshape"),
        Step(spot: nil, title: "You're ready", text: "Start by setting up your DAP and choosing your music folder. To see this again, open the Help menu and choose Show the Guide.", icon: "checkmark.circle"),
    ]

    func start(_ store: Store) { guard at == nil else { return }; before = store.filter; go(0, store) }

    func go(_ n: Int, _ store: Store) {
        guard steps.indices.contains(n) else { return end(store) }
        if let p = steps[n].page { store.filter = p }
        withAnimation(.easeInOut(duration: 0.25)) { at = n }
    }

    func end(_ store: Store) {
        UserDefaults.standard.set(true, forKey: "guideSeen")
        withAnimation { at = nil }
        store.filter = before ?? .all
    }
}

struct Spot: ViewModifier {
    let id: String
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Tour.shared.spots[id] = $0 }
    }
}
extension View { func spot(_ id: String) -> some View { modifier(Spot(id: id)) } }

struct TourView: View {
    let store: Store
    private var tour: Tour { .shared }
    private let width: CGFloat = 340

    var body: some View {
        if let n = tour.at {
            let step = tour.steps[n]
            GeometryReader { g in
                let origin = g.frame(in: .global).origin
                let hole = step.spot.flatMap { tour.spots[$0] }.map { $0.offsetBy(dx: -origin.x, dy: -origin.y).intersection(CGRect(origin: .zero, size: g.size)) }.flatMap { $0.width > 4 && $0.height > 4 ? $0.insetBy(dx: -4, dy: -4) : nil }
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.66)
                        .overlay(alignment: .topLeading) {
                            if let h = hole { RoundedRectangle(cornerRadius: 12).frame(width: h.width, height: h.height).offset(x: h.minX, y: h.minY).blendMode(.destinationOut) }
                        }
                        .compositingGroup().contentShape(Rectangle()).onTapGesture {}  // keeps clicks away from the app below
                        .accessibilityHidden(true)
                    if let h = hole { Box(12).stroke(Color.amber, lineWidth: 2).frame(width: h.width, height: h.height).offset(x: h.minX, y: h.minY).allowsHitTesting(false) }
                    card(n, step).frame(width: width).position(place(hole, g.size))
                }
            }
            .ignoresSafeArea()
            .transition(.opacity)
        }
    }

    /// Beside the part it talks about, wherever there's room.
    func place(_ hole: CGRect?, _ s: CGSize) -> CGPoint {
        let half = CGSize(width: width / 2, height: 125), gap: CGFloat = 18
        guard let h = hole else { return CGPoint(x: s.width / 2, y: s.height / 2) }
        let y = min(max(h.midY, half.height + 20), s.height - half.height - 20)
        if h.maxX + gap + width + 12 < s.width { return CGPoint(x: h.maxX + gap + half.width, y: y) }
        if h.minX - gap - width - 12 > 0 { return CGPoint(x: h.minX - gap - half.width, y: y) }
        if h.minY - gap - 250 > 0 { return CGPoint(x: h.midX, y: h.minY - gap - half.height) }
        return CGPoint(x: h.midX, y: h.midY)
    }

    func card(_ n: Int, _ step: Tour.Step) -> some View {
        let last = n == tour.steps.count - 1
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: step.icon).font(.ui(size: 18)).foregroundStyle(warm).frame(width: 26)
                Text(step.title).font(.ui(size: 16))
            }
            Text(step.text).font(.ui(size: 15)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Text("\(n + 1) of \(tour.steps.count)").font(.ui(size: 13.5)).foregroundStyle(.quiet).monospacedDigit()
                Spacer()
                if !last { Button("Skip") { tour.end(store) }.buttonStyle(.plain).foregroundStyle(.quiet).keyboardShortcut(.cancelAction) }
                if n > 0 { Button("Back") { tour.go(n - 1, store) } }
                Button(last ? "Done" : n == 0 ? "Start" : "Next") { tour.go(n + 1, store) }.buttonStyle(WarmButton()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .background(Color.raised, in: Box(14))
        .overlay { Box(14).stroke(Color.veil(0.12)) }
        .shadow(color: .shade(0.5), radius: 24, y: 8)
        .accessibilityElement(children: .contain).accessibilityLabel("Guide")
    }
}
