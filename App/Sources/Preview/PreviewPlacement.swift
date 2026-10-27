import CoreGraphics
import Foundation

/// Where the preview sits around the caret, chosen in Settings.
struct PreviewPlacement: Equatable {
    enum Vertical: String, CaseIterable {
        case above, inline, below

        var label: String {
            switch self {
            case .above: "위"
            case .inline: "같은 줄"
            case .below: "아래"
            }
        }
    }

    enum Horizontal: String, CaseIterable {
        case left, aligned, right

        var label: String {
            switch self {
            case .left: "커서 왼쪽"
            case .aligned: "커서에 맞춤"
            case .right: "커서 오른쪽"
            }
        }
    }

    var vertical: Vertical
    var horizontal: Horizontal

    static var current: PreviewPlacement {
        get {
            let defaults = UserDefaults.standard
            return PreviewPlacement(
                vertical: Vertical(rawValue: defaults.string(forKey: "previewVertical") ?? "") ?? .below,
                horizontal: Horizontal(rawValue: defaults.string(forKey: "previewHorizontal") ?? "") ?? .aligned)
        }
        set {
            UserDefaults.standard.set(newValue.vertical.rawValue, forKey: "previewVertical")
            UserDefaults.standard.set(newValue.horizontal.rawValue, forKey: "previewHorizontal")
        }
    }

    /// The label's frame for a caret, both in top-left coordinates.
    func frame(of size: CGSize, caret: CGRect) -> CGRect {
        let gap: CGFloat = 4
        // On the caret's own line the label would cover the text after it unless it is
        // beside the caret.
        let horizontal = vertical == .inline && horizontal == .aligned ? .right : horizontal
        let x: CGFloat = switch horizontal {
        case .left: caret.minX - size.width - gap
        case .aligned: caret.minX
        case .right: caret.minX + gap * 2
        }
        let y: CGFloat = switch vertical {
        case .above: caret.minY - size.height - gap
        case .inline: caret.midY - size.height / 2
        case .below: caret.maxY + gap
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
