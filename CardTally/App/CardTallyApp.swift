import SwiftUI

@main
struct CardTallyApp: App {
    @State private var store: GameStore
    @State private var host: ShareHost
    @State private var guest: ShareGuest
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = GameStore(directory: GameStore.defaultDirectory)
        _store = State(initialValue: store)
        _host = State(initialValue: ShareHost(store: store))
        _guest = State(initialValue: ShareGuest(store: store))
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(store)
                .environment(host)
                .environment(guest)
        }
        .onChange(of: scenePhase, initial: true) {
            // iOS suspends the app soon after it leaves the screen, so stop listening first and start again on return.
            switch scenePhase {
            case .active:
                host.resume()
                guest.resume()
            case .background:
                host.pause()
                guest.pause()
            default: break
            }
        }
    }
}
