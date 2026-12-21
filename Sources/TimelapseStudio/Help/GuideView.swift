import SwiftUI

/// The bundled guide, as headings, paragraphs and lists.
struct GuideView: View {
    var note: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let note {
                    Label(note, systemImage: "info.circle").font(.callout).padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).padding(.bottom, 6)
                }
                ForEach(Array(HelpGuide.markdown.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in row(line) }
            }.padding(14).textSelection(.enabled)
        }
    }

    @ViewBuilder private func row(_ line: String) -> some View {
        if line.hasPrefix("# ") { Text(line.dropFirst(2)).font(.title2.bold()) }
        else if line.hasPrefix("## ") { Text(line.dropFirst(3)).font(.headline).padding(.top, 8).accessibilityAddTraits(.isHeader) }
        else if line.hasPrefix("- ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) { Text("•"); Text(MessageView.markdown(String(line.dropFirst(2)))) }
        } else if !line.isEmpty { Text(MessageView.markdown(line)).fixedSize(horizontal: false, vertical: true) }
    }
}
