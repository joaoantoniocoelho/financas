import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

private struct CompactLayoutKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True on iPhone-width layouts. The Mac window always uses the regular layout.
    var compactLayout: Bool {
        get { self[CompactLayoutKey.self] }
        set { self[CompactLayoutKey.self] = newValue }
    }
}

extension View {
    /// Mac editors are fixed-width sheets with their buttons at the bottom of the form.
    /// On iOS they are glass bottom sheets with Cancel and Save in the sheet's bar,
    /// so the actions stay visible at the medium detent.
    func editorSheet(_ title: String, width: CGFloat, saveTitle: String = "salvar", saveEnabled: Bool = true, save: (() -> Void)? = nil) -> some View {
        modifier(EditorSheet(title: title, width: width, saveTitle: saveTitle, saveEnabled: saveEnabled, save: save))
    }
}

private struct EditorSheet: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let width: CGFloat
    let saveTitle: String
    let saveEnabled: Bool
    let save: (() -> Void)?

    func body(content: Content) -> some View {
        #if os(macOS)
        content.padding().frame(width: width).navigationTitle(title)
        #else
        NavigationStack {
            content
                .navigationBarTitleDisplayMode(.inline)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text.titled(title).font(AppFont.serif(19, relativeTo: .headline)).foregroundStyle(AppBrand.ink).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button(save == nil ? "fechar" : "cancelar") { dismiss() }.font(AppFont.sans(15)).tint(AppBrand.inkSecondary)
                    }
                    if let save {
                        ToolbarItem(placement: .confirmationAction) {
                            SheetSaveButton(title: saveTitle, enabled: saveEnabled, action: save)
                        }
                    }
                }
        }
        .editorChrome()
        .presentationDetents([.medium, .large])
        #endif
    }
}

#if os(iOS)
private struct SheetSaveButton: View {
    let title: String
    let enabled: Bool
    let action: () -> Void
    var body: some View {
        if #available(iOS 26.0, *) {
            // The label carries the color: on the button, the system's light theme would turn it white.
            Button(action: action) {
                Text(title).font(AppFont.control).foregroundStyle(enabled ? AppBrand.onAccent : AppBrand.inkSecondary)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppBrand.accent)
            .disabled(!enabled)
        } else {
            Button(title, action: action)
                .font(AppFont.control)
                .tint(AppBrand.accentInk)
                .disabled(!enabled)
        }
    }
}

extension View {
    /// The glass bottom sheet. On iOS 26 the system draws the glass, so nothing paints over it.
    func editorChrome() -> some View {
        tint(AppBrand.accent)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(34)
            .modifier(SheetBackground())
    }
}

private struct SheetBackground: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency {
            content.presentationBackground(AppBrand.opaqueGlass)
        } else if #available(iOS 26.0, *) {
            content
        } else {
            content.presentationBackground(.ultraThinMaterial)
        }
    }
}
#endif

/// A `Form` whose rows sit on the sheet as tiles on iOS; a plain `Form` on the Mac.
struct BrandForm<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if os(iOS)
        Form { Group(content: content).listRowBackground(AppBrand.tile).listRowSeparatorTint(AppBrand.line) }
            .font(AppFont.sans(15))
            .foregroundStyle(AppBrand.ink)
        #else
        Form(content: content)
        #endif
    }
}

/// Number input for money. On iOS the text is parsed while typing, so a value is never lost
/// when the user taps Save without dismissing the decimal keypad.
struct DecimalField: View {
    let title: String
    @Binding var value: Double
    init(_ title: String, value: Binding<Double>) { self.title = title; _value = value }

    #if os(macOS)
    var body: some View { TextField(title, value: $value, format: .number) }
    #else
    @State private var text = ""
    var body: some View {
        LabeledContent(title) {
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .onAppear { text = value == 0 ? "" : NumberInput.string(from: value) }
                .onChange(of: text) { _, newValue in value = NumberInput.double(from: newValue) ?? 0 }
        }
    }
    #endif
}

/// Optional whole-number input, such as a day of the month.
struct OptionalIntField: View {
    let title: String
    @Binding var value: Int?
    init(_ title: String, value: Binding<Int?>) { self.title = title; _value = value }

    #if os(macOS)
    var body: some View { TextField(title, value: $value, format: .number) }
    #else
    @State private var text = ""
    var body: some View {
        LabeledContent(title) {
            TextField("—", text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .onAppear { text = value.map(String.init) ?? "" }
                .onChange(of: text) { _, newValue in value = Int(newValue.filter(\.isNumber)) }
        }
    }
    #endif
}

enum NumberInput {
    private static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 2
        return formatter
    }()

    static func string(from value: Double) -> String { formatter.string(from: value as NSNumber) ?? "" }

    static func double(from text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let number = formatter.number(from: trimmed) { return number.doubleValue }
        // Accept either separator, whatever the keypad offers.
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }
}
