import SwiftUI

@main
struct CardTallyApp: App {
    @State private var store = GameStore(directory: GameStore.defaultDirectory)

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(store)
        }
    }
}
