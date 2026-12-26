import SwiftUI
import AppKit
import LanesCore

/// What came of one task: a card for each agent, the one thing to do about it ("Keep this one"), and under
/// them every file they changed with each one's own lines.
struct CompareView: View {
    @Environment(AppModel.self) private var model
    let run: TogetherRun
    /// The files' columns beside each other, or under each other.
    @AppStorage("compareBeside") private var beside = true
    @State private var closed: Set<String> = []
    @State private var opened: Set<String> = []
    @State private var readsAnswers = false

    /// The least a card and a column of lines can do with.
    private static let leastCard: CGFloat = 236, leastColumn: CGFloat = 280
    static let most: CGFloat = 1240

    var body: some View {
        let seats = model.shown(seats: run)
        GeometryReader { geo in
            let side: CGFloat = geo.size.width < 640 ? 16 : 28, width = min(Self.most, geo.size.width - side * 2)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    cards(seats, width).padding(.top, 14)
                    VStack(alignment: .leading, spacing: 10) { strips(seats) }.padding(.top, 14)
                    if readsAnswers || run.place == .answers { answers(seats, width).padding(.top, 26) }
                    files(seats, width).padding(.top, 26)
                }
                .frame(width: max(0, width), alignment: .leading).padding(.bottom, 48)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Theme.canvas)
        .onAppear { model.together.onScreen.formUnion(run.seats.map(\.id)) }.onDisappear { model.together.onScreen.subtract(run.seats.map(\.id)) }
        .task {
            // Those still at it are looked at now and then: git is asked what changed so far.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard NSApp.isSeen else { continue }
                for seat in model.open(seats: run) where model.state(seat) == .working && model.together.reading[seat.id] == nil { await model.readSeat(seat.id) }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Results")
    }

    // MARK: The cards

