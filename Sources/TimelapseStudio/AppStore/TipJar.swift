import Observation
import StoreKit
import SwiftUI

/// The tips offered in the Support window. They are consumable and unlock nothing.
enum Tip: String, CaseIterable {
    case small, large, cake

    /// The App Store product id: the bundle id followed by `.tip.small` and so on.
    func productID(bundleID: String) -> String { "\(bundleID).tip.\(rawValue)" }
    static func productIDs(bundleID: String) -> [String] { allCases.map { $0.productID(bundleID: bundleID) } }
}

/// What the Support window shows.
enum TipState: Equatable {
    case loading, ready, unavailable, buying(String), pending, thanks, failed(String)

    /// How a purchase ended, without StoreKit types, so it can be tested.
    enum Outcome: Equatable { case bought(verified: Bool), pending, cancelled, failed(String) }

    static func after(_ outcome: Outcome) -> TipState {
        switch outcome {
        case .bought(verified: true): .thanks
        case .bought(verified: false): .failed("The App Store couldn’t confirm the purchase. You haven’t been charged twice; try again later.")
        case .pending: .pending
        case .cancelled: .ready
        case .failed(let why): .failed(why)
        }
    }

    var isBusy: Bool { if case .buying = self { true } else { false } }
}

/// Loads the tip products, buys them, and finishes every transaction.
@MainActor @Observable final class TipJar {
    static let shared = TipJar()
    private(set) var products: [Product] = []
    var state = TipState.loading
    @ObservationIgnored private var updates: Task<Void, Never>?

    private var bundleID: String { Bundle.main.bundleIdentifier ?? "com.pedrocolon.timelapsestudio" }

    /// Finishes tips that were interrupted, or approved later through Ask to Buy. Called once at launch.
    func listen() {
        guard updates == nil else { return }
        updates = Task {
            for await result in StoreKit.Transaction.unfinished { await finish(result) }
            for await result in StoreKit.Transaction.updates { await finish(result) }
        }
    }

    /// Fetches the products with their localized prices, cheapest first.
    func load() async {
        guard products.isEmpty else { if state == .loading { state = .ready }; return }
        do {
            products = try await Product.products(for: Tip.productIDs(bundleID: bundleID)).sorted { $0.price < $1.price }
            state = products.isEmpty ? .unavailable : .ready
        } catch { state = .unavailable }
    }

    /// Buys one tip with SwiftUI's purchase action, which shows the App Store sheet on the right window.
    func buy(_ product: Product, with purchase: PurchaseAction) async {
        guard !state.isBusy else { return }
        state = .buying(product.id)
        do {
            switch try await purchase(product) {
            case .success(let result):
                if case .verified(let transaction) = result { await transaction.finish() }
                state = .after(.bought(verified: result.isVerified))
            case .pending: state = .after(.pending)
            case .userCancelled: state = .after(.cancelled)
            @unknown default: state = .ready
            }
        } catch { state = .after(.failed(error.localizedDescription)) }
    }

    private func finish(_ result: VerificationResult<StoreKit.Transaction>) async {
        guard case .verified(let transaction) = result else { return }
        await transaction.finish()
        if state == .pending { state = .thanks }
    }
}

private extension VerificationResult {
    var isVerified: Bool { if case .verified = self { true } else { false } }
}
