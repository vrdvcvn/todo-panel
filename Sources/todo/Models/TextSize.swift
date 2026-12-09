import CoreGraphics

/// How large the task text is drawn. Chosen in settings.
enum TextSize: String, CaseIterable {
    case normal, large, larger

    var scale: CGFloat {
        switch self {
        case .normal: return 1
        case .large: return 1.15
        case .larger: return 1.3
        }
    }

    /// The one after this, going round: settings has a single button.
    var next: TextSize {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}