    private func cards(_ seats: [TogetherRun.Seat], _ width: CGFloat) -> some View {
        let gap: CGFloat = 12, fits = max(1, Int((width + gap) / (Self.leastCard + gap)))
        // Three where only two fit go under each other: one left over looks like the odd one out.
        let columns = fits >= seats.count ? max(1, seats.count) : seats.count == 4 && fits >= 2 ? 2 : 1
        let rows = stride(from: 0, to: seats.count, by: columns).map { Array(seats[$0..<min($0 + columns, seats.count)]) }
        return VStack(spacing: gap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { row, inRow in
                HStack(alignment: .top, spacing: gap) {
                    ForEach(Array(inRow.enumerated()), id: \.element.id) { column, seat in
                        SeatCard(run: run, seat: seat, isAlone: seats.count == 1, readsAll: readsAnswers || run.place == .answers) { withAnimation(.easeOut(duration: 0.18)) { readsAnswers.toggle() } }
                            .modifier(Lands(index: row * columns + column, isNew: true))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: What was just done, or stood in the way

    @ViewBuilder private func strips(_ seats: [TogetherRun.Seat]) -> some View {
        let folder = (run.folder as NSString).lastPathComponent
        if let trouble = model.together.trouble[run.id], let seat = run[seat: trouble.seat] {
            TroubleStrip(run: run, seat: seat, trouble: trouble)
        }
        if let kept = run.kept, let seat = run[seat: kept.seat] {
            let others = seats.filter { $0.id != seat.id && $0.hasCopy }
            Strip(symbol: "checkmark.circle.fill", tint: Theme.good, title: "\(model.name(of: seat, in: run))'s changes are in \(folder) now. Nothing is committed.", lines: keptNotes(kept.what)) {
                Button("Undo") { Task { await model.undoKept(run) } }.buttonStyle(QuietButtonStyle(compact: true)).help("Takes them out again, and puts back what was there")
                if seats.count == 1, seat.hasCopy, model.together.leaving[run.id] == nil {
                    Button("Remove its copy") { Task { await model.leave([seat], of: run) } }.buttonStyle(QuietButtonStyle(compact: true)).help("The conversation stays, to read. You're told first if anything would be lost.")
                }
                if !others.isEmpty, model.together.leaving[run.id] == nil {
                    Button(others.count == 1 ? "Remove the other copy…" : "Remove the other copies…") { Task { await model.leave(others, of: run) } }.buttonStyle(QuietButtonStyle(compact: true))
                        .help("The conversations stay. You're told first what would be lost.")
                }
            }
            .disabled(model.together.busy != nil)
        }
        if let leaving = model.together.leaving[run.id] {
            Strip(symbol: "exclamationmark.triangle.fill", tint: Theme.caution, title: leaving.copies.count == 1 ? "This isn't in your project, and goes with the copy:" : "This isn't in your project, and goes with the copies:",
                  lines: leaving.copies.filter { !$0.losses.isEmpty }.map { copy in "\(run[seat: copy.id].map { model.name(of: $0, in: run) } ?? "An agent"): " + copy.losses.map(\.words).joined(separator: "; ") } + [leaving.isEmpty ? "It's committed, so it stays on the branch \(leaving.copies.first.flatMap { run[seat: $0.id]?.copy?.branch } ?? "") without the copy." : ProjectCopy.after(leaving.copies.flatMap(\.losses))]) {
                Button(leaving.copies.count == 1 ? "Remove it" : "Remove them", role: .destructive) { Task { await model.remove(leaving, of: run) } }.buttonStyle(QuietButtonStyle(compact: true))
                Button(leaving.copies.count == 1 ? "Keep it" : "Keep them") { withAnimation(.easeOut(duration: 0.15)) { model.together.leaving[run.id] = nil } }.buttonStyle(QuietButtonStyle(compact: true))
            }
            .disabled(model.together.busy != nil)
        }
        if let said = model.together.said[run.id] { Strip(symbol: "checkmark.circle", tint: Theme.inkSecondary, title: said, lines: []) { EmptyView() } }
        if seats.count > 1, model.isSettled(run), seats.filter({ model.state($0) == .done }).count > 1 {
            HStack(spacing: 6) {
                Text(run.kept == nil ? "Something good in more than one?" : "Something good in the others too?").font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                Menu { MixChoices(run: run) } label: { HStack(spacing: 5) { Image(systemName: "arrow.triangle.merge").font(.system(size: 11)).accessibilityHidden(true); Text("Mix them") }.foregroundStyle(Theme.ink) }.modifier(QuietMenu())
                    .help("One of them gets the others' answers and changes, and takes the best of each. You read the message over before it goes.")
            }
            .padding(.leading, 2)
        }
    }

    private func keptNotes(_ kept: ProjectCopy.Kept) -> [String] {
        func list(_ paths: [String]) -> String { paths.prefix(3).joined(separator: ", ") + (paths.count > 3 ? " and \(paths.count - 3) more" : "") }
        return [kept.joined.isEmpty ? nil : "You had changed \(list(kept.joined)) too: both are in \(kept.joined.count == 1 ? "it" : "them").",
                kept.leftOut.isEmpty ? nil : "Not brought along: \(list(kept.leftOut)).",
                run.kept.flatMap { run[seat: $0.seat]?.sum?.made }.map { "\(CopyWords.list($0)) stayed in its copy: git ignores \($0.count == 1 ? "it" : "them")." }].compactMap { $0 }
    }

    // MARK: The answers

    private func answers(_ seats: [TogetherRun.Seat], _ width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(seats.count == 1 ? "Its answer" : "Their answers").font(Theme.sectionTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            columns(seats, width) { seat in
                VStack(alignment: .leading, spacing: 10) {
                    if seats.count > 1 { whose(seat) }
                    if let words = model.together.results[seat.id]?.answer.words, !words.isEmpty {
                        MarkdownView(text: Redaction.text(words), size: 13.5, lineSpacing: 4.5).equatable().environment(\.proseFolder, model.folder(of: seat.id)?.path)
                    } else { Text(model.state(seat).isUnderWay ? "Not yet" : "It gave no answer").font(.system(size: 13)).foregroundStyle(Theme.inkTertiary) }
                }
                .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            }
        }
        .environment(model.chat(seats.first?.id ?? run.id))
    }

    private func whose(_ seat: TogetherRun.Seat) -> some View {
        HStack(spacing: 6) {
            MakerMark(maker: seat.pick.maker, size: 12)
            Text(model.name(of: seat, in: run)).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
        }
    }

    /// Beside each other while there's room, or two and two, else under each other.
    private func columns(_ seats: [TogetherRun.Seat], _ width: CGFloat, @ViewBuilder _ content: @escaping (TogetherRun.Seat) -> some View) -> some View {
        let across = !beside ? 1 : fits(seats.count, width) ? max(1, seats.count) : fits(2, width) ? 2 : 1
        let rows = stride(from: 0, to: seats.count, by: across).map { Array(seats[$0..<min($0 + across, seats.count)]) }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(rows, id: \.first?.id) { row in
                HStack(alignment: .top, spacing: 8) {
                    ForEach(row) { content($0) }
                    // The last of three stays as wide as the ones above it.
                    ForEach(row.count..<across, id: \.self) { _ in Color.clear.frame(height: 0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func fits(_ count: Int, _ width: CGFloat) -> Bool { width >= CGFloat(count) * (Self.leastColumn + 8) }

    // MARK: The files

    @ViewBuilder private func files(_ seats: [TogetherRun.Seat], _ width: CGFloat) -> some View {
        let results = model.together.results, shared = SharedFile.all(seats.map { ($0.id, results[$0.id]?.files.map(\.path) ?? []) })
        let known = seats.contains { results[$0.id] != nil }
        if !shared.isEmpty {
            LazyVStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(seats.count == 1 ? "What it changed" : "What they changed").font(Theme.sectionTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    Text(count(shared, seats.count)).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).lineLimit(1)
                    Spacer(minLength: 8)
                    if seats.count > 1, fits(2, width) {
                        QuietSwitch(choices: [(true, "Side by side"), (false, "One after another")], selection: $beside.animation(.easeOut(duration: 0.18))).fixedSize()
                    }
                    let all = shared.allSatisfy { isOpen($0, shared) }
                    Button { withAnimation(.easeOut(duration: 0.15)) { fold(all, shared) } } label: { Image(systemName: all ? "rectangle.compress.vertical" : "rectangle.expand.vertical") }
                        .buttonStyle(PaneButtonStyle()).help(all ? "Fold every file" : "Open every file").accessibilityLabel(all ? "Fold every file" : "Open every file")
                }
                .padding(.bottom, 4)
                ForEach(shared) { file in
                    let touched = seats.filter { file.seats.contains($0.id) }, open = isOpen(file, shared)
                    VStack(alignment: .leading, spacing: 0) {
                        FileRow(file: file, touched: touched.map { ($0, results[$0.id]?.files.first { $0.path == file.path }) }, open: open) { withAnimation(.easeOut(duration: 0.15)) { toggle(file, shared) } }
                        if open {
                            // Those who left it alone have no column: the row's marks say who changed it.
                            columns(touched, width) { seat in
                                if let change = results[seat.id]?.files.first(where: { $0.path == file.path }) {
                                    ChangeColumn(maker: seat.pick.maker, name: touched.count > 1 ? model.name(of: seat, in: run) : nil, file: change, sameAs: same(seat, as: touched, in: file.path))
                                }
                            }
                            .padding([.horizontal, .bottom], 8)
                        }
                    }
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                }
            }
        } else if known, run.place != .answers, seats.allSatisfy({ [.done, .stopped].contains(model.state($0)) }) {
            Text(seats.count == 1 ? "It changed no files." : "None of them changed a file.").font(.system(size: 13)).foregroundStyle(Theme.inkTertiary).frame(maxWidth: .infinity).padding(.vertical, 20)
        }
    }

    private func count(_ shared: [SharedFile], _ seats: Int) -> String {
        let files = shared.count == 1 ? "1 file" : "\(shared.count) files", all = shared.filter { $0.seats.count == seats }.count
        guard seats > 1, all > 0 else { return files }
        return "\(files), \(all == shared.count ? "" : "\(all) of them ")changed by \(seats == 2 ? "both" : "all \(seats)")"
    }

    /// The same lines as one before it has: said, rather than shown again.
    private func same(_ seat: TogetherRun.Seat, as all: [TogetherRun.Seat], in path: String) -> String? {
        func lines(_ seat: TogetherRun.Seat) -> [FileChange.Line]? { model.together.results[seat.id]?.files.first { $0.path == path }?.change.lines }
        guard let mine = lines(seat), !mine.isEmpty, let first = all.prefix(while: { $0.id != seat.id }).first(where: { lines($0) == mine }) else { return nil }
        return model.name(of: first, in: run)
    }

    /// A few files are open from the start; many are a list first.
    private func isOpen(_ file: SharedFile, _ shared: [SharedFile]) -> Bool {
        opened.contains(file.path) || !closed.contains(file.path) && (shared.count <= 6 || shared.prefix(2).contains(file))
    }

    private func toggle(_ file: SharedFile, _ shared: [SharedFile]) {
        if isOpen(file, shared) { closed.insert(file.path); opened.remove(file.path) } else { opened.insert(file.path); closed.remove(file.path) }
    }

    private func fold(_ all: Bool, _ shared: [SharedFile]) {
        let paths = Set(shared.map(\.path))
        (opened, closed) = all ? ([], paths) : (paths, [])
    }
}

/// One agent's result: how it says it went, what it took, what it changed, and keeping it.
private struct SeatCard: View {
    @Environment(AppModel.self) private var model
    let run: TogetherRun
    let seat: TogetherRun.Seat
    let isAlone: Bool
    let readsAll: Bool
    let readAll: () -> Void
    @State private var hovering = false

    var body: some View {
        let state = model.state(seat), result = model.together.results[seat.id], isKept = run.kept?.seat == seat.id
        let isChosen = !isAlone && model.together.chosen[run.id] == seat.id
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                SeatMark(maker: seat.pick.maker, state: state, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(seat.pick.maker.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink).fixedSize()
                    if let name = model.modelName(of: seat) { Text(name).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).truncationMode(.tail) }
                }
                Spacer(minLength: 6)
                SeatTime(seat: seat, state: state).font(.system(size: 12)).layoutPriority(1)
            }
            .lineLimit(1)
            if run.place != .answers || state != .done { said(state, result).frame(maxWidth: .infinity, alignment: .leading) }
            Spacer(minLength: 0)
            if seat.hasBegun, seat.problem == nil { facts(state, result) }
            actions(state, result, isChosen || isAlone, isKept)
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .strokeBorder(isKept ? AnyShapeStyle(Theme.good.opacity(0.8)) : isChosen ? AnyShapeStyle(seat.pick.maker.tint.opacity(0.75)) : hovering ? AnyShapeStyle(Theme.inkTertiary.opacity(0.4)) : AnyShapeStyle(Theme.line), lineWidth: isKept || isChosen ? 1.5 : 1)
        }
        .opacity(run.kept != nil && !isKept && !hovering ? 0.62 : 1)
        .contentShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .onTapGesture { choose() }.onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.18), value: isChosen).animation(.easeOut(duration: 0.25), value: run.kept?.seat)
        .accessibilityElement(children: .contain).accessibilityLabel(model.name(of: seat, in: run)).accessibilityAddTraits(isChosen ? .isSelected : []).accessibilityAction { choose() }
    }

    private func choose() { model.together.chosen[run.id] = seat.id }

    /// Its answer's first lines, or what's the matter.
    @ViewBuilder private func said(_ state: SeatState, _ result: SeatResult?) -> some View {
        // Under the cards all of it can be read: here a line or two is enough then, and nothing when the answers are all there is.
        let words = run.place == .answers ? "" : TogetherAnswer.firstLines(result?.answer.words ?? "", most: readsAll ? 90 : isAlone ? 700 : 300)
        VStack(alignment: .leading, spacing: 8) {
            switch state {
            case .failed(let why): Text(Redaction.text(why)).foregroundStyle(Theme.danger).lineLimit(5)
            case .cut: Text("Lanes closed while it was at it. What it did so far is kept.").foregroundStyle(Theme.inkSecondary).lineLimit(3)
            case .unsent: Text("It hasn't got the task yet. It's in its box.").foregroundStyle(Theme.inkSecondary).lineLimit(3)
            case .signedOut: Text("\(seat.pick.maker.program) is signed out. It gets the task once you've signed in.").foregroundStyle(Theme.inkSecondary).lineLimit(3)
            case .asks(let what): Text(model.waitingFor(seat.id).map { Redaction.text($0) } ?? what).foregroundStyle(Theme.ink).lineLimit(4)
            case .working, .starting:
                ShimmerText(text: (model.crew.sessions[seat.id]?.doing ?? "Working") + "…", tint: seat.pick.maker.tint)
            case .done, .stopped: EmptyView()
            }
            if !words.isEmpty {
                Text(Redaction.text(words)).foregroundStyle([.done, .stopped].contains(state) ? Theme.ink : Theme.inkSecondary).lineLimit(isAlone ? 12 : 7)
                if result?.answer.end != nil, readsAll || isMore(than: words, result) { Button(readsAll ? isAlone ? "Fold it" : "Fold the answers" : "Read it all", action: readAll).buttonStyle(QuietLinkStyle()) }
            } else if state == .done, result != nil, run.place != .answers { Text("It gave no answer.").foregroundStyle(Theme.inkTertiary) }
        }
        .font(.system(size: 13)).lineSpacing(3)
    }

    /// There's more to read than the card has room for, or something in it that only shows as it was written.
    private func isMore(than words: String, _ result: SeatResult?) -> Bool {
        let all = result?.answer.words ?? ""
        return words.count > 160 || words.contains("\n") || all.contains("```") || all.contains("\n|") || TogetherAnswer.firstLines(all, most: 4_000) != words
    }

    /// What it changed, and its tests when its steps show them.
    private func facts(_ state: SeatState, _ result: SeatResult?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if run.place != .answers {
                fact("doc", Theme.inkTertiary) {
                    if let result, result.problem == nil {
                        if result.files.isEmpty { Text(state.isUnderWay ? "No changes yet" : seat.isRemoved ? "Its copy was removed" : "No files changed").foregroundStyle(Theme.inkTertiary) } else {
                            Text(result.files.count == 1 ? "1 file" : "\(result.files.count) files").foregroundStyle(Theme.ink)
                            LineCounts(added: result.added, removed: result.removed)
                        }
                    } else { Text(result?.problem.map { Redaction.text($0) } ?? "Looking…").foregroundStyle(Theme.inkTertiary).lineLimit(2) }
                }
                switch result?.answer.tests {
                case .passed?: fact("checkmark.circle.fill", Theme.good) { Text(result?.answer.tests?.words ?? "").foregroundStyle(Theme.ink) }
                case .failed?: fact("xmark.circle.fill", Theme.danger) { Text(result?.answer.tests?.words ?? "").foregroundStyle(Theme.ink) }
                case .ran?: fact("circle.dotted", Theme.inkTertiary) { Text("Ran its tests").foregroundStyle(Theme.inkSecondary) }
                case nil: if result?.files.isEmpty == false { fact("circle.dashed", Theme.inkTertiary) { Text(state.isUnderWay ? "No tests yet" : "Ran no tests").foregroundStyle(Theme.inkTertiary) } }
                }
            }
        }
        .font(.system(size: 12.5))
    }

    private func fact(_ symbol: String, _ tint: Theme.Adaptive, @ViewBuilder _ words: () -> some View) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(tint).frame(width: 14)
            words()
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func actions(_ state: SeatState, _ result: SeatResult?, _ isFirst: Bool, _ isKept: Bool) -> some View {
        let busy = model.together.busy, name = model.name(of: seat, in: run)
        HStack(spacing: 8) {
            switch state {
            case .asks: Button("Answer") { model.showSeat(seat.id) }.buttonStyle(PrimaryButtonStyle()).help("Go to its conversation, where it waits for you")
            case .signedOut: Button("Sign in…") { model.runMaker(seat.pick.maker, .signIn) }.buttonStyle(PrimaryButtonStyle())
            case .cut, .unsent: Button("Carry on") { model.carryOn(seat) }.buttonStyle(QuietButtonStyle()).help("It goes on from where it was")
            case .working, .starting: Button("Stop") { model.interrupt(seat.id) }.buttonStyle(QuietButtonStyle())
            case .done, .stopped, .failed:
                if isKept, run.kept?.isBehind == true, seat.hasCopy {
                    Button { Task { await model.keep(seat.id) } } label: { Text(busy == seat.id ? "Bringing it in…" : "Bring in what's new") }.buttonStyle(QuietButtonStyle()).disabled(busy != nil)
                        .help("\(name) went on after its changes were brought in. What it did since goes in too, and what you did there stays.")
                } else if isKept {
                    Label("In your project", systemImage: "checkmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.good).frame(height: 28)
                } else if run.place == .copies {
                    if seat.hasCopy, result?.files.isEmpty == false {
                        Button { choose(); Task { await model.keep(seat.id) } } label: { Text(busy == seat.id ? "Bringing it in…" : isAlone ? model.record(seat.id)?.project == nil ? "Keep it" : "Bring it into the project" : run.kept == nil ? "Keep this one" : "Keep this one instead") }
                            .buttonStyle(isFirst && run.kept == nil && model.together.trouble[run.id] == nil && model.isSettled(run) ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(QuietButtonStyle())).disabled(busy != nil)
                            .help("Brings \(name)'s changes into your project, not committed. You can undo it.")
                    }
                    if seat.problem != nil { Button("Try again") { Task { await model.startAgain(seat, of: run) } }.buttonStyle(QuietButtonStyle()).disabled(model.together.preparing != nil) } else if state != .done, seat.hasCopy {
                        Button("Carry on") { model.carryOn(seat) }.buttonStyle(QuietButtonStyle()).help("It goes on from where it was")
                    }
                } else if seat.problem == nil {
                    Button("Go on with this one") { model.together.comparing = nil; model.show(seat.id) }.buttonStyle(isFirst && model.isSettled(run) ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(QuietButtonStyle()))
                }
            }
            Spacer(minLength: 0)
            if seat.problem == nil, !isKept || hovering {
                Button { model.showSeat(seat.id) } label: { Image(systemName: "text.bubble").font(.system(size: 12)) }.buttonStyle(PaneButtonStyle()).help("Go to its conversation").accessibilityLabel("\(name)'s conversation")
            }
        }
        .frame(minHeight: 28)
    }
}

/// A line about what was done or stood in the way, with what can be done about it.
private struct Strip<Buttons: View>: View {
    let symbol: String
    let tint: Theme.Adaptive
    let title: String
    let lines: [String]
    @ViewBuilder let buttons: Buttons
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(tint).frame(width: 16)
            VStack(alignment: .leading, spacing: 5) {
                Text(Redaction.text(title)).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                ForEach(lines, id: \.self) { Text(Redaction.text($0)).font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary) }
                FlowRow(spacing: 8) { buttons }.padding(.top, 4)
            }
            .lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
        .accessibilityElement(children: .contain)
    }
}

/// A result that didn't go in, or didn't come out: what's in the way, and who can sort it out.
private struct TroubleStrip: View {
    @Environment(AppModel.self) private var model
    let run: TogetherRun
    let seat: TogetherRun.Seat
    let trouble: Together.Trouble

