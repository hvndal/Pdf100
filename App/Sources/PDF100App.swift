import SwiftUI

@main struct PDF100App: App {
    @State private var app = AppModel()
    var body: some Scene { WindowGroup { RootView().environment(app).tint(Theme.crimson).preferredColorScheme(LaunchFlags.isDark ? .dark : nil) } }
}
