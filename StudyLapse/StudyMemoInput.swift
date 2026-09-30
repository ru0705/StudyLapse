//
//  StudyMemoInput.swift
//  StudyLapse
//

import SwiftUI
import UIKit

enum StudyMemoInputRule {
    static let maximumCharactersPerLine = 10
    static let maximumLines = 1

    static func restricted(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .prefix(maximumLines)
            .map { String($0.prefix(maximumCharactersPerLine)) }
            .joined(separator: "\n")
    }
}

struct StudyMemoTextField: View {
    let placeholder: String
    @Binding var text: String
    var horizontalPadding: CGFloat = 16
    var verticalPadding: CGFloat = 14
    var backgroundColor: Color = StudyTheme.surface

    var body: some View {
        LimitedStudyMemoTextField(placeholder: placeholder, text: $text)
        .frame(height: 22)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct LimitedStudyMemoTextField: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField()
        textField.borderStyle = .none
        textField.font = .systemFont(ofSize: 16, weight: .medium)
        textField.textColor = .label
        textField.tintColor = UIColor(StudyTheme.accent)
        textField.returnKeyType = .done
        textField.delegate = context.coordinator
        textField.addTarget(
            context.coordinator,
            action: #selector(Coordinator.textDidChange(_:)),
            for: .editingChanged
        )
        return textField
    }

    func updateUIView(_ textField: UITextField, context: Context) {
        context.coordinator.parent = self
        textField.placeholder = placeholder

        let restrictedText = StudyMemoInputRule.restricted(text)
        if textField.text != restrictedText {
            textField.text = restrictedText
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: LimitedStudyMemoTextField

        init(parent: LimitedStudyMemoTextField) {
            self.parent = parent
        }

        func textField(
            _ textField: UITextField,
            shouldChangeCharactersIn range: NSRange,
            replacementString replacement: String
        ) -> Bool {
            guard !replacement.contains(where: { $0.isNewline }) else { return false }
            guard let textRange = Range(range, in: textField.text ?? "") else { return false }

            // Let an IME compose its marked text. The completed text is checked when it is committed.
            if textField.markedTextRange != nil {
                return true
            }

            let proposedText = (textField.text ?? "").replacingCharacters(in: textRange, with: replacement)
            return proposedText.count <= StudyMemoInputRule.maximumCharactersPerLine
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            return false
        }

        @objc func textDidChange(_ textField: UITextField) {
            guard textField.markedTextRange == nil else { return }

            let restrictedText = StudyMemoInputRule.restricted(textField.text ?? "")
            if textField.text != restrictedText {
                textField.text = restrictedText
            }
            parent.text = restrictedText
        }
    }
}
