import Foundation
import UIKit
import SwiftUI

/// Regex-based syntax highlighter producing AttributedString for SwiftUI Text.
enum Highlighter {
    private static func color(_ hex: UInt32) -> UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: hex, alpha: 1) : UIColor(hex: 0x000000, alpha: 0)
        }
    }

    private static let keyColor = UIColor { t in t.userInterfaceStyle == .dark ? UIColor(hex: 0x7DA2FF) : UIColor(hex: 0x1D4ED8) }
    private static let stringColor = UIColor { t in t.userInterfaceStyle == .dark ? UIColor(hex: 0x5EEAD4) : UIColor(hex: 0x047857) }
    private static let numberColor = UIColor { t in t.userInterfaceStyle == .dark ? UIColor(hex: 0xFBBF24) : UIColor(hex: 0xB45309) }
    private static let literalColor = UIColor { t in t.userInterfaceStyle == .dark ? UIColor(hex: 0xC4B5FD) : UIColor(hex: 0x7C3AED) }
    private static let tagColor = UIColor { t in t.userInterfaceStyle == .dark ? UIColor(hex: 0xF472B6) : UIColor(hex: 0xBE185D) }
    private static let commentColor = UIColor { t in t.userInterfaceStyle == .dark ? UIColor(hex: 0x7D89AA) : UIColor(hex: 0x64748B) }
    private static let plainColor = UIColor { t in t.userInterfaceStyle == .dark ? UIColor(hex: 0xDCE3F7) : UIColor(hex: 0x1B2238) }

    static func attributed(_ text: String, kind: BodyKind, fontSize: CGFloat = 12.5) -> AttributedString {
        let base = NSMutableAttributedString(string: text, attributes: [
            .font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: plainColor
        ])
        switch kind {
        case .json, .graphql:
            highlightJSON(base)
        case .xml, .html:
            highlightMarkup(base, text: text)
        default:
            break
        }
        return AttributedString(base)
    }

    private static func apply(_ base: NSMutableAttributedString, pattern: String, color: UIColor, options: NSRegularExpression.Options = [.dotMatchesLineSeparators], skipIfAlreadyColored: Bool = true) {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
        let ns = base.string as NSString
        regex.enumerateMatches(in: base.string, options: [], range: NSRange(location: 0, length: ns.length)) { match, _, _ in
            guard let r = match?.range else { return }
            if skipIfAlreadyColored, base.attribute(.foregroundColor, at: r.location, effectiveRange: nil) as? UIColor != plainColor {
                return
            }
            base.addAttribute(.foregroundColor, value: color, range: r)
        }
    }

    private static func highlightJSON(_ base: NSMutableAttributedString) {
        let full = NSRange(location: 0, length: (base.string as NSString).length)
        // Keys: string followed by colon
        if let keyRegex = try? NSRegularExpression(pattern: "\"(?:[^\"\\\\]|\\\\.)*\"(?=\\s*:)", options: []) {
            keyRegex.enumerateMatches(in: base.string, options: [], range: full) { m, _, _ in
                if let r = m?.range { base.addAttribute(.foregroundColor, value: keyColor, range: r) }
            }
        }
        // Strings (fill remaining)
        if let strRegex = try? NSRegularExpression(pattern: "\"(?:[^\"\\\\]|\\\\.)*\"", options: []) {
            strRegex.enumerateMatches(in: base.string, options: [], range: full) { m, _, _ in
                guard let r = m?.range else { return }
                if base.attribute(.foregroundColor, at: r.location, effectiveRange: nil) as? UIColor == plainColor {
                    base.addAttribute(.foregroundColor, value: stringColor, range: r)
                }
            }
        }
        apply(base, pattern: "-?\\b\\d+(?:\\.\\d+)?(?:[eE][+-]?\\d+)?\\b", color: numberColor, options: [])
        apply(base, pattern: "\\b(?:true|false|null)\\b", color: literalColor, options: [])
        apply(base, pattern: "(?://|#).*$", color: commentColor, options: [.anchorsMatchLines])
    }

    private static func highlightMarkup(_ base: NSMutableAttributedString, text: String) {
        let full = NSRange(location: 0, length: (base.string as NSString).length)
        // Comments
        if let comment = try? NSRegularExpression(pattern: "<!--.*?-->", options: [.dotMatchesLineSeparators]) {
            comment.enumerateMatches(in: base.string, options: [], range: full) { m, _, _ in
                if let r = m?.range { base.addAttribute(.foregroundColor, value: commentColor, range: r) }
            }
        }
        // Attribute strings inside tags
        if let attr = try? NSRegularExpression(pattern: "(?<=<[^>]{0,400})[\\w:-]+(?=\\s*=)|(?<==\\s*)\"[^\"]*\"|(?<=<[\\w/:-]+\\s)[\\w:-]+(?==)", options: []) {
            attr.enumerateMatches(in: base.string, options: [], range: full) { m, _, _ in
                guard let r = m?.range else { return }
                let token = (base.string as NSString).substring(with: r)
                let value = token.hasPrefix("\"") ? stringColor : keyColor
                base.addAttribute(.foregroundColor, value: value, range: r)
            }
        }
        // Tag names
        if let tag = try? NSRegularExpression(pattern: "</?[\\w:.-]+|/?>", options: []) {
            tag.enumerateMatches(in: base.string, options: [], range: full) { m, _, _ in
                guard let r = m?.range else { return }
                if base.attribute(.foregroundColor, at: r.location, effectiveRange: nil) as? UIColor == plainColor {
                    base.addAttribute(.foregroundColor, value: tagColor, range: r)
                }
            }
        }
    }
}

/// Scrollable, selectable code block with syntax highlighting.
struct CodeView: View {
    let text: String
    let kind: BodyKind
    var fontSize: CGFloat = 12.5
    var selectable: Bool = true

    var body: some View {
        ScrollView([.horizontal, .vertical], showsIndicators: true) {
            Text(Highlighter.attributed(text, kind: kind, fontSize: fontSize))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(FL.bgElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FL.stroke, lineWidth: 1)
        )
    }
}
