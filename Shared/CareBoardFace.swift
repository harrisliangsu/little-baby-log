import BabyLogKit
import SwiftUI

/// Layout follows how many items are selected. One item is large; two or more share compact rows.
/// Each row is a link. systemSmall may still expose only one system tap.
struct CareBoardFace: View {
    var face: WidgetFace
    var size: WidgetSize
    var destination: ((HomeCard) -> URL)?
    var marksSizeIdentifier = true

    var body: some View {
        Group {
            if let missing = face.missingBaby {
                missingView(missing)
            } else if let prompt = face.chooseItems {
                missingView(prompt)
            } else {
                switch size {
                case .small: small
                case .medium: medium
                case .large: large
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier(marksSizeIdentifier ? "widget-face-\(size.rawValue)" : "widget-sample-face")
    }

    /// One selected item is the headline. Two or more stay one full-width line each, so a small widget still shows every pick.
    private var small: some View { sized(columns: 1, showsToday: false) }

    private var medium: some View { sized(columns: 1, showsToday: true) }

    private var large: some View {
        VStack(alignment: .leading, spacing: 6) {
            sized(columns: 1, showsToday: true)
            if let title = face.recentTitle {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(face.recentLines, id: \.self) { Text($0).font(.subheadline).lineLimit(2).minimumScaleFactor(0.8) }
            }
            if let reminder = face.reminderLine {
                Text(reminder).font(.subheadline).lineLimit(2).minimumScaleFactor(0.8)
            }
        }
    }

    private func sized(columns: Int, showsToday: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if columns > 1 {
                let rows = stride(from: 0, to: face.items.count, by: columns).map { start in
                    Array(face.items[start..<min(start + columns, face.items.count)])
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 6) {
                        ForEach(row, id: \.card) { item in
                            itemLink(item, showsToday: showsToday)
                        }
                    }
                }
            } else {
                ForEach(face.items, id: \.card) { item in
                    itemLink(item, showsToday: showsToday)
                }
            }
            if let note = face.limitNote {
                Text(note)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
        }
    }

    private func itemLink(_ item: WidgetFaceItem, showsToday: Bool) -> some View {
        linked(item.card) {
            Group {
                if face.items.count == 1 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.title3.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
                        Text(item.sinceValue).font(.title.weight(.bold)).lineLimit(2).minimumScaleFactor(0.85)
                        Text(item.lastValue).font(.title3).lineLimit(2).minimumScaleFactor(0.85)
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        compactRow(item, showsLast: true, showsToday: showsToday)
                        if showsToday {
                            compactRow(item, showsLast: true, showsToday: false)
                        }
                        compactRow(item, showsLast: false, showsToday: false)
                        // At unusually large text sizes the full values are still available
                        // to VoiceOver; keep the name readable instead of cutting a number.
                        Text(item.title)
                            .font(rowFont.weight(.semibold))
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: face.items.count <= 2 ? 28 : 20, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .contentShape(Rectangle())
            .accessibilityLabel(item.accessibilityText)
            .accessibilityIdentifier("widget-item-\(item.card.rawValue)")
        }
    }

    private func compactRow(_ item: WidgetFaceItem, showsLast: Bool, showsToday: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            compactColumn(item.title, font: rowFont.weight(.semibold), alignment: .leading)
            compactColumn(item.sinceValue, font: rowFont.weight(.bold), alignment: showsLast ? .center : .trailing)
            if showsLast {
                compactColumn(item.lastValue, font: rowFont, alignment: .trailing)
            }
            if showsToday {
                compactColumn(item.todayValue, font: rowFont, alignment: .trailing)
            }
        }
    }

    // Give ViewThatFits a genuine ideal width rather than telling it that truncation fits.
    private func compactColumn(_ value: String, font: Font, alignment: Alignment) -> some View {
        Text(value)
            .font(font)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity, alignment: alignment)
    }

    /// Fewer picks use a larger line. Six picks stay at subheadline, above the old caption2 that scaled to about half.
    private var rowFont: Font {
        switch face.items.count {
        case ...2: return .title3
        case 3...4: return .body
        default: return .subheadline
        }
    }

    private var spoken: String {
        var parts = face.items.map(\.accessibilityText)
        if let hint = face.tapHint { parts.append(hint) }
        if let note = face.limitNote { parts.append(note) }
        if let line = face.reminderLine { parts.append(line) }
        parts.append(contentsOf: face.recentLines)
        if let missing = face.missingBaby { parts.append(missing) }
        return parts.joined(separator: " ")
    }

    private func missingView(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .multilineTextAlignment(.leading)
            .lineLimit(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func linked<Content: View>(_ card: HomeCard, @ViewBuilder content: () -> Content) -> some View {
        if let destination {
            Link(destination: destination(card)) {
                content()
                    .foregroundStyle(.primary)
            }
        } else {
            content()
        }
    }
}

extension WidgetFace {
    static func make(
        baby: WidgetSnapshot.BabySummary?,
        cards: [HomeCard],
        size: WidgetSize,
        language: ResolvedLanguage,
        volume: VolumeUnit,
        now: Date,
        missingBaby: Bool,
        generatedAt: Date? = nil
    ) -> WidgetFace {
        if missingBaby { return WidgetBoard.missing(language: language) }
        return WidgetBoard.face(
            babyName: baby?.name ?? "",
            care: baby?.care,
            recent: baby?.recent ?? [],
            reminder: baby?.nextReminder,
            cards: cards,
            size: size,
            language: language,
            volume: volume,
            now: now,
            generatedAt: generatedAt
        )
    }
}
