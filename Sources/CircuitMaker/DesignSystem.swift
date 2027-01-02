import SwiftUI
import AppKit

// MARK: - Palette

extension NSColor {
    static func ps(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }
    convenience init(psHex hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                  green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }
}

/// Restrained native CAD palette. Every token resolves dynamically for light and dark appearance.
enum PSColor {
    static let window = NSColor.ps(light: NSColor(psHex: 0xE9E9EB), dark: NSColor(psHex: 0x1A1B1D))
    static let toolbar = NSColor.ps(light: NSColor(psHex: 0xF1F1F2), dark: NSColor(psHex: 0x222326))
    static let panel = NSColor.ps(light: NSColor(psHex: 0xF6F6F7), dark: NSColor(psHex: 0x1E1F21))
    static let panelRaised = NSColor.ps(light: NSColor(psHex: 0xFFFFFF), dark: NSColor(psHex: 0x28292C))
    static let well = NSColor.ps(light: NSColor(psHex: 0xE2E2E5), dark: NSColor(psHex: 0x17181A))
    static let canvas = NSColor.ps(light: NSColor(psHex: 0xFBFBFC), dark: NSColor(psHex: 0x131416))
    static let boardCanvas = NSColor.ps(light: NSColor(psHex: 0xF4F5F6), dark: NSColor(psHex: 0x101112))
    static let input = NSColor.ps(light: NSColor(psHex: 0xFFFFFF), dark: NSColor(psHex: 0x2C2D30))
    static let hairline = NSColor.ps(light: NSColor(white: 0, alpha: 0.12), dark: NSColor(white: 1, alpha: 0.11))
    static let hairlineStrong = NSColor.ps(light: NSColor(white: 0, alpha: 0.22), dark: NSColor(white: 1, alpha: 0.2))
    static let gridDot = NSColor.ps(light: NSColor(white: 0.15, alpha: 0.30), dark: NSColor(white: 0.85, alpha: 0.24))
    static let gridMajor = NSColor.ps(light: NSColor(white: 0.15, alpha: 0.16), dark: NSColor(white: 0.85, alpha: 0.12))
    static let canvasInk = NSColor.ps(light: NSColor(psHex: 0x1C2B33), dark: NSColor(psHex: 0xE4ECEF))
    static let copperBoard = NSColor.ps(light: NSColor(psHex: 0x17705A), dark: NSColor(psHex: 0x0D3B2C))
    static let hover = NSColor.ps(light: NSColor(white: 0, alpha: 0.055), dark: NSColor(white: 1, alpha: 0.075))
    static let rowSelection = NSColor.controlAccentColor.withAlphaComponent(0.16)
    static var accent: Color { Color.accentColor }
    static let warning = Color.orange
    static let danger = Color.red
    static let success = Color.green
}

// MARK: - Hairlines

struct PSHairline: View {
    var body: some View {
        Rectangle().fill(Color(nsColor: PSColor.hairline)).frame(height: 1)
    }
}
struct PSVHairline: View {
    var body: some View {
        Rectangle().fill(Color(nsColor: PSColor.hairline)).frame(width: 1)
    }
}

// MARK: - Compact controls

struct PSButtonLabel: View {
    var title: String = ""
    let icon: String
    var selected = false
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
            if !title.isEmpty {
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
        }
        .padding(.horizontal, title.isEmpty ? 5 : 7)
        .frame(height: 24)
        .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(0.84))
        .background(selected ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
    }
}

struct PSIconButton: View {
    let icon: String
    var title: String = ""
    var selected = false
    var enabled = true
    var action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 26, height: 24)
                .foregroundStyle(enabled ? (selected ? Color.accentColor : Color.primary.opacity(0.84)) : Color.secondary.opacity(0.4))
                .background(selected ? Color.accentColor.opacity(0.14) : (hovered && enabled ? Color(nsColor: PSColor.hover) : Color.clear),
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(title)
        .accessibilityLabel(title)
        .onHover { hovered = $0 }
    }
}

struct PSLabelButton: View {
    let title: String
    let icon: String
    var selected = false
    var enabled = true
    var tint: Color? = nil
    var action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 12, weight: .medium))
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 7)
            .frame(height: 24)
            .foregroundStyle(!enabled ? Color.secondary.opacity(0.4) : (selected ? Color.accentColor : (tint ?? Color.primary.opacity(0.84))))
            .background(selected ? Color.accentColor.opacity(0.14) : (hovered && enabled ? Color(nsColor: PSColor.hover) : Color.clear),
                        in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(title)
        .onHover { hovered = $0 }
    }
}

