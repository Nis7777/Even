import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var model = model
        ZStack {
            Theme.cream.ignoresSafeArea()
            // One camera surface for the whole app; screens draw their controls over it.
            CameraSurface(camera: model.camera.camera)
                .ignoresSafeArea()
                .opacity(model.route.usesCamera ? 1 : 0)
                .accessibilityHidden(true)
            screen
                .transition(.opacity)
                .id(routeKey)
            if phase != .active {
                // Cover the camera preview in the app switcher.
                Theme.cream.ignoresSafeArea()
                    .accessibilityHidden(true)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: routeKey)
        .sheet(item: $model.paywall, onDismiss: { model.paywallFinished(purchased: false) }) { context in
            PaywallView(context: context)
                .interactiveDismissDisabled(false)
        }
        .sheet(isPresented: $model.showSettings) { SettingsView() }
        .sheet(item: $model.exportRequest) { request in
            ExportSheet(request: request) { model.exportRequest = nil }
        }
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.text))
        }
        .tint(Theme.roseText)
        .preferredColorScheme(.light)
    }

    private var routeKey: String { String(describing: model.route) }

    @ViewBuilder private var screen: some View {
        switch model.route {
        case .welcome: WelcomeView()
        case .permissionDenied: PermissionDeniedView()
        case .unsupported: UnsupportedView()
        case .scan: ScanView()
        case .score: ScoreView()
        case .quiz(let next): QuizView(next: next)
        case .map: BrowMapView()
        case .picker: ShapePickerView()
        case .mirror: MirrorView()
        case .home: HomeView()
        case .touchUp: TouchUpView()
        case .growOut: GrowOutView()
        case .salonCapture: SalonCaptureView()
        case .diary: DiaryView()
        }
    }
}