    var body: some View {
        let name = model.name(of: seat, in: run)
        switch trouble.problem {
        case .inTheWay(let files):
            Strip(symbol: "exclamationmark.triangle.fill", tint: Theme.caution,
                  title: trouble.undoing ? "\(name)'s changes can't be taken out any more, so nothing was changed." : "\(name)'s changes don't fit into your project as it is now, so nothing was changed.",
                  lines: files.prefix(6).map(\.words) + (files.count > 6 ? ["And \(files.count - 6) more."] : [])) {
                if !trouble.undoing {
                    Button("Have \(name) sort it out") { Task { await model.sortOut(files, run, seat.id) } }.buttonStyle(PrimaryButtonStyle())
                        .help("It gets your version of these files, to put both together in its copy. You read the message over before it goes.")
                    Button("Try again") { Task { await model.keep(seat.id) } }.buttonStyle(QuietButtonStyle(compact: true))
                }
                close
            }
        case .cannot, .wouldLose, .inUse:
            Strip(symbol: "exclamationmark.triangle.fill", tint: Theme.caution, title: trouble.problem.localizedDescription, lines: []) {
                if let first = trouble.first { Button("Go to that chat") { Task { await model.act(.open(first), on: seat.id) } }.buttonStyle(QuietButtonStyle(compact: true)).help(model.title(of: first)) }
                close
            }
        }
    }

