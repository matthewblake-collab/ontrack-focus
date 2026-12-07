import SwiftUI

struct SupplementDoseCalculatorView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var resultDose: String

    @State private var vialSize: String = ""
    @State private var vialUnit: DoseUnit = .mg
    @State private var bacWater: String = ""
    @State private var desiredDose: String = ""
    @State private var doseUnit: DoseUnit = .mcg
    @State private var result: CalculationResult? = nil
    @State private var showResult = false

    enum DoseUnit: String, CaseIterable {
        case mcg = "mcg"
        case mg = "mg"
        var toMcg: Double { self == .mcg ? 1.0 : 1000.0 }
    }

    struct CalculationResult {
        let units: Double
        let ml: Double
        let concentrationMcgPerMl: Double
        let concentrationMcgPerUnit: Double
        let totalMcg: Double
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    headerCard
                    step1Card
                    step2Card
                    step3Card
                    calculateButton
                    if showResult, let r = result {
                        resultCard(r)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    Spacer(minLength: 40)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .animation(.spring(response: 0.4, dampingFraction: 0.86), value: showResult)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AuroraBackground())
            .navigationTitle("Dose calculator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                        .tint(Aurora.text)
                }
                // The number pad has no return key and sits over the Calculate button.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { hideKeyboard() }
                        .fontWeight(.semibold)
                        .tint(Aurora.text)
                }
            }
        }
    }

    private var headerCard: some View {
        Text("Enter your vial details to calculate the exact dose to draw.")
            .font(.subheadline)
            .foregroundStyle(Aurora.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 2)
    }

    private var step1Card: some View {
        inputCard(title: "Vial size", step: 1, icon: "cylinder") {
            HStack(spacing: 10) {
                TextField("e.g. 10", text: $vialSize)
                    .keyboardType(.decimalPad)
                    .foregroundStyle(Aurora.text)
                    .auroraField()
                unitPicker($vialUnit)
            }
            hint("Total amount of supplement in the vial")
        }
    }

    private var step2Card: some View {
        inputCard(title: "BAC water added", step: 2, icon: "drop") {
            HStack(spacing: 10) {
                TextField("e.g. 2", text: $bacWater)
                    .keyboardType(.decimalPad)
                    .foregroundStyle(Aurora.text)
                    .auroraField()
                Text("ml")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Aurora.textSecondary)
                    .frame(width: 116)
            }
            hint("How much bacteriostatic water you added")
        }
    }

    private var step3Card: some View {
        inputCard(title: "Desired dose", step: 3, icon: "syringe") {
            HStack(spacing: 10) {
                TextField("e.g. 5", text: $desiredDose)
                    .keyboardType(.decimalPad)
                    .foregroundStyle(Aurora.text)
                    .auroraField()
                unitPicker($doseUnit)
            }
            hint("The dose you want to inject")
        }
    }

    private func unitPicker(_ selection: Binding<DoseUnit>) -> some View {
        AuroraSegmented(options: DoseUnit.allCases.map { (label: $0.rawValue, value: $0) }, selection: selection)
            .frame(width: 116)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Aurora.textSecondary)
    }

    private var calculateButton: some View {
        Button(action: calculate) {
            Text("Calculate")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Aurora.accentInk)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Aurora.accent.opacity(canCalculate ? 1 : 0.45), in: Capsule())
        }
        .buttonStyle(.pressable)
        .disabled(!canCalculate)
        .padding(.top, 4)
    }

    private func inputCard<Content: View>(title: String, step: Int, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Aurora.textSecondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Aurora.text)
                Spacer()
                Text("Step \(step) of 3")
                    .font(.caption)
                    .foregroundStyle(Aurora.textTertiary)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: Aurora.radiusCard)
    }

    private func resultCard(_ r: CalculationResult) -> some View {
        let doseMcg = (Double(desiredDose) ?? 0) * doseUnit.toMcg
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Aurora.accent)
                    .accessibilityHidden(true)
                Text("Result")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Aurora.text)
            }

            HStack(spacing: 0) {
                resultFigure(formatDose(doseMcg), doseLabel(doseMcg))
                figureDivider
                resultFigure(formatUnits(r.units), "units")
                figureDivider
                resultFigure(formatMl(r.ml), "ml")
            }

            VStack(spacing: 10) {
                resultRow(label: "Concentration", value: "\(formatNum(r.concentrationMcgPerMl)) mcg/ml")
                resultRow(label: "Per unit (IU)", value: "\(formatNum(r.concentrationMcgPerUnit)) mcg")
                resultRow(label: "Total in vial", value: "\(formatNum(r.totalMcg)) mcg")
            }
            .padding(.top, 14)
            .overlay(alignment: .top) { Rectangle().fill(Aurora.glassStroke).frame(height: 1) }

            VStack(alignment: .leading, spacing: 4) {
                Text("How this was calculated")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Aurora.textSecondary)
                Text(explanationText(r))
                    .font(.caption)
                    .foregroundStyle(Aurora.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                resultDose = "\(formatDose(doseMcg)) \(doseLabel(doseMcg)) | \(formatUnits(r.units)) units | \(formatMl(r.ml)) ml"
                dismiss()
            } label: {
                Text("Use this dose")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Aurora.text)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Color.white.opacity(0.14), in: Capsule())
                    .overlay(Capsule().strokeBorder(Aurora.glassStroke, lineWidth: 1))
            }
            .buttonStyle(.pressable)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: Aurora.radiusCard)
    }

    private func resultFigure(_ value: String, _ unit: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(unit)
                .font(.subheadline)
                .foregroundStyle(Aurora.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var figureDivider: some View {
        Rectangle().fill(Aurora.glassStroke).frame(width: 1, height: 44)
    }

    private func resultRow(label: String, value: String) -> some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(Aurora.textSecondary)
            Spacer()
            Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(Aurora.text)
        }
    }

    var canCalculate: Bool {
        guard let v = Double(vialSize), let b = Double(bacWater), let d = Double(desiredDose) else { return false }
        return v > 0 && b > 0 && d > 0
    }

    func calculate() {
        guard let vialVal = Double(vialSize),
              let bacVal = Double(bacWater),
              let doseVal = Double(desiredDose) else { return }

        let totalMcg = vialVal * vialUnit.toMcg
        let doseMcg = doseVal * doseUnit.toMcg
        let mcgPerMl = totalMcg / bacVal
        let mcgPerUnit = mcgPerMl / 100.0
        let ml = doseMcg / mcgPerMl
        let units = ml * 100.0

        result = CalculationResult(
            units: units,
            ml: ml,
            concentrationMcgPerMl: mcgPerMl,
            concentrationMcgPerUnit: mcgPerUnit,
            totalMcg: totalMcg
        )
        showResult = true
        hideKeyboard()
    }

    func explanationText(_ r: CalculationResult) -> String {
        let vialMcg = (Double(vialSize) ?? 0) * vialUnit.toMcg
        let bac = Double(bacWater) ?? 0
        let dose = (Double(desiredDose) ?? 0) * doseUnit.toMcg
        return "Vial: \(formatNum(vialMcg)) mcg in \(formatNum(bac)) ml = \(formatNum(r.concentrationMcgPerMl)) mcg/ml. Each unit = \(formatNum(r.concentrationMcgPerUnit)) mcg. To get \(formatNum(dose)) mcg, draw \(formatUnits(r.units)) units (\(formatMl(r.ml)) ml)."
    }

    func formatDose(_ mcg: Double) -> String {
        if mcg >= 1000 {
            let mg = mcg / 1000.0
            if mg == mg.rounded() { return String(format: "%.0f", mg) }
            return String(format: "%.1f", mg)
        }
        if mcg == mcg.rounded() { return String(format: "%.0f", mcg) }
        return String(format: "%.1f", mcg)
    }

    func doseLabel(_ mcg: Double) -> String {
        return mcg >= 1000 ? "mg" : "mcg"
    }

    func formatUnits(_ n: Double) -> String {
        if n >= 10 { return String(format: "%.0f", n) }
        if n >= 1 { return String(format: "%.1f", n) }
        return String(format: "%.2f", n)
    }

    func formatMl(_ n: Double) -> String {
        if n < 0.01 { return String(format: "%.3f", n) }
        return String(format: "%.2f", n)
    }

    func formatNum(_ n: Double) -> String {
        if n == n.rounded() { return String(format: "%.0f", n) }
        return String(format: "%.2f", n)
    }

    func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
