#if os(iOS)
import LUIAppleBackend
import SwiftUI
import UIKit

struct LGComposerReferenceButton: View {
    let context: LUIAppleExtensionViewContext

    static func register(in registry: LUIAppleExtensionRegistry) throws {
        try registry.register(LUIAppleExtension(
            identifier: "composer-reference-button",
            fingerprint: "lui-extension-v1|25:composer-reference-button|profiles:ios/swiftui|standard-children:0|children:|properties:5:label:string:required:none|events:6:insert[18:caret-utf16-offset:int:required,4:text:string:required]",
            properties: [.init(name: "label", kind: .string, isRequired: true)],
            events: [.init(name: "insert", fields: [
                .init(name: "text", kind: .string, isRequired: true),
                .init(name: "caret-utf16-offset", kind: .int, isRequired: true),
            ])]
        ) { AnyView(LGComposerReferenceButton(context: $0)) })
    }

    var body: some View {
        let _ = context.revision
        Button {
            guard context.isUserInteractionEnabled, let editor = Self.composerEditor(),
                  let insertion = Self.insert(into: editor) else { return }
            try? context.emit(name: "insert", values: [
                "text": .string(insertion.text), "caret-utf16-offset": .int(insertion.caret),
            ])
        } label: {
            Text(verbatim: "[[]]")
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("button.composer.pageReference")
        .accessibilityLabel(Text(verbatim: label))
    }

    private var label: String {
        guard case let .string(label) = context.property("label") else { return "Page reference" }
        return label
    }

    static func insert(into editor: UITextView) -> (text: String, caret: Int)? {
        guard editor.isFirstResponder || editor.becomeFirstResponder() else { return nil }
        if editor.markedTextRange != nil { editor.unmarkText() }
        let brackets = "[[]]"
        editor.insertText(brackets)
        let end = editor.selectedRange.location
        let text = editor.text ?? ""
        let contents = text as NSString
        guard end >= brackets.utf16.count, end <= contents.length,
              contents.substring(with: NSRange(location: end - brackets.utf16.count, length: brackets.utf16.count)) == brackets
        else { return nil }
        let caret = end - 2
        editor.selectedRange = NSRange(location: caret, length: 0)
        return (text, caret)
    }

    private static func composerEditor() -> UITextView? {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows).first(where: \.isKeyWindow) else { return nil }
        func collect(_ view: UIView, inComposer: Bool, editors: inout [(UITextView, Bool)]) {
            guard !view.isHidden, view.alpha > 0 else { return }
            let inComposer = inComposer || view.accessibilityIdentifier == "field.composer"
            if let text = view as? UITextView, text.isEditable {
                editors.append((text, inComposer))
            }
            for child in view.subviews { collect(child, inComposer: inComposer, editors: &editors) }
        }
        var editors: [(UITextView, Bool)] = []
        collect(window, inComposer: false, editors: &editors)
        if let composer = editors.first(where: { $0.1 && $0.0.isFirstResponder }) ?? editors.first(where: { $0.1 }) {
            return composer.0
        }
        // SwiftUI can expose the identifier on the accessibility element instead of its UIView.
        return editors.count == 1 ? editors.first?.0 : nil
    }
}
#endif
