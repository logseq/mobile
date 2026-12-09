#if os(iOS)
import LUIAppleBackend
import SwiftUI
import UIKit

struct LGComposerInput: View {
    static let identifier = "composer-input"
    static let accessibilityIdentifier = "field.composer"
    static let referencePair = "[[]]"
    let context: LUIAppleExtensionViewContext

    static func register(in registry: LUIAppleExtensionRegistry) throws {
        try registry.register(LUIAppleExtension(
            identifier: identifier,
            fingerprint: "lui-extension-v1|14:composer-input|profiles:ios/swiftui|standard-children:0|children:|properties:9:autofocus:bool:required:none,5:caret:int:required:none,11:placeholder:string:required:none,4:text:string:required:none|events:11:text-change[5:title:string:required]",
            properties: [
                .init(name: "autofocus", kind: .bool, isRequired: true),
                .init(name: "caret", kind: .int, isRequired: true),
                .init(name: "placeholder", kind: .string, isRequired: true),
                .init(name: "text", kind: .string, isRequired: true),
            ],
            events: [.init(name: "text-change", fields: [.init(name: "title", kind: .string, isRequired: true)])]
        ) { AnyView(LGComposerInput(context: $0)) })
    }

    var body: some View {
        let _ = context.revision
        let autofocus = context.property("autofocus") == .bool(true)
        let placeholder = string("placeholder")
        let caret: Int? = if case let .int(value) = context.property("caret"), value >= 0 { value } else { nil }
        TextInput(text: string("text"), placeholder: placeholder, autofocus: autofocus, caret: caret) { text in
            try? context.emit(name: "text-change", values: ["title": .string(text)])
        }
    }

    private func string(_ name: String) -> String {
        guard case let .string(value) = context.property(name) else { return "" }
        return value
    }

    private struct TextInput: UIViewRepresentable {
        let text: String
        let placeholder: String
        let autofocus: Bool
        let caret: Int?
        let onChange: (String) -> Void

        func makeCoordinator() -> Coordinator { Coordinator(self) }

        func makeUIView(context: Context) -> TextView {
            let view = TextView()
            view.font = .preferredFont(forTextStyle: .body)
            view.adjustsFontForContentSizeCategory = true
            view.backgroundColor = .clear
            view.textColor = .label
            view.textContainerInset = .zero
            view.textContainer.lineFragmentPadding = 0
            view.accessibilityIdentifier = LGComposerInput.accessibilityIdentifier
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            view.text = text
            view.delegate = context.coordinator
            view.focusPending = autofocus
            return view
        }

        func updateUIView(_ view: TextView, context: Context) {
            let coordinator = context.coordinator
            let focusRequested = autofocus != coordinator.input.autofocus
            let sourceChanged = text != coordinator.input.text
            var nextCaret = caret != coordinator.input.caret ? caret : nil
            coordinator.input = self
            view.placeholderLabel.text = placeholder
            view.accessibilityLabel = placeholder
            if sourceChanged {
                if view.text == text {
                    coordinator.hasUnacknowledgedInput = false
                } else if view.markedTextRange == nil,
                          !view.isFirstResponder || text.isEmpty || !coordinator.hasUnacknowledgedInput {
                    nextCaret = nextCaret ?? view.selectedRange.location
                    view.text = text
                    coordinator.hasUnacknowledgedInput = false
                }
            }
            if let nextCaret, view.markedTextRange == nil, view.text == text {
                view.selectedRange = NSRange(location: min(nextCaret, text.utf16.count), length: 0)
            }
            view.updatePlaceholder()
            if focusRequested { view.requestFocus() }
        }

        func sizeThatFits(_ proposal: ProposedViewSize, uiView: TextView, context: Context) -> CGSize? {
            guard let width = proposal.width, width.isFinite, width > 0, let font = uiView.font else { return nil }
            let naturalHeight = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            return CGSize(width: width, height: max(36, min(naturalHeight, ceil(font.lineHeight * 6))))
        }

        final class Coordinator: NSObject, UITextViewDelegate {
            var input: TextInput
            var hasUnacknowledgedInput = false

            init(_ input: TextInput) { self.input = input }

            func textViewDidChange(_ textView: UITextView) {
                (textView as? TextView)?.updatePlaceholder()
                textView.invalidateIntrinsicContentSize()
                guard textView.markedTextRange == nil else { return }
                hasUnacknowledgedInput = textView.text != input.text
                input.onChange(textView.text)
            }
        }
    }

    final class TextView: UITextView {
        let placeholderLabel = UILabel()
        var focusPending = false

        func updatePlaceholder() {
            if placeholderLabel.superview == nil {
                placeholderLabel.font = .preferredFont(forTextStyle: .body)
                placeholderLabel.adjustsFontForContentSizeCategory = true
                placeholderLabel.textColor = .placeholderText
                placeholderLabel.isAccessibilityElement = false
                placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
                addSubview(placeholderLabel)
                NSLayoutConstraint.activate([
                    placeholderLabel.leadingAnchor.constraint(equalTo: frameLayoutGuide.leadingAnchor),
                    placeholderLabel.topAnchor.constraint(equalTo: frameLayoutGuide.topAnchor),
                    placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: frameLayoutGuide.trailingAnchor),
                ])
            }
            placeholderLabel.isHidden = (text?.isEmpty == false)
        }

        func requestFocus() {
            focusPending = true
            focusIfAttached()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            focusIfAttached()
        }

        private func focusIfAttached() {
            guard focusPending, window != nil else { return }
            focusPending = false
            becomeFirstResponder()
        }

        override func deleteBackward() {
            if markedTextRange == nil, selectedRange.length == 0, selectedRange.location > 0,
               let pair = NativeEditorInputPolicy.emptyPairRange(in: (text ?? "") as NSString,
                   deletingAt: selectedRange.location - 1, text: LGComposerInput.referencePair, deleteOffset: 1) {
                // Selecting the complete pair lets UIKit keep the edit in its normal undo history.
                selectedRange = pair
            }
            super.deleteBackward()
        }
    }
}
#endif
