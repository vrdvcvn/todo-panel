import SwiftUI

/// A side-to-side wobble: three swings each time `rings` goes up by one.
struct Shake: GeometryEffect {
    var rings: CGFloat

    var animatableData: CGFloat {
        get { rings }
        set { rings = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 4 * sin(rings * .pi * 6), y: 0))
    }
}

/// A task's time as two tiny lines of equal width, at the row's right edge.
struct ReminderStamp: View {
    let reminder: Reminder

    static var width: CGFloat { 29 * Theme.scale }

    var body: some View {
        let stamp = reminder.stamp()
        let overdue = reminder.isOverdue()
        VStack(spacing: 2) {
            line(stamp.top, overdue ? Theme.danger : Theme.primary)
            line(stamp.bottom, overdue ? Theme.danger : Theme.dim)
        }
        .help(reminder.fullText())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("reminder \(reminder.fullText())")
    }

    /// Spread glyph by glyph, so "MON" and "17:00" end up the same width.
    private func line(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(text.enumerated()), id: \.offset) { index, character in
                if index > 0 { Spacer(minLength: 0) }
                Text(String(character)).fixedSize()
            }
        }
        .font(.system(size: 9 * Theme.scale, weight: .semibold, design: .monospaced))
        .foregroundStyle(color)
        .frame(width: Self.width, height: 9 * Theme.scale)
    }
}