    private var close: some View { Button("Close") { withAnimation(.easeOut(duration: 0.15)) { model.together.trouble[run.id] = nil } }.buttonStyle(QuietButtonStyle(compact: true)) }
}

/// A file's name, who changed it and by how much. A click opens its lines.
private struct FileRow: View {
    let file: SharedFile
    let touched: [(seat: TogetherRun.Seat, change: SeatFile?)]
    let open: Bool
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.inkTertiary).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 10)
                Text(Redaction.text(file.path)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 10)
                ForEach(touched, id: \.seat.id) { seat, change in
                    HStack(spacing: 5) {
                        MakerMark(maker: seat.pick.maker, size: 11)
                        if let change { LineCounts(added: change.added, removed: change.removed) }
                    }
                    .padding(.leading, 6)
                }
            }
            .padding(.horizontal, 12).frame(height: 36).contentShape(Rectangle())
            .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(open ? "Fold it away" : "Show what each changed in it")
        .accessibilityLabel("\(file.path), changed by \(touched.map { $0.seat.pick.maker.name }.formatted(.list(type: .and)))").accessibilityValue(open ? "Open" : "Folded")
    }
}

/// What one agent did to a file, line by line.
private struct ChangeColumn: View {
    let maker: Maker
    /// nil when nobody else changed it.
    let name: String?
    let file: SeatFile
    let sameAs: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let name {
                HStack(spacing: 6) {
                    MakerMark(maker: maker, size: 11)
                    Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink)
                    if let what { Text(what).font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary) }
                    Spacer(minLength: 6)
                    LineCounts(added: file.added, removed: file.removed)
                }
                .lineLimit(1).padding(.horizontal, 10).frame(height: 30)
            } else if let what { note(what.capitalizedFirst) }
            if let sameAs { note("The same lines as \(sameAs)") } else if file.isBinary { note("Not text, so there are no lines to show") } else if file.change.lines.isEmpty {
                note(file.was != nil && file.added + file.removed == 0 ? "Only its name changed" : file.added + file.removed == 0 ? "An empty file" : "Too long to show here")
            } else { DiffView(change: file.change, limit: 160) }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
        .accessibilityElement(children: .contain).accessibilityLabel(name ?? file.path)
    }

    private var what: String? { file.isNew ? "new file" : file.isDeleted ? "deleted" : file.was.map { "was \($0)" } }

    private func note(_ words: String) -> some View { Text(words).font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).padding(.horizontal, 10).padding(.vertical, 8) }
}
