import SwiftUI

struct WorkspaceSearch: View {
    let placeholder: String
    @Binding var query: String
    var findShortcut = false
    var submit: (() -> Void)? = nil
    @FocusState private var focused: Bool
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        HStack(spacing: 3) {
            Button { focused = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(focused ? HandworkStyle.inkAccent : HandworkStyle.textSecondary)
                    .frame(width: 22, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusable(false)
            .keyboardShortcut(findShortcut ? KeyboardShortcut("f", modifiers: .command) : nil)
            .accessibilityHidden(true)
            .help(findShortcut ? "搜索（⌘F）" : placeholder)
            TextField(placeholder, text: $query,
                      prompt: Text(verbatim: placeholder).foregroundColor(HandworkStyle.textSecondary))
                .textFieldStyle(.plain).font(HandworkStyle.bodyFont).foregroundStyle(HandworkStyle.textPrimary)
                .focused($focused).accessibilityLabel(placeholder)
                .onSubmit { submit?() }
                .onKeyPress(.escape) {
                    guard focused, (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return .ignored }
                    if query.isEmpty { focused = false } else { query = "" }
                    return .handled
                }
            if !query.isEmpty {
                Button {
                    query = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12))
                }
                .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.mini)
                .accessibilityLabel("清除搜索").help("清除搜索")
            }
        }
        .padding(.leading, 5).padding(.trailing, query.isEmpty ? 10 : 3).frame(height: 30)
        .background(focused ? HandworkStyle.surface : HandworkStyle.surfaceElevated, in: shape)
        .overlay {
            shape.strokeBorder(focused ? HandworkStyle.accent : HandworkStyle.strokeStrong,
                               lineWidth: focused ? 1.5 : HandworkStyle.hairline(scale)).allowsHitTesting(false)
        }
        .shadow(color: focused ? HandworkStyle.accent.opacity(0.12) : .clear, radius: 2)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: focused)
    }
}
