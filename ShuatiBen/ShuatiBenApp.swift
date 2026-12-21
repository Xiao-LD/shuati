import SwiftUI

@main
struct ShuatiBenApp: App {
    @StateObject private var store: AppStore
    @StateObject private var sync: SyncEngine

    init() {
        let store = AppStore()
        _store = StateObject(wrappedValue: store)
        _sync = StateObject(wrappedValue: SyncEngine(store: store))
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .environmentObject(sync)
                .tint(Theme.accent)
        }
    }
}
