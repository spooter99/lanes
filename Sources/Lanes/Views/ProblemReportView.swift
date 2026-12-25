import SwiftUI
import AppKit
import LanesCore

/// Help > Report a Problem: everything the report says, before it goes anywhere.
struct ProblemReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var report = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Report a problem").font(Theme.title(18)).foregroundStyle(Theme.ink)
                Text("This is everything that would be shared. Names, emails, folders and keys are taken out. Nothing is sent until you post it on GitHub.")
                    .font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
            }
            ScrollView {
                Text(report.isEmpty ? "Gathering…" : report).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.inkSecondary)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .background(Theme.sunken, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            HStack {
                CopyButton(text: report).buttonStyle(QuietButtonStyle())
                Spacer()
                Button("Continue on GitHub") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report, forType: .string)
                    if let url = ProblemReport.issueURL(repository: AppModel.repository, body: report) { NSWorkspace.shared.open(url) }
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction).disabled(report.isEmpty)
            }
        }
        .padding(20).frame(width: 560, height: 460).background(Theme.canvas)
        .task { report = await model.problemReport() }
    }
}