/// Compact toolbar menu with the same visual language as icon/label buttons.
struct PSToolMenu<Content: View>: View {
    let icon: String
    var title: String = ""
    var selected = false
    var enabled = true
    var help: String? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        Menu { content() } label: { PSButtonLabel(title: title, icon: icon, selected: selected) }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(!enabled)
            .help(help ?? (title.isEmpty ? icon : title))
    }
}

struct PSSegmented<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var height: CGFloat = 21
    var fontSize: CGFloat = 10.5
    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Button { selection = option.value } label: {
                    Text(option.title).font(.system(size: fontSize, weight: .medium))
                        .lineLimit(1)
                        .padding(.horizontal, 7).frame(height: height)
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(selection == option.value ? Color.primary : Color.secondary)
                        .background(selection == option.value ? Color(nsColor: PSColor.panelRaised) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 4))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color(nsColor: PSColor.well), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
    }
}

struct PSSearchField: View {
    var placeholder = "Search"
    @Binding var text: String
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain).font(.system(size: 11.5))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 7).frame(height: 24)
        .background(Color(nsColor: PSColor.input), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: PSColor.hairlineStrong), lineWidth: 0.5))
    }
}

struct PSBadge: View {
    let text: String
    var color: Color = .secondary
    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
            .lineLimit(1)
    }
}

struct PSEmptyState: View {
    let icon: String
    let title: String
    var message: String = ""
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 22, weight: .light)).foregroundStyle(.tertiary)
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            if !message.isEmpty {
                Text(message).font(.system(size: 11)).foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
    }
}

/// Centered onboarding prompt for an empty workspace. Appears only while the
/// workspace has nothing to show, and disappears as soon as real content exists.
struct PSWorkspacePrompt<Actions: View>: View {
    let icon: String
    let title: String
    let message: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(Color.accentColor.opacity(0.12)).frame(width: 40, height: 40)
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }
            VStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) { actions() }
                .padding(.top, 2)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: 380)
        .background(Color(nsColor: PSColor.panel).opacity(0.97), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .stroke(Color(nsColor: PSColor.hairlineStrong), lineWidth: 0.5))
        .shadow(color: Color.black.opacity(0.16), radius: 12, x: 0, y: 4)
    }
}

struct PSSectionTitle: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: 5) {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(.secondary)
            if let trailing {
                Text(trailing).font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
    }
}

struct PSInspectorSection<Content: View>: View {
    let title: String
    var trailing: String? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            PSSectionTitle(title: title, trailing: trailing)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PSBrowserRow: View {
    var icon: String? = nil
    var iconColor: Color? = nil
    let title: String
    var subtitle: String? = nil
    var badge: String? = nil
    var badgeColor: Color = .secondary
    var selected = false
    var action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(iconColor ?? (selected ? Color.accentColor : Color.secondary))
                        .frame(width: 15)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 11.5, weight: selected ? .medium : .regular))
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.88))
                    if let subtitle {
                        Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 2)
                if let badge { PSBadge(text: badge, color: badgeColor) }
            }
            .padding(.horizontal, 6).padding(.vertical, 3.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color(nsColor: PSColor.rowSelection) : (hovered ? Color(nsColor: PSColor.hover) : Color.clear),
                        in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

extension View {
    /// Compact form field chrome used across inspectors.
    func psField() -> some View {
        self.textFieldStyle(.plain)
            .font(.system(size: 11.5))
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(Color(nsColor: PSColor.input), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(nsColor: PSColor.hairlineStrong), lineWidth: 0.5))
    }
    func psDialogField() -> some View {
        self.textFieldStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 7)
            .frame(height: 26)
            .background(Color(nsColor: PSColor.input), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: PSColor.hairlineStrong), lineWidth: 0.5))
    }
    func psDialogEditor() -> some View {
        self.font(.system(size: 11.5, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(6)
            .background(Color(nsColor: PSColor.input), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: PSColor.hairlineStrong), lineWidth: 0.5))
    }
    func psInspectorBackground() -> some View {
        self.background(Color(nsColor: PSColor.panel))
    }
}

struct PSFieldLabel: View {
    let title: String
    var body: some View {
        Text(title).font(.system(size: 10.5)).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
    }
}

// MARK: - Dialog chrome

enum PSDialogMessageTone {
    case neutral, success, warning, error

