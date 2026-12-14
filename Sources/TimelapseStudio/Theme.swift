import SwiftUI
import TimelapseCore

extension Color {
    /// Used only for selection, keyframes, the corrected curve, the playhead and Export.
    static let amber = Color(red: 1, green: 0x9F / 255, blue: 0x0A / 255)
    static let viewer = Color(white: 0.045)
    static let lane = Color(white: 0.088)
    static let hairline = Color.white.opacity(0.09)
}

extension Int { var grouped: String { formatted(.number) } }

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
