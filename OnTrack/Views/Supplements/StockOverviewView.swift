import SwiftUI

struct StockOverviewView: View {
    @ObservedObject var viewModel: SupplementViewModel
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeManager: ThemeManager

    private var lowCount: Int { viewModel.supplements.filter { viewModel.isLowStock($0) }.count }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                AuroraSectionLabel(text: "Stock on hand", trailing: lowCount > 0 ? "\(lowCount) running low" : nil)
                    .padding(.horizontal, 4)
                    .padding(.top, 14)
                ForEach(viewModel.supplements) { supplement in
                    NavigationLink(destination: SupplementDetailView(supplement: supplement, viewModel: viewModel)) {
                        StockRowView(supplement: supplement, isLow: viewModel.isLowStock(supplement))
                    }
                    .buttonStyle(.pressable)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One supplement's stock: name and dose on the left, what is left on the right.
private struct StockRowView: View {
    let supplement: Supplement
    let isLow: Bool

    private static func trimmed(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }

    private var doseLine: String? {
        guard let amount = supplement.doseAmount else { return nil }
        let dose = supplement.doseUnits.map { "\(Self.trimmed(amount))\($0)" } ?? Self.trimmed(amount)
        return "\(dose) per dose"
    }

    var body: some View {
        HStack(spacing: 14) {
            AuroraIconTile(systemName: isLow ? "exclamationmark.triangle.fill" : "shippingbox.fill",
                           color: isLow ? Aurora.warn : Aurora.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(supplement.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                Text(doseLine ?? "No dose set")
                    .font(.system(size: 13))
                    .foregroundStyle(Aurora.textSecondary)
            }
            Spacer(minLength: 8)
            if let qty = supplement.stockQuantity {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Self.trimmed(qty))
                        .font(.system(size: 20, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(isLow ? Aurora.warn : Aurora.text)
                    Text(supplement.stockUnits.map { "\($0) left" } ?? "left")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isLow ? Aurora.warn : Aurora.textTertiary)
                }
            } else {
                Text("Not tracked")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Aurora.textTertiary)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Aurora.textTertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glass()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(isLow ? "Running low" : "")
    }
}
