import SwiftUI
import TimelapseCore

/// The app's few colours.
extension Color {
    /// Used only for selection, keyframes, the corrected curve, the playhead and Export.
    static let amber = Color(red: 1, green: 0x9F / 255, blue: 0x0A / 255)
    static let viewer = Color(white: 0.045)
    static let lane = Color(white: 0.088)
    static let hairline = Color.white.opacity(0.09)
}

/// Formatting shared across the app.
extension Int { var grouped: String { formatted(.number) } }

/// Display text for choices in the export sheet and inspector.
extension Codec {
    var detail: String {
        switch self {
        case .proRes422HQ: "Best for more editing"
        case .proRes4444: "Highest quality, largest"
        case .hevc10: "Small and sharp, for sharing"
        case .h264: "Plays everywhere"
        }
    }
}
/// Labels for pickers.
extension OutputSize { var label: String { "\(name) · \(width) × \(height)" } }
extension RampCurve { var label: String { rawValue.capitalized } }
extension PanEasing {
    var label: String {
        switch self {
        case .linear: "Linear"
        case .easeIn: "Ease in"
        case .easeOut: "Ease out"
        case .easeInOut: "Ease in and out"
        }
    }
}

/// A small picture that loads in the background.
struct ThumbView: View {
    let key: String
    let load: () async -> NSImage?
    @State private var image: NSImage?

    var body: some View {
        Color.white.opacity(0.05)
            .overlay { if let image { Image(nsImage: image).resizable().scaledToFill() } }
            .clipped()
            .task(id: key) { if let new = await load(), !Task.isCancelled { image = new } }
    }
}

/// The main action of a screen. Stays amber and readable when the window is in the background.
struct AmberButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.fontWeight(.medium).foregroundStyle(.black).padding(.horizontal, 14).frame(height: 28)
            .background(Color.amber.opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: 7))
            .opacity(isEnabled ? 1 : 0.4)
    }
}
