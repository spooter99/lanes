import SwiftUI
import LanesCore

/// Over the box of a conversation that was begun outside Lanes, until something is said to it from here:
/// that it's only being read, and what to know before writing.
struct PastNote: View {
    @Environment(AppModel.self) private var model
    let id: UUID

    var body: some View {
        let maker = model.maker(of: id), past = model.crew.pasts[id]
        HStack(alignment: .center, spacing: 9) {
            if past == nil || past?.state == .reading { Spinner(size: 11, quiet: true) } else {
                Image(systemName: symbol(past?.state)).font(.system(size: 12.5)).foregroundStyle(isTrouble(past?.state) ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkTertiary))
            }
            Text(words(maker, past)).font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineLimit(4).textSelection(.enabled)
            Spacer(minLength: 8)
            switch past?.state {
            case .gone?: Button("Remove from the list") { model.removeFromList(id) }.buttonStyle(QuietButtonStyle(compact: true)).fixedSize()
            case .failed?, .openElsewhere?: Button("Look again") { Task { await model.lookAtPast(id, olderThan: 0) } }.buttonStyle(QuietButtonStyle(compact: true)).fixedSize()
            default: EmptyView()
            }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8).frame(minHeight: 38)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .task(id: id) { await model.lookAtPast(id) }
    }

    private func isTrouble(_ state: PastReading.State?) -> Bool {
        switch state { case .gone?, .failed?, .openElsewhere?: true; default: false }
    }

    private func symbol(_ state: PastReading.State?) -> String {
        switch state { case .gone?, .failed?: "exclamationmark.triangle"; case .openElsewhere?: "macwindow.on.rectangle"; default: "clock.arrow.circlepath" }
    }

    private func words(_ maker: Maker, _ past: PastReading?) -> String {
        switch past?.state {
        case nil, .reading?: "Reading what was said…"
        case .gone?: "\(maker.name) doesn't have this conversation any more, so it can't go on."
        case .failed(let words)?: Redaction.text(words)
        case .openElsewhere?: "\(maker.name) has this open somewhere else now. You can read it here. Close it there before you write to it."
        case .read?: "Begun outside Lanes. " + (past?.isCut == true ? "Only its latest part is shown. " : "")
            + (past?.mayBeOpen == true ? "If it's still open in \(maker.program), close it there before you write." : "What you write carries it on, in the same conversation.")
        }
    }
}
