import SwiftUI

enum JournalPalette {
    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .black : Color(red: 0.961, green: 0.961, blue: 0.969)
    }

    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.110, green: 0.110, blue: 0.118) : .white
    }

    static func sage(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.388, green: 0.710, blue: 0.529)
            : Color(red: 0.239, green: 0.478, blue: 0.353)
    }
}

struct JournalPage<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                content
            }
            .frame(maxWidth: 660, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, 24)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(JournalPalette.canvas(colorScheme))
    }
}

struct JournalCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(JournalPalette.surface(colorScheme), in: .rect(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
        }
    }
}

struct JournalHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.largeTitle.bold())
            .accessibilityAddTraits(.isHeader)
    }
}
