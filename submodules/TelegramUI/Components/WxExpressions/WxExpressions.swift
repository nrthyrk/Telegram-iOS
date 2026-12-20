import UIKit
import CoreText
import AppBundle

/// Color ligatures leave the original UTF-16 text, selection and entity offsets intact.
public enum WxExpressions {
    public static let codes = [
        "[微笑]", "[撇嘴]", "[色]", "[发呆]", "[得意]", "[流泪]", "[害羞]", "[闭嘴]",
        "[睡]", "[大哭]", "[尴尬]", "[发怒]", "[调皮]", "[呲牙]", "[惊讶]", "[难过]",
        "[囧]", "[抓狂]", "[吐]", "[偷笑]", "[愉快]", "[白眼]", "[傲慢]", "[困]",
        "[惊恐]", "[憨笑]", "[悠闲]", "[咒骂]", "[疑问]", "[嘘]", "[晕]", "[衰]",
        "[骷髅]", "[敲打]", "[再见]", "[擦汗]", "[抠鼻]", "[鼓掌]", "[坏笑]", "[右哼哼]",
        "[鄙视]", "[委屈]", "[快哭了]", "[阴险]", "[亲亲]", "[可怜]", "[笑脸]", "[生病]",
        "[脸红]", "[破涕为笑]", "[恐惧]", "[失望]", "[无语]", "[嘿哈]", "[捂脸]", "[奸笑]",
        "[机智]", "[皱眉]", "[耶]", "[吃瓜]", "[加油]", "[汗]", "[天啊]", "[Emm]",
        "[社会社会]", "[旺柴]", "[好的]", "[打脸]", "[哇]", "[翻白眼]", "[666]", "[让我看看]",
        "[叹气]", "[苦涩]", "[裂开]", "[嘴唇]", "[爱心]", "[心碎]", "[拥抱]", "[强]",
        "[弱]", "[握手]", "[胜利]", "[抱拳]", "[勾引]", "[拳头]", "[OK]", "[合十]",
        "[啤酒]", "[咖啡]", "[蛋糕]", "[玫瑰]", "[凋谢]", "[菜刀]", "[炸弹]", "[便便]",
        "[月亮]", "[太阳]", "[庆祝]", "[礼物]", "[红包]", "[發]", "[福]", "[烟花]",
        "[爆竹]", "[猪头]", "[跳跳]", "[发抖]", "[转圈]", "[加油加油]", "[吐舌]",
    ]

    private static let regular = load("TelegramZWx")
    private static let extra = load("TelegramZWxExtra")
    private static let token = try! NSRegularExpression(pattern: #"\[[^\[\]\s]{1,12}\]"#)
    private static let known = Set(codes)
    private static let extras: Set<String> = ["[加油加油]", "[吐舌]"]

    private static func load(_ name: String) -> CGFont? {
        guard let asset = NSDataAsset(name: "Chat/" + name, bundle: getAppBundle()),
              let provider = CGDataProvider(data: asset.data as CFData) else { return nil }
        return CGFont(provider)
    }

    public static func font(for code: String, size: CGFloat) -> UIFont? {
        guard known.contains(code), let face = extras.contains(code) ? extra : regular else { return nil }
        return CTFontCreateWithGraphicsFont(face, size, nil, nil) as UIFont
    }

    // Ignore unrelated TextKit attributes such as spelling and autocorrection.
    // A token is eligible only when every character is safe to display.
    private static func matches(in text: NSAttributedString, range: NSRange) -> [(NSRange, UIFont)] {
        let source = text.string as NSString
        var result: [(NSRange, UIFont)] = []
        for match in token.matches(in: text.string, range: range) {
            let code = source.substring(with: match.range)
            guard known.contains(code) else { continue }
            var size: CGFloat?
            var eligible = true
            text.enumerateAttributes(in: match.range) { attrs, _, stop in
                guard let base = attrs[.font] as? UIFont,
                      !base.fontDescriptor.symbolicTraits.contains(.traitMonoSpace),
                      attrs[.attachment] == nil, attrs[.link] == nil,
                      attrs[NSAttributedString.Key("Attribute__CustomEmoji")] == nil,
                      attrs[NSAttributedString.Key("Attribute__Spoiler")] == nil,
                      attrs[NSAttributedString.Key("TelegramSpoiler")] == nil else {
                    eligible = false
                    stop.pointee = true
                    return
                }
                size = size ?? base.pointSize
            }
            if eligible, let size, let font = font(for: code, size: size) {
                result.append((match.range, font))
            }
        }
        return result
    }

    public static func decorate(_ text: NSMutableAttributedString, excluding markedRange: NSRange? = nil) {
        guard text.string.contains("[") else { return }
        let expressions = matches(in: text, range: NSRange(location: 0, length: text.length))
        guard !expressions.isEmpty else { return }
        text.beginEditing()
        for (range, font) in expressions {
            if let markedRange, NSIntersectionRange(markedRange, range).length != 0 { continue }
            text.addAttribute(.font, value: font, range: range)
        }
        text.endEditing()
    }

    public static func displayed(_ source: NSAttributedString) -> NSAttributedString {
        guard source.string.contains("[") else { return source }
        let result = NSMutableAttributedString(attributedString: source)
        decorate(result)
        return result
    }

    public static func tokenBeforeCaret(in text: NSAttributedString, at position: Int) -> NSRange? {
        guard position > 0, position <= text.length,
              (text.string as NSString).character(at: position - 1) == 93 else { return nil }
        let start = max(0, position - 14)
        let range = NSRange(location: start, length: position - start)
        return matches(in: text, range: range).last(where: { $0.0.upperBound == position })?.0
    }
}
