import SwiftUI
import LanesCore

extension ChatStore {
    var findings: [String] { ChatFind.entries(entries, with: finding ?? "") }

    func startFinding() {
        if finding == nil { finding = "" }
        findRequests += 1
    }

    /// The match after the one it's on, or before it; round again at either end.
    func find(_ step: Int) {
        let all = findings
        guard !all.isEmpty else { found = nil; return }
        let next = found.flatMap(all.firstIndex).map { ($0 + step + all.count) % all.count } ?? all.count - 1
        found = all[next]
        goTo = all[next]
    }
}

/// ⌘F over a chat: it starts at the newest match, since that's the end you're at.
struct FindBar: View {
    @Bindable var chat: ChatStore
    @FocusState private var focused: Bool

    var body: some View {
        let all = chat.findings, words = chat.finding ?? ""
        HStack(spacing: 2) {
            TextField("", text: Binding(get: { chat.finding ?? "" }, set: { chat.finding = $0 }), prompt: Text("Find in this conversation").foregroundStyle(Theme.inkTertiary))
                .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.ink).focused($focused).frame(width: 200)
                .accessibilityLabel("Find in this conversation")
                .onKeyPress(keys: [.return]) { chat.find($0.modifiers.contains(.shift) ? 1 : -1); return .handled }
                .onKeyPress(.upArrow) { chat.find(-1); return .handled }
                .onKeyPress(.downArrow) { chat.find(1); return .handled }
                .onKeyPress(.escape) { close(); return .handled }
            if !words.isEmpty {
                Text(all.isEmpty ? "Not found" : "\((chat.found.flatMap(all.firstIndex) ?? all.count - 1) + 1) of \(all.count)")
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.inkSecondary).padding(.horizontal, 4)
            }
            Button { chat.find(-1) } label: { Image(systemName: "chevron.up") }.disabled(all.isEmpty)
                .help("Earlier (Return)").accessibilityLabel("Earlier match")
            Button { chat.find(1) } label: { Image(systemName: "chevron.down") }.disabled(all.isEmpty)
                .help("Later (Shift-Return)").accessibilityLabel("Later match")
            Button(action: close) { Image(systemName: "xmark") }.help("Close (Escape)").accessibilityLabel("Close find")
        }
        .buttonStyle(PaneButtonStyle())
        .padding(.leading, 12).padding(.trailing, 5).frame(height: 36)
        .background(Theme.bubble, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .onAppear { focused = true }
        .onChange(of: chat.findRequests) { focused = true }
        .onChange(of: words) { chat.found = nil; chat.find(-1) }
        .onDisappear { chat.found = nil }
        .accessibilityElement(children: .contain)
    }

    private func close() {
        chat.finding = nil
        chat.focusRequests += 1
    }
}

/// Behind the entry ⌘F is on.
struct FoundMark: View {
    let id: String
    let chat: ChatStore

    var body: some View {
        if chat.found == id {
            RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).fill(Theme.caution.opacity(0.14)).padding(.horizontal, -10).padding(.bottom, -4)
        }
    }
}
