import StoreKit
import SwiftUI

/// The tip jar. Timelapse Studio is free and complete; tips only say thanks.
struct SupportView: View {
    @State private var jar = TipJar.shared
    @Environment(\.purchase) private var purchase

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Support Timelapse Studio", systemImage: "cup.and.saucer.fill").font(.title3.weight(.semibold))
            Text("Timelapse Studio is free, with every feature included. If it saved you some time, you can buy me a coffee. A tip unlocks nothing and is never asked for again.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            switch jar.state {
            case .loading: ProgressView().frame(maxWidth: .infinity)
            case .unavailable: Text("Tips aren’t available right now. Check your internet connection, or try again later.").foregroundStyle(.secondary)
            default: tips
            }
            status
        }
        .padding(20)
        .frame(width: 440)
        .task { await jar.load() }
    }

    private var tips: some View {
        VStack(spacing: 8) {
            ForEach(jar.products) { product in
                HStack {
                    VStack(alignment: .leading) {
                        Text(product.displayName)
                        if !product.description.isEmpty { Text(product.description).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if jar.state == .buying(product.id) { ProgressView().controlSize(.small) }
                    Button(product.displayPrice) { Task { await jar.buy(product, with: purchase) } }
                        .disabled(jar.state.isBusy)
                        .accessibilityLabel("Tip \(product.displayPrice) for \(product.displayName)")
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch jar.state {
        case .thanks: Label("Thank you! That means a lot.", systemImage: "heart.fill").foregroundStyle(.pink)
        case .pending: Label("Waiting for approval. The tip goes through once it’s approved.", systemImage: "clock").foregroundStyle(.secondary)
        case .failed(let why): Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.yellow)
        default: EmptyView()
        }
    }
}

/// Settings: assistant access, and the tip jar.
struct SettingsView: View {
    let problem: String?
    var body: some View {
        TabView {
            AssistantSettings(problem: problem).tabItem { Label("Assistants", systemImage: "sparkles") }
            SupportView().tabItem { Label("Support", systemImage: "heart") }
        }
    }
}
