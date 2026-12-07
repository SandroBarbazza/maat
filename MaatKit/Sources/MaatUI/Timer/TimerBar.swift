import Foundation
import MaatCore
import SwiftUI

/// Durchgehend sichtbare Timer-Leiste: woran gearbeitet wird, wie lange schon und was geplant ist.
/// Die Logik liegt in `TimerBarModel`; die Sekundenanzeige tickt lokal ohne Dienstaufruf.
public struct TimerBar: View {
    @State private var model: TimerBarModel
    @State private var usePlannedMinutes = false
    @State private var remainingInput: Int?

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self._model = State(initialValue: TimerBarModel(environment: environment, navigation: navigation))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                mainRow(now: model.now())
            }
            if model.showsOverrunPrompt {
                overrunPrompt
            }
            if let message = model.errorMessage {
                MaatNoticeRow(message, systemImage: "exclamationmark.triangle")
            }
        }
        .padding(.horizontal, MaatDesign.Spacing.l)
        .padding(.vertical, MaatDesign.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MaatDesign.Palette.color(.surfaceRaised))
        .task {
            await model.start()
        }
        .task {
            while !Task.isCancelled {
                model.tick(at: model.now())
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: - Hauptzeile

    @ViewBuilder
    private func mainRow(now: Date) -> some View {
        HStack(alignment: .center, spacing: MaatDesign.Spacing.m) {
            phaseBadge
            switch model.state.phase {
            case .idle:
                idleContent(now: now)
            case .running, .paused:
                sessionContent(now: now)
            }
        }
    }

    private var phaseBadge: some View {
        let isRunning = model.state.phase == .running
        return HStack(spacing: MaatDesign.Spacing.xs) {
            Image(systemName: model.state.phase == .paused ? "pause.circle" : "timer")
                .accessibilityHidden(true)
            Text(Self.phaseText(model.state.phase))
                .font(MaatDesign.Typography.heading)
        }
        .foregroundStyle(MaatDesign.Palette.color(isRunning ? .accent : .textSecondary))
    }

    @ViewBuilder
    private func idleContent(now: Date) -> some View {
        if let block = model.runningWorkBlock(at: now) {
            Text(block.title)
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                .lineLimit(1)
            Spacer(minLength: MaatDesign.Spacing.s)
            plannedMinutesInput
            Button("Starten", systemImage: "play.fill") {
                let id = block.id
                let planned = usePlannedMinutes
                Task { await model.startOn(id, usePlannedMinutes: planned) }
            }
            .help("Timer im laufenden Arbeitsblock starten")
        } else {
            Text("Starte den Timer auf einer Aufgabe in Heute oder Kanban.")
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .lineLimit(1)
            Spacer(minLength: MaatDesign.Spacing.s)
        }
    }

    @ViewBuilder
    private func sessionContent(now: Date) -> some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs) {
            if let block = model.blockTitle {
                Text(block)
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    .lineLimit(1)
            }
            Text(model.activeTitle ?? (model.state.block == nil ? "Aufgabe" : "Ohne Aufgabe"))
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                .lineLimit(1)
        }
        Text(Self.clockText(model.elapsedSeconds(at: now)))
            .font(MaatDesign.Typography.timer)
            .foregroundStyle(MaatDesign.Palette.color(model.state.phase == .running ? .accent : .textPrimary))
            .accessibilityLabel("Gearbeitet \(Self.clockText(model.elapsedSeconds(at: now)))")
        details(now: now)
        Spacer(minLength: MaatDesign.Spacing.s)
        if model.state.block != nil {
            taskMenu
        }
        if model.state.activeTask != nil {
            remainingInputField
        }
        controls
    }

    @ViewBuilder
    private func details(now: Date) -> some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs) {
            if let planned = model.state.plannedMinutes {
                Text("Geplant \(planned) Min.")
            }
            if let remaining = model.remainingMinutes(at: now) {
                Text("Rest \(remaining) Min.")
            } else if model.state.activeTask != nil {
                Text("Keine Schätzung")
            }
        }
        .font(MaatDesign.Typography.caption.monospacedDigit())
        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
    }

    private var controls: some View {
        HStack(spacing: MaatDesign.Spacing.s) {
            if model.state.phase == .running {
                Button("Pause", systemImage: "pause.fill") {
                    Task { await model.pause() }
                }
            } else if model.state.phase == .paused {
                Button("Fortsetzen", systemImage: "play.fill") {
                    Task { await model.resume() }
                }
            }
            Button("Stopp", systemImage: "stop.fill") {
                Task { await model.stop() }
            }
        }
    }

    private var taskMenu: some View {
        Menu("Aufgabe wechseln") {
            Button("Ohne Aufgabe") {
                Task { await model.switchTo(nil) }
            }
            .disabled(model.state.activeTask == nil)
            if !model.checklist.isEmpty {
                Divider()
            }
            ForEach(model.checklist) { item in
                Button(item.title) {
                    let id = item.id
                    Task { await model.switchTo(id) }
                }
                .disabled(model.state.activeTask == item.id)
            }
        }
        .fixedSize()
        .help("Aktive Aufgabe im Block wechseln")
    }

    private var plannedMinutesInput: some View {
        HStack(spacing: MaatDesign.Spacing.xs) {
            Toggle("Dauer", isOn: $usePlannedMinutes)
            TextField("Minuten", value: plannedMinutesBinding, format: .number)
                .frame(width: MaatDesign.Spacing.xxl * 2)
                .multilineTextAlignment(.trailing)
                .disabled(!usePlannedMinutes)
            Stepper("Dauer in Minuten", value: plannedMinutesBinding, in: 1...600, step: 5)
                .labelsHidden()
                .disabled(!usePlannedMinutes)
            Text("Min.")
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        }
        .help("Frei wählbare Dauer, zum Beispiel für einen Pomodoro")
    }

    private var remainingInputField: some View {
        HStack(spacing: MaatDesign.Spacing.xs) {
            TextField("Rest", value: $remainingInput, format: .number)
                .frame(width: MaatDesign.Spacing.xxl * 2)
                .multilineTextAlignment(.trailing)
                .onSubmit(submitRemaining)
            Button("Rest setzen", action: submitRemaining)
                .disabled(remainingInput == nil)
        }
        .help("Restaufwand der aktiven Aufgabe in Minuten")
    }

    // MARK: - Hinweis «Blockende erreicht»

    private var overrunPrompt: some View {
        let hasBlockEnd = model.state.blockEnd != nil
        return MaatNoticeRow(
            hasBlockEnd ? "Blockende erreicht" : "Geplante Dauer erreicht",
            systemImage: "bell",
            role: .conflict
        ) {
            HStack(spacing: MaatDesign.Spacing.s) {
                if hasBlockEnd {
                    Menu("Verlängern bis …") {
                        ForEach(extensionOptions(from: model.now()), id: \.self) { end in
                            Button(end.formatted(date: .omitted, time: .shortened)) {
                                Task { await model.extend(until: end) }
                            }
                        }
                    }
                    .fixedSize()
                }
                Button("Weiter ohne Verlängerung") {
                    model.dismissOverrun()
                }
            }
        }
    }

    // MARK: - Hilfen

    private var plannedMinutesBinding: Binding<Int> {
        Binding(
            get: { model.plannedMinutes },
            set: { model.plannedMinutes = min(max($0, 1), 600) }
        )
    }

    private func submitRemaining() {
        guard let minutes = remainingInput, minutes >= 0 else {
            return
        }
        remainingInput = nil
        Task { await model.setRemaining(minutes: minutes) }
    }

    /// Vorschläge für das neue Blockende: 15, 30, 45 und 60 Minuten nach dem späteren von
    /// bisherigem Blockende und jetzt, auf volle fünf Minuten gerundet.
    private func extensionOptions(from now: Date) -> [Date] {
        let base = max(model.state.blockEnd ?? now, now)
        let step: TimeInterval = 5 * 60
        let rounded = Date(timeIntervalSinceReferenceDate: (base.timeIntervalSinceReferenceDate / step).rounded(.up) * step)
        return [15, 30, 45, 60].map { rounded.addingTimeInterval(TimeInterval($0 * 60)) }
    }

    private static func phaseText(_ phase: TimerState.Phase) -> String {
        switch phase {
        case .idle:
            return "Kein Timer"
        case .running:
            return "Läuft"
        case .paused:
            return "Pausiert"
        }
    }

    /// «12:05» bzw. «1:02:05».
    private static func clockText(_ seconds: Int) -> String {
        let value = max(seconds, 0)
        let hours = value / 3600
        let minutes = (value % 3600) / 60
        let secs = value % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}
