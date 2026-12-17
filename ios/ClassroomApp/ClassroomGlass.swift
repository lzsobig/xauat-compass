import SwiftUI

extension View {
    @ViewBuilder
    func classroomTabs() -> some View {
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }

    @ViewBuilder
    func classroomScrollingTitle() -> some View {
        #if CLASSROOM_IOS27_SDK
        if #available(iOS 27.0, *) {
            toolbarMinimizeBehavior(.onScrollDown, for: .navigationBar)
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func classroomAction(tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                buttonStyle(.glassProminent).buttonBorderShape(.capsule).tint(tint)
            } else {
                buttonStyle(.glass).buttonBorderShape(.capsule)
            }
        } else if let tint {
            buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(tint)
        } else {
            buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
    }

    @ViewBuilder
    func classroomPlayerSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}
