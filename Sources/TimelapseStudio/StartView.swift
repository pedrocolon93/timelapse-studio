import SwiftUI
import TimelapseCore

/// The screen with no project open: a drop zone, the scanned folder's summary, and recent projects.
struct StartView: View {
    @Bindable var model: AppModel
    var isTargeted: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Start a timelapse").font(.largeTitle.bold())
                    Text("Edit in Lightroom, export your photos to a folder, and bring that folder here.").foregroundStyle(.secondary)
                }
                dropZone.tutorialTarget(.openFolder)
                if !model.projects.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Recent projects").font(.title3.bold())
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 16)], alignment: .leading, spacing: 16) {
                            ForEach(model.projects.prefix(12)) { card($0) }
                        }
                    }
                }
            }
            .frame(maxWidth: 940, alignment: .leading)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .background(Color(white: 0.07))
    }

    private var dropZone: some View {
        Group {
            if let s = model.scanning { scanning(s) }
            else if let p = model.pending { summary(p) }
            else { invite }
        }
        .frame(maxWidth: .infinity, minHeight: 250)
        .background(RoundedRectangle(cornerRadius: 14).fill(isTargeted ? Color.amber.opacity(0.1) : .white.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(isTargeted ? Color.amber : .white.opacity(0.18),
                                                                 style: StrokeStyle(lineWidth: 1.5, dash: model.pending == nil ? [7, 5] : [])))
        .animation(.easeOut(duration: 0.15), value: isTargeted)
    }

    private var invite: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.stack").font(.system(size: 36, weight: .light)).foregroundStyle(.secondary)
            Text("Drop a folder of exported photos").font(.title2.weight(.semibold))
            Text("JPEG, TIFF, HEIC or PNG").foregroundStyle(.secondary)
            Button("Choose Folder…") { chooseFolder(model) }.controlSize(.large).padding(.top, 6)
        }
    }

    private func scanning(_ s: (name: String, done: Int, total: Int)) -> some View {
        VStack(spacing: 12) {
            Text(s.name).font(.title3.weight(.semibold))
            ProgressView(value: Double(s.done), total: Double(max(1, s.total))).frame(width: 280)
            Text(s.total == 0 ? "Looking for photos…" : "Checking \(s.done.grouped) of \(s.total.grouped) photos").foregroundStyle(.secondary).monospacedDigit()
        }
    }

    /// What a scanned folder contains, before it becomes a project.
    private func summary(_ p: PendingFolder) -> some View {
        let frames = p.result.frames, first = frames[0]
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.folder.lastPathComponent).font(.title3.weight(.semibold))
                Text((p.folder.path as NSString).abbreviatingWithTildeInPath).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            HStack(alignment: .top, spacing: 36) {
                stat("Frames", frames.count.grouped)
                stat("Size", "\(String(first.width)) × \(String(first.height))")
                stat("Format", first.url.pathExtension.uppercased())
                if let i = p.result.interval { stat("One shot every", Duration.seconds(i).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated, fractionalPart: .show(length: i < 10 && i != i.rounded() ? 1 : 0)))) }
                stat("Length at 24 fps", Duration.seconds(Double(frames.count) / 24).formatted(.time(pattern: .minuteSecond)))
            }
            HStack(spacing: 3) {
                ForEach(0..<12, id: \.self) { k in
                    let f = frames[min(frames.count - 1, k * frames.count / 12)]
                    ThumbView(key: f.cacheKey) { await model.proxies.thumbnail(for: f) }.frame(height: 52)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 6))
            findings(p)
            HStack {
                Button("Cancel") { model.pending = nil }
                Spacer()
                Button { Task { await model.createProject() } } label: { Text("Open in Editor")}
                    .buttonStyle(AmberButton()).keyboardShortcut(.defaultAction)
            }.controlSize(.large)
        }.padding(24)
    }

    /// Duplicates, missing shots and unreadable or odd-sized photos found in the folder.
    @ViewBuilder private func findings(_ p: PendingFolder) -> some View {
        let r = p.result, missing = r.gaps.reduce(0) { $0 + $1.missing }
        VStack(alignment: .leading, spacing: 6) {
            if !r.duplicates.isEmpty {
                Toggle("Leave out \(r.duplicates.count == 1 ? "1 duplicate photo" : "\(r.duplicates.count) duplicate photos")",
                       isOn: Binding(get: { model.pending?.dropDuplicates ?? true }, set: { model.pending?.dropDuplicates = $0 }))
            }
            if missing > 0 { note("\(missing) \(missing == 1 ? "shot seems" : "shots seem") to be missing, so the video may skip a little there.", "exclamationmark.triangle", .yellow) }
            if !r.unreadable.isEmpty { note("\(r.unreadable.count) \(r.unreadable.count == 1 ? "photo" : "photos") can’t be read and will be left out, starting with \(r.unreadable[0]).", "xmark.octagon", .red) }
            if !r.mismatched.isEmpty { note("\(r.mismatched.count) \(r.mismatched.count == 1 ? "photo is" : "photos are") a different size from the rest.", "aspectratio", .yellow) }
            if r.duplicates.isEmpty && missing == 0 && r.unreadable.isEmpty && r.mismatched.isEmpty { note("No missing, duplicate or damaged photos found.", "checkmark.circle", .green) }
        }
    }

    private func note(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label { Text(text) } icon: { Image(systemName: icon).foregroundStyle(color) }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.medium)).monospacedDigit()
        }
    }

    /// A recent project with its cover picture.
    private func card(_ p: Project) -> some View {
        Button { Task { await model.open(p) } } label: {
            VStack(alignment: .leading, spacing: 8) {
                ThumbView(key: p.cover ?? p.id.uuidString) {
                    guard let url = model.coverURL(p) else { return nil }
                    return await model.proxies.thumbnail(key: url.lastPathComponent, url: url, fallback: nil)
                }.aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.name).font(.headline).lineLimit(1)
                    Text("\(p.frameCount.grouped) frames · \(p.modified.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
