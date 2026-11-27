import SwiftUI
import BrowTracking

@main struct Lab: App {
    var body: some Scene { WindowGroup { Screen() } }
}
private struct CameraSurface: UIViewRepresentable {
    let camera: BrowCamera
    func makeUIView(context: Context) -> BrowCamera { camera }
    func updateUIView(_ view: BrowCamera, context: Context) {}
}
private struct Screen: View {
    @State private var camera = BrowCamera()
    @State private var status = "Starting"
    @State private var zoomed = false
    @State private var spots = false
    @Environment(\.scenePhase) var phase
    var body: some View {
        VStack {
            CameraSurface(camera:camera)
            Text(status).font(.caption.monospacedDigit())
            HStack {
                Button("Refit") { camera.recalibrate() }
                Button("Zoom left") {
                    zoomed.toggle(); camera.activeSide = zoomed ? .left : nil
                    camera.zoom = zoomed ? 2 : 1
                }
                Button("Strays") { spots.toggle(); camera.enableStrayFinder(spots) }
                Button("Lifted") { camera.style(.lifted,left:.init(),right:.init()) }
            }.buttonStyle(.bordered)
        }
        .onAppear {
            camera.onUpdate = { result in
                let residual = result.residualPixels.map { $0.map { String(format:"%.1f",$0) } ?? "–" }.joined(separator:" / ")
                status = "\(result.state)  \(Int(result.progress*100))%  error px \(residual)"
            }
            camera.start()
        }
        .onChange(of:phase) { _, phase in
            if phase == .active { camera.start() } else if phase == .background { camera.stop() }
        }
        .onDisappear { camera.stop(); camera.onUpdate = nil }
    }
}

