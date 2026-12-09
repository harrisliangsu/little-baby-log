import SwiftUI
import UIKit
import CoreData
import BabyLogKit

/// Sheet item for presenting the nursing timer.
struct NursingSheetItem: Identifiable {
    let event: LogEvent
    let suggestedSide: BreastSide?

    var id: NSManagedObjectID { event.objectID }
}

/// Big two-sided nursing timer. Every tap is saved immediately so the other caregiver sees it live.
struct BreastTimerView: View {
    @ObservedObject var event: LogEvent
    let suggestedSide: BreastSide?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.persistence) private var persistence
    @Environment(\.managedObjectContext) private var context
    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Prefs.keepScreenOnWhileNursing) private var keepScreenOn = false
    @State private var confirmDiscard = false
    @State private var tapCount = 0
    @State private var writeFailed = false
    @State private var isWriting = false

    private var isGone: Bool {
        event.isDeleted || event.managedObjectContext == nil
    }

    private var canEdit: Bool {
        guard !isGone else { return false }
        if let baby = event.baby {
            return persistence.canEdit(baby)
        }
        return persistence.canEdit(event)
    }

    private var hasStarted: Bool {
        event.activeSide != nil || event.totalBreastSeconds() > 0
    }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
                content(now: timeline.date)
            }
            .themedScreen()
            .navigationTitle(UICopy.kind(.breastfeed, language))
            .navigationBarTitleDisplayMode(.inline)
            .systemBarChrome()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(UICopy.t(.close, language)) { close() }
                }
            }
        }
        .sensoryFeedback(.impact, trigger: tapCount)
        .confirmationDialog(UICopy.t(.discardFeed, language), isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(UICopy.t(.discard, language), role: .destructive) { discard() }
            Button(UICopy.t(.keepGoing, language), role: .cancel) {}
        } message: {
            Text(UICopy.t(.discardBody, language))
        }
        .alert(language == .zh ? "计时更新未保存" : "Timer update wasn’t saved", isPresented: $writeFailed) {
            Button(UICopy.t(.done, language), role: .cancel) {}
        } message: {
            Text(language == .zh ? "请重试。计时仍保留上次保存的状态。" : "Try again. The timer is unchanged from its last saved state.")
        }
        // Battery: the screen only stays on if the person turned that on in Settings.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = keepScreenOn }
        .onChange(of: keepScreenOn) { _, keepOn in UIApplication.shared.isIdleTimerDisabled = keepOn }
        .onChange(of: event.endDate) { _, ended in
            if ended != nil { dismiss() }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            try? removeIfNeverStarted()
        }
        .presentationDragIndicator(.visible)
    }

    // MARK: Content

    private func content(now: Date) -> some View {
        let sideLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 14))
        return ScrollView {
            VStack(spacing: 20) {
                if !canEdit && !isGone {
                    Label(
                        language == .zh ? "此共享记录为只读权限，仅可查看" : "This shared record is view-only",
                        systemImage: "lock"
                    )
                    .font(.footnote)
                    .foregroundStyle(theme.secondary)
                }
                VStack(spacing: 4) {
                    Text(UICopy.t(.total, language))
                        .font(.subheadline)
                        .foregroundStyle(theme.secondary)
                    Text(DurationFormat.clock(isGone ? 0 : event.totalBreastSeconds(at: now)))
                        .font(.system(size: 64, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    if let start = event.startDate, !isGone {
                        Text(UICopy.t(.started, language) + " " + start.formatted(date: .omitted, time: .shortened))
                            .font(.footnote)
                            .foregroundStyle(theme.secondary)
                    }
                }
                .padding(.top, 8)

                sideLayout {
                    sideTile(.left, now: now)
                    sideTile(.right, now: now)
                }

                if canEdit {
                    VStack(spacing: 8) {
                        Button {
                            finish()
                        } label: {
                            Text(UICopy.t(.finish, language))
                                .font(.title3.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .themedOnColor()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(theme.color(for: .breastfeed))
                        .disabled(isWriting)
                        .accessibilityIdentifier("breast-done")

                        Button(role: .destructive) {
                            confirmDiscard = true
                        } label: {
                            Text(UICopy.t(.discard, language))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .themedDestructive()
                        }
                        .buttonStyle(.borderless)
                        .disabled(isWriting)
                    }
                    .padding(.top, 8)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
    }

    private func sideTile(_ side: BreastSide, now: Date) -> some View {
        let active = event.activeSide == side
        let seconds = isGone ? 0 : event.breastSeconds(side, at: now)
        let showNext = !hasStarted && suggestedSide == side

        return Button {
            toggle(side)
        } label: {
            VStack(spacing: 10) {
                Text(UICopy.side(side, language))
                    .font(.title2.weight(.bold))
                Text(DurationFormat.clock(seconds))
                    .font(.system(size: 38, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Image(systemName: active ? "pause.fill" : "play.fill")
                    .font(.system(size: 30))
                nextBadge(visible: showNext, active: active)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 156 : 188)
            .foregroundStyle(active ? theme.onColor : theme.primaryText)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(active ? theme.color(for: side) : theme.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(showNext ? theme.color(for: side) : Color.clear, lineWidth: 3)
            )
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!canEdit || isWriting)
        .accessibilityIdentifier(side == .left ? "breast-left" : "breast-right")
        .accessibilityLabel(UICopy.side(side, language))
        .accessibilityValue((active ? (language == .zh ? "计时中" : "Running") : (language == .zh ? "已暂停" : "Paused")) + ", \(DurationFormat.clock(seconds))")
        .accessibilityHint(active ? (language == .zh ? "暂停这一侧" : "Pauses this side") : (language == .zh ? "开始这一侧" : "Starts this side"))
    }

    @ViewBuilder
    private func nextBadge(visible: Bool, active: Bool) -> some View {
        if visible {
            Text(UICopy.t(.next, language))
                .font(.footnote.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Capsule().fill(theme.primaryText.opacity(0.12)))
        } else {
            Text(active ? (language == .zh ? "计时中" : "Running") : " ")
                .font(.footnote.weight(.medium))
                .padding(.vertical, 4)
                .opacity(active ? 0.9 : 0)
        }
    }

    // MARK: Actions

    private func toggle(_ side: BreastSide) {
        guard canEdit, !isWriting else { return }
        guard event.isRunning else { dismiss(); return }
        performWrite {
            let id = event.objectID
            let stillRunning: Bool = try context.performIsolatedWrite { writer in
                let current = try writer.savedRecord(id, as: LogEvent.self)
                guard current.kind == .breastfeed, current.isRunning else { return false }
                current.toggleSide(side)
                return true
            }
            if stillRunning {
                tapCount += 1
            } else {
                dismiss()
            }
        }
    }

    private func finish() {
        guard !isGone, event.isRunning else {
            dismiss()
            return
        }
        guard canEdit, !isWriting else { return }
        performWrite {
            let id = event.objectID
            let savedFeed: Bool = try context.performIsolatedWrite { writer in
                let current = try writer.savedRecord(id, as: LogEvent.self)
                guard current.kind == .breastfeed, current.isRunning else { return false }
                if current.totalBreastSeconds() < 1 {
                    writer.delete(current)
                    return false
                } else {
                    current.finishNursing()
                    return true
                }
            }
            if savedFeed { Haptics.success() }
            dismiss()
        }
    }

    private func discard() {
        guard !isGone, event.isRunning else {
            dismiss()
            return
        }
        guard canEdit, !isWriting else { return }
        performWrite {
            let id = event.objectID
            try context.performIsolatedWrite { writer in
                let current = try writer.savedRecord(id, as: LogEvent.self)
                guard current.kind == .breastfeed, current.isRunning else { return }
                writer.delete(current)
            }
            dismiss()
        }
    }

    private func close() {
        guard canEdit, event.isRunning else {
            dismiss()
            return
        }
        performWrite {
            try removeIfNeverStarted()
            dismiss()
        }
    }

    private func removeIfNeverStarted() throws {
        guard canEdit, event.isRunning, !hasStarted else { return }
        let id = event.objectID
        try context.performIsolatedWrite { writer in
            guard let current = try? writer.savedRecord(id, as: LogEvent.self) else { return }
            guard current.kind == .breastfeed, current.isRunning,
                  current.activeSide == nil, current.totalBreastSeconds() == 0 else { return }
            writer.delete(current)
        }
    }

    private func performWrite(_ operation: () throws -> Void) {
        guard !isWriting else { return }
        isWriting = true
        defer { isWriting = false }
        do {
            try operation()
        } catch {
            writeFailed = true
        }
    }
}

#Preview {
    BreastTimerView(event: {
        let event = LogEvent.create(kind: .breastfeed, for: PreviewData.baby, in: PersistenceController.preview.viewContext)
        event.startSide(.left)
        return event
    }(), suggestedSide: .right)
    .previewEnvironment()
}
