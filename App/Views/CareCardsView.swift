import BabyLogKit
import SwiftUI
import UIKit

/// The row opens its timeline; the plus has a separate 44-point hit target.
struct CareCardRow: View {
    let card: HomeCard
    var detailed: Bool
    var care: CareRollup
    var now: Date
    let activityEvents: [LogEvent]
    let onOpen: () -> Void
    let onAdd: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Prefs.volumeUnit) private var volume: VolumeUnit = Prefs.defaultVolumeUnit
    @AppStorage("recordTemperatureUnit") private var temperatureUnit = "celsius"
    @AppStorage(Prefs.unitSystem) private var unitSystem: UnitSystem = Prefs.defaultUnitSystem

    // Button tint must not wash out normal label text in the light appearance.
    private var supportingText: Color { theme.isNight ? AppTheme.nightSecondaryText : Color(uiColor: .secondaryLabel) }

    var body: some View {
        let face = card.isCore ? CardFaces.make(
            card: card, care: care, detailed: detailed, language: language, volume: volume, now: now
        ) : activityFace
        let title = Copy.card(card, language)
        let today = face.detail.map { language == .zh ? "今天  \($0)" : "Today  \($0)" }
        let rolling = face.rollingDetail.map { language == .zh ? "近24小时  \($0)" : "Last 24h  \($0)" }
        HStack(spacing: 10) {
            RecordGlyph(name: RecordIcons.name(kind: card.eventKind, diaper: symbolDiaper), color: theme.onColor)
                .frame(width: 19, height: 19)
                .clipped()
                .frame(width: 32, height: 32)
                .background(Circle().fill(tint))
                .accessibilityIdentifier("icon-\(card.rawValue)")
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(supportingText)
                    latest(face)
                    if let today { totals(today) }
                    if let rolling { totals(rolling) }
                }
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier(summaryID)
            .accessibilityLabel([title, face.primary, face.measurement, today, rolling].compactMap { $0 }.joined(separator: ", "))
            Button(action: onAdd) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(theme.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier(addID)
            .accessibilityLabel(language == .zh ? "添加\(title)" : "Add \(title)")
        }
        .padding(.vertical, 7)
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func latest(_ face: CardFace) -> some View {
        let time = Text(face.primary)
            .font(.headline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(face.primary == Copy.none(language) ? supportingText : theme.primaryText)
            .accessibilityIdentifier("home-card-time-\(card.rawValue)")
        if let measurement = face.measurement {
            let value = Text(measurement)
                .font(.subheadline)
                .lineLimit(card == .memo ? 1 : nil)
                .monospacedDigit()
                .foregroundStyle(supportingText)
                .accessibilityIdentifier("home-card-measurement-\(card.rawValue)")
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) { time; value }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        time
                        value
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 2) {
                        time
                        value.lineLimit(2)
                    }
                }
            }
        } else {
            time
        }
    }

    private func totals(_ value: String) -> some View {
        Text(value)
            .font(.caption)
            .foregroundStyle(supportingText)
            .monospacedDigit()
    }

    private var activityFace: CardFace {
        let horizon = now.addingTimeInterval(60)
        let rows = activityEvents.filter {
            guard let time = $0.startDate, time <= horizon else { return false }
            return HomeCardMatch.matches($0, card: card)
        }
        guard let row = rows.max(by: { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }),
              let time = row.startDate else { return CardFace(primary: Copy.none(language)) }
        let describer = EventDescriber(volumeUnit: volume, unitSystem: unitSystem)
        let value: String
        switch card {
        case .breastBottle, .water:
            value = row.amountML > 0 ? Copy.amount(row.amountML, unit: volume, language) : ""
        case .temperature:
            if row.temperatureC.isFinite, row.temperatureC > 0 {
                let fahrenheit = temperatureUnit == "fahrenheit"
                let display = fahrenheit ? row.temperatureC * 9 / 5 + 32 : row.temperatureC
                let precision = display.formatted(.number.precision(.fractionLength(0...2)))
                value = precision + (fahrenheit ? " °F" : " °C")
            } else {
                value = ""
            }
        case .memo:
            value = row.notes?.split(whereSeparator: \.isNewline).first
                .map { String($0.prefix(120)) } ?? ""
        case .pump:
            let total = row.leftML + row.rightML
            value = total > 0 ? Copy.amount(total, unit: volume, language) : ""
        default:
            value = describer.summary(for: row, now: now, language: language)
        }
        func count(from start: Date) -> String? {
            guard detailed else { return nil }
            let count = rows.count { ($0.startDate ?? .distantPast) >= start }
            return count > 0 ? Copy.count(count, language) : nil
        }
        return CardFace(
            primary: Copy.ago(time, now: now, language),
            measurement: value.isEmpty ? nil : value,
            detail: count(from: Calendar.current.startOfDay(for: now)),
            rollingDetail: count(from: now.addingTimeInterval(-86_400))
        )
    }

    private var symbolDiaper: DiaperKind? {
        switch card {
        case .wet: return .wet
        case .dirty: return .dirty
        case .diaperChange: return .dry
        default: return nil
        }
    }

    private var tint: Color {
        card == .dirty ? .brown : theme.color(for: card.eventKind)
    }

    private var addID: String {
        card == .diaperChange ? "add-diaper-change" : "add-\(card.rawValue)"
    }

    private var summaryID: String {
        card == .diaperChange ? "summary-change" : "summary-\(card.rawValue)"
    }
}