    var color: Color {
        switch self {
        case .neutral: return .secondary
        case .success: return PSColor.success
        case .warning: return PSColor.warning
        case .error: return PSColor.danger
        }
    }
    var icon: String? {
        switch self {
        case .neutral: return nil
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "exclamationmark.circle.fill"
        }
    }
}

enum PSDialogButtonStyle {
    case primary, secondary, destructive
}

struct PSDialogButton: View {
    let title: String
    var icon: String? = nil
    var style: PSDialogButtonStyle = .secondary
    var enabled = true
    var compact = false
    var shortcut: KeyboardShortcut? = nil
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        button
            .disabled(!enabled)
            .onHover { hovered = $0 }
    }

    @ViewBuilder private var button: some View {
        if let shortcut {
            baseButton.keyboardShortcut(shortcut)
        } else {
            baseButton
        }
    }

    private var baseButton: some View {
        Button(action: action) {
            HStack(spacing: compact ? 4 : 5) {
                if let icon {
                    Image(systemName: icon).font(.system(size: compact ? 10.5 : 11, weight: .semibold))
                }
                Text(title).font(.system(size: compact ? 11 : 12, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, compact ? 8 : 11)
            .frame(height: compact ? 24 : 28)
            .foregroundStyle(foreground)
            .background(fill, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(stroke, lineWidth: 0.5))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
    }

    private var foreground: Color {
        switch style {
        case .primary: return .white
        case .secondary: return Color.primary.opacity(0.88)
        case .destructive: return PSColor.danger
        }
    }

    private var fill: Color {
        switch style {
        case .primary: return hovered ? Color.accentColor.opacity(0.86) : Color.accentColor
        case .secondary: return Color(nsColor: hovered ? PSColor.well : PSColor.panelRaised)
        case .destructive: return PSColor.danger.opacity(hovered ? 0.16 : 0.10)
        }
    }

    private var stroke: Color {
        switch style {
        case .primary: return Color.clear
        case .secondary: return Color(nsColor: PSColor.hairlineStrong)
        case .destructive: return PSColor.danger.opacity(0.32)
        }
    }
}

struct PSMenuField<Content: View>: View {
    let title: String
    var width: CGFloat? = nil
    var enabled = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        Menu { content() } label: {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7)
            .frame(height: 26)
            .foregroundStyle(enabled ? Color.primary.opacity(0.92) : Color.secondary.opacity(0.5))
            .background(Color(nsColor: PSColor.input), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5)
                .stroke(Color(nsColor: PSColor.hairlineStrong), lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(width: width)
        .disabled(!enabled)
    }
}

struct PSDialogHeader<Trailing: View>: View {
    let icon: String
    let title: String
    var subtitle: String = ""
    var tint: Color = .accentColor
    var badges: [(String, Color)] = []
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .semibold))
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !badges.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(badges.indices, id: \.self) { index in
                            PSBadge(text: badges[index].0, color: badges[index].1)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
}

extension PSDialogHeader where Trailing == EmptyView {
    init(icon: String, title: String, subtitle: String = "", tint: Color = .accentColor,
         badges: [(String, Color)] = []) {
        self.init(icon: icon, title: title, subtitle: subtitle, tint: tint, badges: badges,
                  trailing: { EmptyView() })
    }
}

struct PSDialogFooter<Actions: View>: View {
    var message: String = ""
    var tone: PSDialogMessageTone = .neutral
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 0) {
            PSHairline()
            HStack(spacing: 10) {
                if !message.isEmpty {
                    HStack(alignment: .top, spacing: 5) {
                        if let icon = tone.icon {
                            Image(systemName: icon)
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.top, 1)
                        }
                        Text(message)
                            .font(.system(size: 11))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(tone.color)
                    .help(message)
                }
                Spacer(minLength: 8)
                actions()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 52)
            .background(Color(nsColor: PSColor.toolbar))
        }
    }
}

struct PSDialogCard<Content: View>: View {
    var title: String? = nil
    var icon: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                HStack(spacing: 6) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Text(title).font(.system(size: 12, weight: .semibold))
                }
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
    }
}

struct PSDialogFieldRow<Content: View>: View {
    let label: String
    var labelWidth: CGFloat = 150
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
            content()
        }
    }
}

