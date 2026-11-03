#if os(macOS)
import AppKit
#endif
import SwiftUI

private struct CompactMenuDismissKey: EnvironmentKey { static let defaultValue: () -> Void = {} }
extension EnvironmentValues {
    var compactMenuDismiss: () -> Void {
        get { self[CompactMenuDismissKey.self] }
        set { self[CompactMenuDismissKey.self] = newValue }
    }
}

struct CompactActionMenu<Content: View>: View {
    @State private var presented = false
    @ViewBuilder let content: () -> Content
    #if os(iOS)
    var body: some View {
        Menu { content() } label: {
            Image(systemName: "ellipsis").font(.system(size: 15)).foregroundStyle(AppBrand.inkSecondary).frame(width: 36, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).accessibilityLabel("mais ações")
    }
    #else
    var body: some View {
        Button { presented.toggle() } label: {
            Image(systemName: "ellipsis").font(.system(size: 13)).foregroundStyle(AppBrand.inkSecondary).frame(width: 28, height: 28)
        }
        .buttonStyle(.borderless).pointerCursor().help("mais ações")
        .popover(isPresented: $presented, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 2) { content() }
                .padding(6).frame(minWidth: 190, alignment: .leading)
                .environment(\.compactMenuDismiss, { presented = false })
        }
    }
    #endif
}

struct CompactMenuItem: View {
    @Environment(\.compactMenuDismiss) private var dismiss
    let title: String; let role: ButtonRole?; let action: () -> Void
    init(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) { self.title = title; self.role = role; self.action = action }
    var body: some View {
        #if os(iOS)
        Button(title, role: role, action: action)
        #else
        Group {
            if let role { Button(title, role: role) { dismiss(); action() } }
            else { Button(title) { dismiss(); action() } }
        }.buttonStyle(.borderless).pointerCursor().frame(maxWidth: .infinity, alignment: .leading)
        #endif
    }
}
