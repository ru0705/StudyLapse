//
//  StudyMemoInput.swift
//  StudyLapse
//

import SwiftUI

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
        TextField(placeholder, text: Binding(
            get: { text },
            set: { text = StudyMemoInputRule.restricted($0) }
        ))
        .font(.system(size: 16, weight: .medium, design: .rounded))
        .foregroundStyle(.primary)
        .tint(StudyTheme.accent)
        .lineLimit(1, reservesSpace: true)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
