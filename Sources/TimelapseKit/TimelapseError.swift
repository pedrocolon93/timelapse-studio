import Foundation

/// Problems shown to the user, worded so they say what to do next.
public enum TimelapseError: LocalizedError, Equatable {
    case unreadable(String)
    case missing([String])
    case encoder(String)
    case diskFull(needed: Int, free: Int)
    case empty
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name): "“\(name)” can’t be read. Export it again from Lightroom, or leave it out of the sequence."
        case .missing(let names):
            names.count == 1 ? "“\(names[0])” is no longer in the folder."
                : "\(names.count) photos are no longer in the folder, starting with “\(names[0])”."
        case .encoder(let reason): "The video couldn’t be written. \(reason)"
        case .diskFull(let needed, let free):
            "This export needs about \(needed.formatted(.byteCount(style: .file))), but only \(free.formatted(.byteCount(style: .file))) is free."
        case .empty: "There are no photos to export."
        case .cancelled: "Export cancelled."
        }
    }
}
