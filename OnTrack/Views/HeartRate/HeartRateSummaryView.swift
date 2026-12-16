import SwiftUI
import HealthKit

/// Shown when a workout ends, and again when it is opened from the workouts list: time,
/// average, peak, then the Detailed Breakdown (heart rate over the zone bands, time in each zone). Every finished
/// workout is already kept in the list; saving to Apple Health is the person's choice.
struct HeartRateSummaryView: View {
    let summary: HeartRateWorkoutSummary
    /// Opened from the workouts list (pushed), rather than just after the workout.
    var isReview = false
    @Environment(\.dismiss) private var dismiss
    @State private var store = HeartRateWorkoutStore.shared
    @State private var activity: HKWorkoutActivityType = .highIntensityIntervalTraining
    @State private var saving = false
    @State private var errorMessage: String?
    @State private var shareImage: UIImage?
    @State private var confirmDelete = false

    private var stored: StoredHeartRateWorkout? { store.workout(id: summary.id) }
    private var saved: Bool { stored?.savedToHealthAt != nil }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 4) {
                    Text(isReview ? (stored?.activityName ?? "Workout") : "Workout done")
                        .scaledFont(size: 20, weight: .bold)
                        .foregroundStyle(Aurora.text)
                    Text("\(summary.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) • \(HeartRateDetailedBreakdown.durationText(summary.duration))")
                        .scaledFont(size: 13)
                        .foregroundStyle(Aurora.textSecondary)
                }
                .padding(.horizontal, 56)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) { shareButton }
                .padding(.top, isReview ? 8 : 28)

                HeartRateDetailedBreakdown(summary: summary)

                saveSection
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .task {
            store.loadIfNeeded()
            shareImage = HeartRateShareCard.render(summary)
        }
        .confirmationDialog("Delete this workout?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete workout", role: .destructive) {
                store.delete(id: summary.id)
                HeartRateSession.shared.lastSummary = nil
                dismiss()
            }
        } message: {
            Text(saved ? "It comes off this list. The copy in Apple Health stays." : "It comes off this list and can't be brought back.")
        }
    }

    /// Sends a picture of the workout and a line about it to Messages, socials, mail and so on.
    @ViewBuilder
    private var shareButton: some View {
        let message = HeartRateShareCard.message(for: summary)
        let label = Image(systemName: "square.and.arrow.up")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Aurora.text)
            .offset(y: -1)
            .glassCircle()
        if let shareImage {
            let picture = Image(uiImage: shareImage)
            ShareLink(item: picture, subject: Text("Workout"), message: Text(message),
                      preview: SharePreview("Workout", image: picture)) { label }
                .buttonStyle(.pressable)
                .accessibilityLabel("Share workout")
        } else {
            ShareLink(item: message) { label }
                .buttonStyle(.pressable)
                .accessibilityLabel("Share workout")
        }
    }

    @ViewBuilder
    private var saveSection: some View {
        if saved {
            HStack(spacing: 10) {
                AuroraTick(isOn: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Saved to Apple Health")
                        .scaledFont(size: 17, weight: .semibold)
                        .foregroundStyle(Aurora.text)
                    Text(isReview ? "As \(stored?.activityName ?? "a workout"), with its heart rate." : "It will show under My progress as a Health workout to log.")
                        .scaledFont(size: 13)
                        .foregroundStyle(Aurora.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .glass()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("What kind of workout?")
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Aurora.textSecondary)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(HeartRateHealthWriter.activityTypes, id: \.name) { option in
                            let isOn = option.type == activity
                            Button { activity = option.type } label: {
                                Text(option.name)
                                    .scaledFont(size: 15, weight: .semibold)
                                    .foregroundStyle(isOn ? Aurora.text : Aurora.textSecondary)
                                    .padding(.horizontal, 14).padding(.vertical, 9)
                                    .background(Capsule().fill(Color.white.opacity(isOn ? 0.2 : 0.07)))
                                    .overlay(Capsule().strokeBorder(Aurora.glassStroke, lineWidth: isOn ? 0 : 1))
                            }
                            .buttonStyle(.pressable)
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let errorMessage {
                Text(errorMessage)
                    .scaledFont(size: 14)
                    .foregroundStyle(Aurora.warn)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                Task { await save() }
            } label: {
                HStack(spacing: 8) {
                    if saving { ProgressView().tint(Aurora.accentInk) }
                    Text(saving ? "Saving…" : "Save to Apple Health")
                }
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(Aurora.accentInk)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Aurora.accent))
            }
            .buttonStyle(.pressable)
            .disabled(saving)
        }

        if isReview {
            Button("Delete workout", role: .destructive) { confirmDelete = true }
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(Aurora.danger)
                .frame(maxWidth: .infinity, minHeight: 44)
        } else {
            VStack(spacing: 2) {
                Button(saved ? "Done" : "Close") {
                    HeartRateSession.shared.lastSummary = nil
                    HeartRateSession.shared.autoEndedSummary = nil
                    dismiss()
                }
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(saved ? Aurora.text : Aurora.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                Text("It's kept in Workouts on the Wellbeing tab either way.")
                    .scaledFont(size: 13)
                    .foregroundStyle(Aurora.textTertiary)
            }
        }
    }

    private func save() async {
        saving = true
        errorMessage = nil
        do {
            try await HeartRateHealthWriter.save(summary, as: activity)
            let name = HeartRateHealthWriter.activityTypes.first { $0.type == activity }?.name ?? "Workout"
            if store.workout(id: summary.id) == nil { store.add(summary) }
            store.markSavedToHealth(id: summary.id, activityName: name)
            HeartRateSession.shared.lastSummary = nil
            HeartRateSession.shared.autoEndedSummary = nil
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "Couldn't save to Apple Health. Try again."
        }
        saving = false
    }
}

/// Max heart rate and the strap. Zones are shares of the max, so this sets them all.
struct HeartRateSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var session = HeartRateSession.shared
    @State private var monitor = HeartRateMonitor.shared
    @State private var age: Int = HeartRateSession.shared.age ?? 40
    @State private var confirmForget = false
    @State private var body_ = HeartRateBodyStore.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Stepper(value: $age, in: 12...90) {
                        HStack {
                            Text("Age").foregroundStyle(Aurora.text)
                            Spacer()
                            Text("\(age)").monospacedDigit().foregroundStyle(Aurora.textSecondary)
                        }
                    }
                    .onChange(of: age) { _, newAge in session.setAge(newAge) }

                    Stepper(value: $session.maxHeartRate, in: HeartRateMax.plausibleRange) {
                        HStack {
                            Text("Max heart rate").foregroundStyle(Aurora.text)
                            Spacer()
                            Text("\(session.maxHeartRate) bpm").monospacedDigit().foregroundStyle(Aurora.textSecondary)
                        }
                    }
                } header: {
                    Text("Your zones")
                } footer: {
                    Text("Setting your age estimates your max (208 minus 0.7 × age). If you know your real max, set it directly. It also goes up on its own when you go past it in a workout.")
                }
                .listRowBackground(Aurora.glassFill)

                Section {
                    Stepper(value: Binding(get: { body_.weightKg ?? 80 },
                                           set: { body_.weightKg = $0; body_.markSetByHand() }),
                            in: 30...250, step: 0.5) {
                        HStack {
                            Text("Weight").foregroundStyle(Aurora.text)
                            Spacer()
                            Text(body_.weightKg.map { String(format: "%.1f kg", $0) } ?? "Not set")
                                .monospacedDigit().foregroundStyle(Aurora.textSecondary)
                        }
                    }
                    Picker(selection: Binding(get: { body_.sex },
                                              set: { body_.sex = $0; body_.markSetByHand() })) {
                        ForEach(BodySex.allCases, id: \.self) { Text($0.label).tag($0) }
                    } label: {
                        Text("Sex").foregroundStyle(Aurora.text)
                    }
                    .tint(Aurora.textSecondary)
                } header: {
                    Text("Calories")
                } footer: {
                    Text("Calories are worked out from your heart rate, age, weight and sex, the way Myzone, Polar and Garmin do it. Filled in from Apple Health when it has them.")
                }
                .listRowBackground(Aurora.glassFill)

                Section {
                    ForEach(HeartRateZone.allCases.reversed().filter { $0 != .rest }) { zone in
                        HStack(spacing: 12) {
                            Circle().fill(zone.color).frame(width: 10, height: 10)
                            Text("\(zone.shortLabel) · \(zone.name)").foregroundStyle(Aurora.text)
                            Spacer()
                            Text("\(zone.lowerBPM(maxHeartRate: session.maxHeartRate))+ bpm")
                                .monospacedDigit()
                                .foregroundStyle(Aurora.textSecondary)
                        }
                    }
                }
                .listRowBackground(Aurora.glassFill)

                Section {
                    Toggle(isOn: $session.autoStartEnabled) {
                        Text("Start workouts automatically").foregroundStyle(Aurora.text)
                    }
                    .tint(Aurora.accent)
                } footer: {
                    Text("Once a strap is linked it connects whenever you wear it, even with OnTrack closed. With this on, 20 seconds of heart rate starts a workout, and 10 minutes with the strap off ends it at your last reading. Nothing is saved to Apple Health until you choose.")
                }
                .listRowBackground(Aurora.glassFill)

                if let name = monitor.connectedName ?? monitor.rememberedStrapName {
                    Section {
                        Button(role: .destructive) { confirmForget = true } label: {
                            AuroraRowLabel(title: "Disconnect \(name)", systemImage: "xmark.circle", destructive: true)
                        }
                    } footer: {
                        Text("Lets go of the strap so another app (Myzone, Polar, Garmin) can use it. OnTrack will ask you to pick a strap next time.")
                    }
                    .listRowBackground(Aurora.glassFill)
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Heart rate settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.tint(Aurora.text)
                }
            }
            .confirmationDialog("Disconnect the strap?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) {
                    monitor.disconnect()
                    dismiss()
                }
            }
        }
    }
}
