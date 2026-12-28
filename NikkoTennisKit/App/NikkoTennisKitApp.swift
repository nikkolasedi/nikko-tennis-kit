import SwiftData
import SwiftUI

@main
struct NikkoTennisKitApp: App {
    private let startup: Result<AppModel, Error>

    init() {
        startup = Result { AppModel(store: try SessionStore()) }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch startup {
                case .success(let model):
                    RootView()
                        .environment(model)
                        .modelContainer(model.store.container)
                case .failure(let error):
                    ContentUnavailableView("Storage couldn't be opened", systemImage: "externaldrive.badge.xmark",
                                           description: Text(error.localizedDescription))
                }
            }
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
        }
    }
}
