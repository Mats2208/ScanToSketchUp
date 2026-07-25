import SwiftUI

/// The app shell: each tab is its own `NavigationStack`, behind the native iOS 26
/// Liquid Glass tab bar (floating, translucent — the premium default). Detail
/// screens hide the bar with `.toolbar(.hidden, for: .tabBar)`.
struct RootTabView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.selectedTab) {
            NavigationStack { HomeView() }
                .tabItem { Label("Inicio", systemImage: "house.fill") }
                .tag(AppModel.Tab.home)

            NavigationStack { LibraryView() }
                .tabItem { Label("Biblioteca", systemImage: "square.stack.3d.up.fill") }
                .tag(AppModel.Tab.library)

            NavigationStack { CloudView() }
                .tabItem { Label("Nube", systemImage: "cloud.fill") }
                .tag(AppModel.Tab.cloud)

            NavigationStack { ProfileView() }
                .tabItem { Label("Ajustes", systemImage: "slider.horizontal.3") }
                .tag(AppModel.Tab.profile)
        }
        .tint(AppColor.accent)
    }
}
