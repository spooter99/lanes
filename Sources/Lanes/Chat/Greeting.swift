import SwiftUI
import AppKit
import LanesCore

/// A conversation with nothing in it yet: one line over the writing box, which then sits in the
/// middle of the page with a few ideas under it (`Composer`).
struct Greeting: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore
    let loading: Bool

    var body: some View {
        GeometryReader { page in
            let small = page.size.width < 620
            Text(loading ? "" : model.project(model.record(chat.id)?.project) != nil ? "What should this chat do?" : model.folder(of: chat.id).map { "What's next for \($0.folderName)?" } ?? "What's next?")
                .font(Theme.greeting(small ? 21 : 30)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center).lineLimit(2)
                .padding(.horizontal, 24).padding(.bottom, small ? 16 : 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .contentShape(Rectangle())
        .modifier(TakesDrops(chat: chat))
    }
}

/// A few ways to begin, under the box. A click sends one.
struct GreetingIdeas: View {
    @Environment(AppModel.self) private var model
    let chat: ChatStore
    private let ideas = ["Explain this project", "Find and fix a bug", "What's left to do here?", "Make a page that shows what this does"]

    var body: some View {
        FlowRow(spacing: 8, centered: true) {
            ForEach(ideas, id: \.self) { idea in
                Button(idea) { withAnimation(.easeOut(duration: 0.2)) { model.sendMessage(idea, to: chat.id) } }.buttonStyle(ChipStyle())
            }
        }
        .padding(.top, 16)
        .opacity(chat.draft.isEmpty && chat.files.isEmpty ? 1 : 0)
        .animation(.easeOut(duration: 0.15), value: chat.draft.isEmpty)
        .allowsHitTesting(chat.draft.isEmpty)
    }
}

/// A small choice in a row of them: a hairline and nothing more, filled when it's the one chosen.
struct ChipStyle: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, selected: selected) }
    private struct Styled: View {
        let configuration: Configuration
        let selected: Bool
        @State private var hovering = false
        var body: some View {
            configuration.label.font(.system(size: 12.5)).lineLimit(1)
                .foregroundStyle(selected || hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkSecondary))
                .padding(.horizontal, 11).frame(height: 28)
                .background(selected ? AnyShapeStyle(Theme.selected) : hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear),
                            in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).strokeBorder(selected ? AnyShapeStyle(.clear) : AnyShapeStyle(Theme.line), lineWidth: 1))
                .contentShape(Rectangle()).onHover { hovering = $0 }
        }
    }
}

/// What the start page says first, by the clock and the name on this Mac.
enum GreetingWords {
    /// With no name in pictures and tests, or when the Mac has none.
    static func now(_ date: Date = Date(), name: String? = Redaction.isOn ? nil : firstName) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        let hello = hour < 5 ? "Working late" : hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        return (name.map { "\(hello), \($0)" } ?? hello) + (hour < 5 ? "?" : "")
    }

    private static let firstName: String? = {
        let first = NSFullUserName().split(separator: " ").first.map(String.init)?.trimmingCharacters(in: .whitespaces)
        return first?.isEmpty == false ? first : nil
    }()
}
