import SwiftUI
import YWCore

struct LayoutCard: View {
    let kind: LayoutKind
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            slotCanvas
                .frame(height: 96)
            Text(title).font(.headline)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(badge)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.green.opacity(0.18), in: Capsule())
                .foregroundStyle(Color.green)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: selected ? 2 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(title)。\(subtitle)。\(badge)")
    }

    private var title: String {
        switch kind {
        case .leftHalf: "左半屏"
        case .rightHalf: "右半屏"
        case .split2: "左右分屏"
        case .split3: "三列"
        case .grid4: "四宫格"
        }
    }

    private var subtitle: String {
        switch kind {
        case .leftHalf: "当前活动组最前面的一个窗口"
        case .rightHalf: "同一个单窗口写入路径"
        case .split2: "两个活动窗口，左到右"
        case .split3: "点选三个窗口，从左到右"
        case .grid4: "四个活动窗口，两行两列"
        }
    }

    private var badge: String {
        "可以应用"
    }

    private var slotCanvas: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.orange.opacity(0.55))
                .frame(width: 8)
                .padding(.vertical, 10)
                .padding(.leading, 8)
            GeometryReader { geo in
                let content = CGRect(x: 22, y: 10, width: geo.size.width - 32, height: geo.size.height - 20)
                ForEach(Array(Self.normalized(kind).enumerated()), id: \.offset) { index, rect in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.accentColor.opacity(selected ? 0.9 : 0.55))
                        .frame(width: rect.width * content.width, height: rect.height * content.height)
                        .overlay(Text("\(index + 1)").font(.caption2.weight(.bold)).foregroundStyle(.white))
                        .position(
                            x: content.minX + (rect.minX + rect.width / 2) * content.width,
                            y: content.minY + (rect.minY + rect.height / 2) * content.height
                        )
                }
            }
        }
    }

    /// Unit square, origin at the top-left of the area to the right of the strip.
    private static func normalized(_ kind: LayoutKind) -> [CGRect] {
        let g: CGFloat = 0.035
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
        switch kind {
        case .leftHalf:
            return [box(0, 0, 0.5 - g / 2, 1)]
        case .rightHalf:
            return [box(0.5 + g / 2, 0, 0.5 - g / 2, 1)]
        case .split2:
            let w = (1 - g) / 2
            return [box(0, 0, w, 1), box(w + g, 0, w, 1)]
        case .split3:
            let w = (1 - 2 * g) / 3
            return (0..<3).map { i in box(CGFloat(i) * (w + g), 0, w, 1) }
        case .grid4:
            let w = (1 - g) / 2
            let h = (1 - g) / 2
            return [box(0, 0, w, h), box(w + g, 0, w, h), box(0, h + g, w, h), box(w + g, h + g, w, h)]
        }
    }
}

struct ScreenMap: View {
    let screen: YRect
    var strip: YRect?
    var slots: [YRect] = []
    var accent: Color = .accentColor

    var body: some View {
        GeometryReader { geo in
            let sw = CGFloat(screen.w)
            let sh = CGFloat(screen.h)
            let scale = min(geo.size.width / max(sw, 1), geo.size.height / max(sh, 1))
            let origin = CGPoint(x: (geo.size.width - sw * scale) / 2, y: (geo.size.height - sh * scale) / 2)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
                    .frame(width: sw * scale, height: sh * scale)
                    .offset(x: origin.x, y: origin.y)
                if let strip {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.orange.opacity(0.45))
                        .frame(width: max(4, CGFloat(strip.w) * scale), height: max(4, CGFloat(strip.h) * scale))
                        .offset(
                            x: origin.x + CGFloat(strip.minX - screen.minX) * scale,
                            y: origin.y + CGFloat(strip.minY - screen.minY) * scale
                        )
                }
                ForEach(Array(slots.enumerated()), id: \.offset) { index, slot in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(accent.opacity(0.78))
                        .overlay(Text("\(index + 1)").font(.caption2.weight(.bold)).foregroundStyle(.white))
                        .frame(width: max(8, CGFloat(slot.w) * scale), height: max(8, CGFloat(slot.h) * scale))
                        .offset(
                            x: origin.x + CGFloat(slot.minX - screen.minX) * scale,
                            y: origin.y + CGFloat(slot.minY - screen.minY) * scale
                        )
                }
            }
        }
    }
}
