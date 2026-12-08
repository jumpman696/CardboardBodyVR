import SwiftUI
import SceneKit
import ARKit

@main
struct CardboardBodyVRApp: App {
    var body: some Scene {
        WindowGroup {
            HeadsetView().ignoresSafeArea()
        }
    }
}

enum VRMode { case passthrough, pureVR, phoneAR }

struct HeadsetView: View {
    @StateObject private var core = VRCore()
    var body: some View {
        ZStack {
            if core.mode == .phoneAR {
                DistortedEyeView(core: core, eyeOffset: 0, distort: false)
            } else {
                HStack(spacing: 0) {
                    DistortedEyeView(core: core, eyeOffset: -0.032, distort: true)
                    DistortedEyeView(core: core, eyeOffset: 0.032, distort: true)
                }
            }
            if core.mode != .phoneAR {
                HStack(spacing: 0) {
                    GazeReticle(pinching: core.isPinching, hovering: core.hoveredID != nil)
                    GazeReticle(pinching: core.isPinching, hovering: core.hoveredID != nil)
                }.allowsHitTesting(false)
            }
        }
        .onTapGesture { core.triggerSelect() }
        .onAppear { core.start() }
    }
}

struct GazeReticle: View {
    let pinching: Bool
    let hovering: Bool
    var body: some View {
        ZStack {
            Circle()
                .stroke(pinching ? Color.green : (hovering ? Color.cyan : Color.white.opacity(0.8)), lineWidth: 2.5)
                .frame(width: hovering ? 24 : 14, height: hovering ? 24 : 14)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
