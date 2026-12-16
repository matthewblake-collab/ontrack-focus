import SwiftUI
import Charts

/// Live heart rate from a Bluetooth strap (Myzone, Polar, Garmin or any standard strap), with training
/// zones and an optional recorded workout. Opened from the Wellbeing tab.
struct LiveHeartRateView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var monitor = HeartRateMonitor.shared
    @State private var session = HeartRateSession.shared
    @State private var showSettings = false
    @State private var confirmEnd = false
    @State private var summary: HeartRateWorkoutSummary?
    @State private var showWorkouts = false
    @State private var tv = TVDisplay.shared
    @State private var showTVHelp = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// iPhone held sideways. iPad stays on the portrait layout, which fits it either way.
    private var isLandscape: Bool { verticalSizeClass == .compact }

    var body: some View {
        ZStack(alignment: .top) {
            AuroraBackground()
            zoneBackdrop

            Group {
            if isLandscape && monitor.isConnected {
                landscapeContent
            } else {
                VStack(spacing: 0) {
                    header
                    ScrollView {
                        VStack(spacing: 16) {
                            if monitor.isConnected {
                                connectedContent
                            } else {
                                connectContent
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 40)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            }
            // The backdrop takes the zone colour; the cards keep their usual navy glass on top.
            .environment(\.glassBacking, Self.cardBacking)
        }
        .task { await HeartRateBodyStore.shared.refreshFromHealth() }
        .onAppear {
            monitor.activate()
            if !monitor.isConnected && monitor.rememberedStrapName == nil { monitor.startScan() }
            // This screen may turn sideways; the rest of the app stays portrait.
            OrientationLock.set(.allButUpsideDown)
        }
        .onDisappear {
            monitor.stopScan()
            UIApplication.shared.isIdleTimerDisabled = false
            OrientationLock.set(.portrait, rotateTo: .portrait)
        }
        // Keep the screen on while training, so a glance at the phone shows the number.
        .onChange(of: session.isRecording, initial: true) { _, recording in
            UIApplication.shared.isIdleTimerDisabled = recording
        }
        .sheet(isPresented: $showWorkouts) {
            HeartRateHistoryView()
                .presentationBackground { AuroraSheetBackground() }
        }
        .sheet(isPresented: $showSettings) {
            HeartRateSettingsView()
                .presentationBackground { AuroraSheetBackground() }
        }
        .sheet(item: $summary) { summary in
            HeartRateSummaryView(summary: summary)
                .presentationBackground { AuroraSheetBackground() }
                .interactiveDismissDisabled()
        }
        .alert(tv.isConnected ? "Showing on your TV" : "Show on a TV", isPresented: $showTVHelp) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(tv.isConnected
                 ? "Your heart rate is full screen on the TV. Keep using your phone to start, end and save the workout. Stop Screen Mirroring in Control Centre to finish."
                 : "Open Control Centre, tap Screen Mirroring and pick your Apple TV or AirPlay TV. The TV shows your heart rate full screen while your phone keeps the controls. A cable to the TV works too.")
        }
        .confirmationDialog("End this workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End and see summary") {
                let finished = session.finish()
                // Presenting a sheet while the dialog is still closing can silently fail.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { summary = finished }
            }
            Button("Discard workout", role: .destructive) { session.discard() }
            Button("Keep going", role: .cancel) {}
        }
    }

    // MARK: - Zone backdrop

    /// What the glass cards sit on here, so a coloured backdrop doesn't tint them: the blue the
    /// usual backdrop shows through a card (measured off Home, 2026-12-12), solid.
    static let cardBacking = Color(red: 0.08, green: 0.14, blue: 0.30)

    /// The whole screen washed in the current zone's colour, the same wash as the live card,
    /// so the zone reads from across the gym. Plain backdrop with no reading.
    private var zoneBackdrop: some View {
        let color = monitor.isConnected ? session.currentZone?.color : nil
        return LinearGradient(colors: [(color ?? .clear).opacity(0.55), (color ?? .clear).opacity(0.18)],
                              startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.6), value: color)
            .accessibilityHidden(true)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(statusLine)
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Aurora.textSecondary)
                    .lineLimit(1)
                Text("Heart rate")
                    .scaledFont(size: 30, weight: .bold)
                    .foregroundStyle(Aurora.text)
            }
            Spacer(minLength: 0)
            AuroraHeaderIcon(systemName: tv.isConnected ? "tv.fill" : "tv", label: "Show on a TV") {
                showTVHelp = true
            }
            if monitor.isConnected {
                AuroraHeaderIcon(systemName: "rectangle.landscape.rotate", label: "Turn sideways") {
                    OrientationLock.set(.landscape, rotateTo: .landscapeRight)
                }
            }
            AuroraHeaderIcon(systemName: "slider.horizontal.3", label: "Heart rate settings") {
                showSettings = true
            }
            AuroraHeaderIcon(systemName: "xmark", label: "Close") { dismiss() }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var statusLine: String {
        switch monitor.status {
        case .connected(let name):
            if let battery = monitor.batteryLevel { return "\(name) · \(battery)% battery" }
            return name
        case .connecting(let name): return "Connecting to \(name)…"
        case .reconnecting(let name): return "Looking for \(name)…"
        case .scanning: return "Looking for straps…"
        case .bluetoothOff: return "Bluetooth is off"
        case .unauthorized: return "Bluetooth not allowed"
        case .unsupported: return "No Bluetooth on this device"
        case .idle: return "Not connected"
        }
    }

    // MARK: - Connected

    @ViewBuilder
    private var connectedContent: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 16) {
                heroCard(now: context.date)
                if session.isRecording {
                    minuteCard(now: context.date, barHeight: 120, slots: 24)
                    workoutStats(now: context.date)
                }
            }
        }

        if let raised = session.raisedMaxTo {
            noteCard(icon: "arrow.up.heart", text: "Your max heart rate went up to \(raised) bpm, so your zones moved with it.")
        }

        unsavedWorkoutCard

        if !session.isRecording && session.recent.count > 3 { liveChart(height: 120) }

        zoneLadder

        startOrEnd

        workoutsRow
    }

    /// The list of every recorded workout.
    private var workoutsRow: some View {
        Button { showWorkouts = true } label: {
            HStack(spacing: 12) {
                AuroraIconTile(systemName: "list.bullet.rectangle.portrait")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your workouts")
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Aurora.text)
                    Text("Look back at every session")
                        .scaledFont(size: 13)
                        .foregroundStyle(Aurora.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Aurora.textTertiary)
            }
            .padding(12)
            .glass()
        }
        .buttonStyle(.pressable)
    }

    /// A finished workout not yet saved or closed, connected or not.
    @ViewBuilder
    private var unsavedWorkoutCard: some View {
        if !session.isRecording, summary == nil, let last = session.lastSummary {
            Button {
                session.autoEndedSummary = nil
                summary = last
            } label: {
                HStack(spacing: 12) {
                    AuroraIconTile(systemName: "flag.checkered")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Last workout not saved")
                            .scaledFont(size: 16, weight: .semibold)
                            .foregroundStyle(Aurora.text)
                        Text("\(Self.clock(last.duration)) · average \(last.stats.average.map(String.init) ?? "--") bpm")
                            .scaledFont(size: 13)
                            .foregroundStyle(Aurora.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Aurora.textTertiary)
                }
                .padding(12)
                .glass()
            }
            .buttonStyle(.pressable)
        }
    }

    @ViewBuilder
    private var startOrEnd: some View {
        if session.isRecording {
            Button { confirmEnd = true } label: {
                Text("End workout")
                    .scaledFont(size: 17, weight: .semibold)
                    .foregroundStyle(Aurora.text)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .glass(radius: 18)
            }
            .buttonStyle(.pressable)
        } else {
            Button { session.start() } label: {
                Label("Start workout", systemImage: "play.fill")
                    .scaledFont(size: 17, weight: .semibold)
                    .foregroundStyle(Aurora.accentInk)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Aurora.accent))
            }
            .buttonStyle(.pressable)
            .sensoryFeedback(.start, trigger: session.isRecording)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let seconds = session.autoStartCountdown(now: context.date) {
                    HStack(spacing: 10) {
                        Text("Starting on its own in \(seconds)s")
                            .scaledFont(size: 15, weight: .semibold)
                            .monospacedDigit()
                            .foregroundStyle(Aurora.text)
                        Spacer(minLength: 0)
                        Button("Not now") { session.skipAutoStart() }
                            .scaledFont(size: 15, weight: .semibold)
                            .foregroundStyle(Aurora.text)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                            .buttonStyle(.pressable)
                            .accessibilityLabel("Don't start a workout")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glass(radius: Aurora.radiusTile)
                } else {
                    Text(session.autoStartEnabled
                         ? "Wear your strap and a workout starts on its own after 20 seconds, so none is missed. Turn that off in heart rate settings."
                         : "Your heart rate shows live without starting a workout. Start one to time it, count minutes in each zone and save it to Apple Health.")
                        .scaledFont(size: 13)
                        .foregroundStyle(Aurora.textTertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
            }
        }
    }

    private func heroCard(now: Date) -> some View {
        let bpm = monitor.liveBPM(now: now)
        let zone = bpm.map { HeartRateZone.zone(bpm: $0, maxHeartRate: session.maxHeartRate) }
        let share = bpm.map { Double($0) / Double(session.maxHeartRate) } ?? 0

        return VStack(spacing: 14) {
            ZStack {
                AuroraRing(progress: share, lineWidth: 14, color: zone?.color ?? Color.white.opacity(0.3))
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(zone == nil ? Aurora.textTertiary : Aurora.text)
                            .symbolEffect(.pulse, options: .repeating, isActive: bpm != nil)
                    }
                    Text(bpm.map(String.init) ?? "--")
                        .font(.system(size: 76, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(Aurora.text)
                        .animation(.snappy(duration: 0.25), value: bpm)
                    Text("bpm")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Aurora.textSecondary)
                }
            }
            .frame(width: 230, height: 230)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(bpm.map { "\($0) beats per minute, \(zone?.name ?? "")" } ?? "No heart rate reading")

            if let zone, let bpm {
                VStack(spacing: 2) {
                    Text(zone == .rest ? "Resting" : "\(zone.shortLabel) · \(zone.name)")
                        .scaledFont(size: 20, weight: .bold)
                        .foregroundStyle(Aurora.text)
                    Text("\(Int((Double(bpm) / Double(session.maxHeartRate) * 100).rounded()))% of your max (\(session.maxHeartRate))")
                        .scaledFont(size: 14)
                        .foregroundStyle(Aurora.textSecondary)
                }
            } else {
                Text(monitor.hasSkinContact ? "Waiting for a reading…" : "No skin contact. Wet the belt's sensor pads and tighten it.")
                    .scaledFont(size: 15)
                    .foregroundStyle(Aurora.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.vertical, 24)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .zoneLit(zone?.color)
    }

    private func workoutStats(now: Date) -> some View {
        HStack(spacing: 10) {
            ForEach(statValues(now: now), id: \.label) { stat in
                statTile(value: stat.value, label: stat.label)
            }
        }
    }

    private func statValues(now: Date) -> [(value: String, label: String)] {
        let elapsed = session.startedAt.map { now.timeIntervalSince($0) } ?? 0
        return [
            (Self.clock(elapsed), "Time"),
            (HeartRateBodyStore.shared.calories(session.stats.samples).map(String.init) ?? "--", "Calories"),
            (session.stats.average.map(String.init) ?? "--", "Average"),
            (session.stats.peak > 0 ? "\(session.stats.peak)" : "--", "Peak")
        ]
    }

    private func minuteCard(now: Date, barHeight: CGFloat, slots: Int) -> some View {
        let bars = session.startedAt.map {
            session.stats.minuteBars(from: $0, to: now, maxHeartRate: session.maxHeartRate)
        } ?? []
        return VStack(alignment: .leading, spacing: 10) {
            Text("Every minute")
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Aurora.textSecondary)
            HeartRateMinuteBars(bars: bars, slots: slots, lastIsLive: true)
                .frame(height: barHeight)
        }
        .padding(16)
        .glass()
    }

    private func statTile(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Aurora.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .scaledFont(size: 13)
                .foregroundStyle(Aurora.textSecondary)
            if label == "Calories" {
                Text("kcal").scaledFont(size: 9).foregroundStyle(Aurora.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .glass(radius: Aurora.radiusTile)
    }

    private func liveChart(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Last 3 minutes")
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Aurora.textSecondary)
            Chart(session.recent, id: \.date) { sample in
                LineMark(x: .value("Time", sample.date), y: .value("bpm", sample.bpm))
                    .interpolationMethod(.monotone)
                    // One series takes one colour, so the line is white; the ring carries the zone.
                    .foregroundStyle(Aurora.text.opacity(0.9))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            .chartXAxis(.hidden)
            .chartYScale(domain: chartDomain)
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel().foregroundStyle(Aurora.textTertiary)
                }
            }
            .frame(height: height)
        }
        .padding(16)
        .glass()
    }

    private var chartDomain: ClosedRange<Int> {
        let values = session.recent.map(\.bpm)
        let low = (values.min() ?? 60) - 8
        let high = (values.max() ?? 160) + 8
        return max(30, low)...max(low + 20, high)
    }

    private var zoneLadder: some View {
        let current = session.currentZone
        return VStack(alignment: .leading, spacing: 4) {
            Text(session.isRecording ? "Time in each zone" : "Your zones")
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Aurora.textSecondary)
                .padding(.bottom, 6)
            ForEach(HeartRateZone.allCases.reversed().filter { $0 != .rest }) { zone in
                let isCurrent = zone == current
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(zone.color)
                        .frame(width: 6, height: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(zone.shortLabel) · \(zone.name)")
                            .scaledFont(size: 15, weight: isCurrent ? .bold : .semibold)
                            .foregroundStyle(Aurora.text)
                        Text("\(zone.lowerBPM(maxHeartRate: session.maxHeartRate))+ bpm · \(zone.percentRange)")
                            .scaledFont(size: 12)
                            .foregroundStyle(Aurora.textTertiary)
                    }
                    Spacer(minLength: 0)
                    if session.isRecording {
                        Text(Self.clock(session.stats.secondsInZone[zone] ?? 0))
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Aurora.textSecondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.12))
                    }
                }
                .animation(Aurora.ease, value: isCurrent)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
        .padding(16)
        .glass()
    }

    // MARK: - Sideways (training display)

    /// Phone on its side, on a stand or a bench: the number big enough to read from a
    /// few metres, the stats beside it and the minutes along the bottom.
    private var landscapeContent: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 12) {
                landscapeTopBar(now: context.date)
                HStack(spacing: 14) {
                    landscapeLive(now: context.date)
                    Group {
                        if session.isRecording {
                            let stats = statValues(now: context.date)
                            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                                GridRow {
                                    statTile(value: stats[0].value, label: stats[0].label)
                                    statTile(value: stats[1].value, label: stats[1].label)
                                }
                                GridRow {
                                    statTile(value: stats[2].value, label: stats[2].label)
                                    statTile(value: stats[3].value, label: stats[3].label)
                                }
                            }
                        } else {
                            VStack(spacing: 10) {
                                Button { session.start() } label: {
                                    Label("Start workout", systemImage: "play.fill")
                                        .scaledFont(size: 17, weight: .semibold)
                                        .foregroundStyle(Aurora.accentInk)
                                        .frame(maxWidth: .infinity, minHeight: 54)
                                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Aurora.accent))
                                }
                                .buttonStyle(.pressable)
                                .sensoryFeedback(.start, trigger: session.isRecording)
                                Text("Start one to see every minute in colour.")
                                    .scaledFont(size: 13)
                                    .foregroundStyle(Aurora.textTertiary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxHeight: .infinity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxHeight: .infinity)

                if session.isRecording {
                    minuteCard(now: context.date, barHeight: 96, slots: 40)
                } else if session.recent.count > 3 {
                    liveChart(height: 80)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
    }

    private func landscapeTopBar(now: Date) -> some View {
        HStack(spacing: 10) {
            Text(statusLine)
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Aurora.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if session.isRecording {
                Button { confirmEnd = true } label: {
                    Text("End workout")
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(Aurora.text)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .glass(radius: 20)
                }
                .buttonStyle(.pressable)
            }
            AuroraHeaderIcon(systemName: "rectangle.portrait.rotate", label: "Turn upright") {
                OrientationLock.set(.allButUpsideDown, rotateTo: .portrait)
            }
            AuroraHeaderIcon(systemName: "xmark", label: "Close") { dismiss() }
        }
    }

    private func landscapeLive(now: Date) -> some View {
        let bpm = monitor.liveBPM(now: now)
        let zone = bpm.map { HeartRateZone.zone(bpm: $0, maxHeartRate: session.maxHeartRate) }
        let share = bpm.map { Double($0) / Double(session.maxHeartRate) } ?? 0
        return HStack(spacing: 18) {
            ZStack {
                AuroraRing(progress: share, lineWidth: 12, color: zone?.color ?? Color.white.opacity(0.3))
                Image(systemName: "heart.fill")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(zone == nil ? Aurora.textTertiary : Aurora.text)
                    .symbolEffect(.pulse, options: .repeating, isActive: bpm != nil)
            }
            .frame(width: 104, height: 104)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(bpm.map(String.init) ?? "--")
                        .font(.system(size: 96, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(Aurora.text)
                        .animation(.snappy(duration: 0.25), value: bpm)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("bpm")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Aurora.textSecondary)
                }
                if let zone, let bpm {
                    Text(zone == .rest ? "Resting" : "\(zone.shortLabel) · \(zone.name)")
                        .scaledFont(size: 20, weight: .bold)
                        .foregroundStyle(Aurora.text)
                    Text("\(Int((Double(bpm) / Double(session.maxHeartRate) * 100).rounded()))% of your max")
                        .scaledFont(size: 14)
                        .foregroundStyle(Aurora.textSecondary)
                } else {
                    Text(monitor.hasSkinContact ? "Waiting for a reading…" : "No skin contact")
                        .scaledFont(size: 16)
                        .foregroundStyle(Aurora.textSecondary)
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .zoneLit(zone?.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bpm.map { "\($0) beats per minute, \(zone?.name ?? "")" } ?? "No heart rate reading")
    }

    // MARK: - Not connected

    @ViewBuilder
    private var connectContent: some View {
        unsavedWorkoutCard
        switch monitor.status {
        case .bluetoothOff:
            messageCard(icon: "antenna.radiowaves.left.and.right.slash",
                        title: "Turn on Bluetooth",
                        text: "Open Control Centre and switch Bluetooth on to find your strap.")
        case .unauthorized:
            messageCard(icon: "lock", title: "Allow Bluetooth",
                        text: "OnTrack needs Bluetooth to read your strap. Turn it on in Settings.") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .unsupported:
            messageCard(icon: "exclamationmark.triangle", title: "No Bluetooth here",
                        text: "This device can't connect to a heart rate strap. Try it on your iPhone.")
        case .connecting(let name), .reconnecting(let name):
            waitingCard(name: name)
        default:
            strapList
        }
        workoutsRow
    }

    private var strapList: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Put your strap on")
                    .scaledFont(size: 20, weight: .bold)
                    .foregroundStyle(Aurora.text)
                tip("1", "Wet the sensor pads and do the strap up snugly under your chest.")
                tip("2", "Close the strap's own app (Myzone, Polar Beat, Garmin Connect) if it is using it. An MZ-1 or MZ-3 talks to one app at a time.")
                tip("3", "Garmin watch instead of a strap: turn on Broadcast Heart Rate on the watch.")
                tip("4", "Pick it below once it shows up.")
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass()

            HStack {
                AuroraSectionLabel(text: "Nearby straps")
                Spacer()
                if case .scanning = monitor.status {
                    ProgressView().tint(Aurora.textSecondary)
                } else {
                    Button("Search again") { monitor.startScan() }
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(Aurora.text)
                }
            }
            .padding(.horizontal, 4)

            if monitor.straps.isEmpty {
                Text(monitorIsScanning ? "Looking… Make sure the strap is on and awake." : "No straps found yet.")
                    .scaledFont(size: 14)
                    .foregroundStyle(Aurora.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .glass()
            } else {
                ForEach(monitor.straps) { strap in
                    Button { monitor.connect(strap) } label: {
                        HStack(spacing: 14) {
                            AuroraIconTile(systemName: "heart.circle")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(strap.name)
                                    .scaledFont(size: 17, weight: .semibold)
                                    .foregroundStyle(Aurora.text)
                                Text(strap.kind)
                                    .scaledFont(size: 13)
                                    .foregroundStyle(Aurora.textSecondary)
                            }
                            Spacer(minLength: 0)
                            Text("Connect")
                                .scaledFont(size: 15, weight: .semibold)
                                .foregroundStyle(Aurora.text)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Capsule().fill(Color.white.opacity(0.16)))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .glass()
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Connect to \(strap.name)")
                }
            }
        }
    }

    private var monitorIsScanning: Bool {
        if case .scanning = monitor.status { return true }
        return false
    }

    private func waitingCard(name: String) -> some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large).tint(Aurora.text)
            Text("Looking for \(name)")
                .scaledFont(size: 20, weight: .bold)
                .foregroundStyle(Aurora.text)
            Text("Put the strap on and wet the pads. If its own app (Myzone, Polar, Garmin) is open, close it so OnTrack can connect.")
                .scaledFont(size: 14)
                .foregroundStyle(Aurora.textSecondary)
                .multilineTextAlignment(.center)
            Button("Use a different strap") {
                monitor.disconnect()
                monitor.startScan()
            }
            .scaledFont(size: 15, weight: .semibold)
            .foregroundStyle(Aurora.text)
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glass(radius: Aurora.radiusHero)
    }

    private func tip(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(Aurora.text)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.14)))
            Text(text)
                .scaledFont(size: 15)
                .foregroundStyle(Aurora.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func messageCard(icon: String, title: String, text: String, action: (() -> Void)? = nil) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Aurora.text)
            Text(title)
                .scaledFont(size: 20, weight: .bold)
                .foregroundStyle(Aurora.text)
            Text(text)
                .scaledFont(size: 15)
                .foregroundStyle(Aurora.textSecondary)
                .multilineTextAlignment(.center)
            if let action {
                Button("Open Settings", action: action)
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Aurora.text)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Capsule().fill(Color.white.opacity(0.16)))
                    .buttonStyle(.pressable)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glass(radius: Aurora.radiusHero)
    }

    private func noteCard(icon: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Aurora.text)
            Text(text)
                .scaledFont(size: 14)
                .foregroundStyle(Aurora.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .glass(radius: Aurora.radiusTile)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

#Preview {
    LiveHeartRateView()
}
