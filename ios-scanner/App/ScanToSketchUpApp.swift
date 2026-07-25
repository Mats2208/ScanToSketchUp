import SwiftUI

@main
struct ScanToSketchUpApp: App {
    @State private var model = AppModel()

    var body: some SwiftUI.Scene {
        WindowGroup {
            @Bindable var model = model
            RootTabView()
                .tint(AppColor.accent)
                .environment(model)
                .fullScreenCover(isPresented: $model.showOnboarding) {
                    OnboardingView { model.completeOnboarding() }
                }
        }
    }
}