/// Subtle dot grid used behind symbol, footprint, and board previews in dialogs.
struct PSDialogPreviewGrid: View {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 16
            let color = Color(nsColor: PSColor.gridDot).opacity(0.55)
            var y: CGFloat = step
            while y < size.height {
                var x: CGFloat = step
                while x < size.width {
                    context.fill(Path(ellipseIn: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5)),
                                 with: .color(color))
                    x += step
                }
                y += step
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Context bar

private struct PSContextBarMaxXKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private let psContextBarSpace = "CircuitMaker.ContextBar"

/// Horizontal strip of workspace controls above the canvas. Controls scroll when the
/// center column is narrow; a trailing fade hints at off-screen controls and disappears
/// once the bar is scrolled to the end.
struct PSContextBar<Content: View>: View {
    var spacing: CGFloat = 4
    var verticalPadding: CGFloat = 4
    @ViewBuilder var content: () -> Content
    @State private var contentMaxX: CGFloat = 0
    @State private var viewportWidth: CGFloat = 0

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: spacing) { content() }
                .padding(.horizontal, 10)
                .padding(.vertical, verticalPadding)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: PSContextBarMaxXKey.self,
                                           value: proxy.frame(in: .named(psContextBarSpace)).maxX)
                })
        }
        .coordinateSpace(.named(psContextBarSpace))
        .scrollIndicators(.hidden)
        .background(Color(nsColor: PSColor.toolbar))
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { viewportWidth = proxy.size.width }
                .onChange(of: proxy.size.width) { _, width in viewportWidth = width }
        })
        .onPreferenceChange(PSContextBarMaxXKey.self) { maxX in contentMaxX = maxX }
        .overlay(alignment: .trailing) {
            if viewportWidth > 0 && contentMaxX > viewportWidth + 0.5 {
                let bar = Color(nsColor: PSColor.toolbar)
                ZStack(alignment: .trailing) {
                    LinearGradient(stops: [.init(color: bar.opacity(0), location: 0),
                                           .init(color: bar, location: 0.58),
                                           .init(color: bar, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(Color.secondary.opacity(0.9))
                        .padding(.trailing, 3)
                }
                .frame(width: 36)
                .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - AppKit bridges

/// Draggable panel divider. `vertical` handles sit between columns (resize width); `horizontal`
/// handles sit between rows (resize height). Double-click invokes the collapse callback.
struct PanelResizeHandle: NSViewRepresentable {
    enum Axis { case vertical, horizontal }
    var axis: Axis
    var onDrag: (CGFloat) -> Void
    var onEnd: () -> Void = {}
    var onDoubleClick: () -> Void = {}
    func makeNSView(context: Context) -> ResizeHandleView {
        let v = ResizeHandleView()
        v.axis = axis; apply(to: v)
        return v
    }
    func updateNSView(_ v: ResizeHandleView, context: Context) {
        v.axis = axis; apply(to: v)
    }
    private func apply(to v: ResizeHandleView) {
        v.onDrag = onDrag; v.onEnd = onEnd; v.onDoubleClick = onDoubleClick
        v.window?.invalidateCursorRects(for: v)
    }
}

@MainActor final class ResizeHandleView: NSView {
    var axis: PanelResizeHandle.Axis = .vertical
    var onDrag: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    private var last = NSPoint.zero
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: axis == .vertical ? .resizeLeftRight : .resizeUpDown)
    }
    override func draw(_ dirtyRect: NSRect) {
        psClipBackingLayerToBounds()
        PSColor.hairline.setFill()
        if axis == .vertical {
            NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height).fill()
        } else {
            NSRect(x: 0, y: bounds.midY - 0.5, width: bounds.width, height: 1).fill()
        }
    }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(); return }
        last = event.locationInWindow
    }
    override func mouseDragged(with event: NSEvent) {
        let p = event.locationInWindow
        let dx = p.x - last.x, dy = p.y - last.y
        last = p
        onDrag?(axis == .vertical ? dx : dy)
    }
    override func mouseUp(with event: NSEvent) { onEnd?() }
}

/// Invisible view that lets the hidden-title-bar window be dragged from empty toolbar space.
struct WindowDragView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragNSView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

final class DragNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

extension NSView {
    /// AppKit sometimes attaches a window-sized backing content layer to custom-drawn
    /// views hosted inside SwiftUI. Clipping the view's own layer to its bounds keeps
    /// that oversized layer from painting over sibling views outside the viewport.
    func psClipBackingLayerToBounds() {
        wantsLayer = true
        layer?.masksToBounds = true
    }
}

/// Grabs the hosting NSWindow to apply titlebar-independent chrome tweaks.
struct WindowAccessor: NSViewRepresentable {
    var configure: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { if let w = v.window { configure(w) } }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { if let w = nsView.window { configure(w) } }
    }
}
