import Foundation
import Testing
import LanesCore
@testable import Lanes

/// The question's card presses keys on Claude Code's screen: the right ones, and only for the
/// question it showed.
@MainActor
@Suite struct QuestionDeskTests {
    /// A made-up screen that behaves as Claude Code's does: arrows move its cursor.
    final class Screen {
        var options: [String]
        var on: Int
        var subject = "touch made.txt"
        var numbered = true, typing = false
        var goOn: String?
        var sent: [String] = []

        init(_ options: [String], on: Int = 0) { (self.options, self.on) = (options, on) }

        var rows: [String] {
            let line = String(repeating: "─", count: 80), dashes = String(repeating: "╌", count: 80)
            var rows = [line, " Bash command", dashes, " " + subject, dashes, "", " Do you want to proceed?"]
            for (i, label) in options.enumerated() { rows.append((i == on ? " ❯ " : "   ") + (numbered ? "\(i + 1). " : "") + (goOn == nil ? "" : "[ ] ") + label) }
            if let goOn { rows.append((on == options.count ? " ❯ " : "   ") + "   " + goOn) }
            return rows + ["", typing ? " enter to submit · esc to cancel" : " enter to confirm · esc to cancel"]
        }

        func press(_ keys: String) {
            sent.append(keys)
            if keys == "\u{1b}[B" { on += 1; typing = false }
            if keys == "\u{1b}[A" { on -= 1; typing = false }
        }
    }

    private func desk(_ screen: Screen) -> QuestionDesk {
        let desk = QuestionDesk()
        desk.read = { ScreenQuestion.read(screen.rows) }
        desk.send = { screen.press($0) }
        desk.see(ScreenQuestion.read(screen.rows))
        desk.see(ScreenQuestion.read(screen.rows))
        return desk
    }

    @Test func aClickIsTheNumbersKey() {
        let screen = Screen(["Yes", "No"])
        let desk = desk(screen)
        desk.pick(1)
        #expect(screen.sent == ["2"])
        // Not a second time while the first is on its way.
        desk.pick(0)
        #expect(screen.sent == ["2"])
    }

    @Test func anotherQuestionThatCameUpSinceIsNeverAnswered() {
        let screen = Screen(["Yes", "No"])
        let desk = desk(screen)
        screen.subject = "rm -r everything"
        desk.pick(0)
        #expect(screen.sent.isEmpty)
        screen.subject = "touch made.txt"
        screen.options = ["Yes", "Yes, and always", "No"]
        desk.pick(1)
        #expect(screen.sent.isEmpty)
    }

    @Test func aListWithoutNumbersIsWalkedAndLookedAtBeforeReturn() async throws {
        let screen = Screen(["No, exit", "Yes, I trust this folder"])
        screen.numbered = false
        let desk = desk(screen)
        desk.pick(1)
        #expect(screen.sent == ["\u{1b}[B"])
        try await Task.sleep(for: .milliseconds(400))
        #expect(screen.sent == ["\u{1b}[B", "\r"])
    }

    @Test func returnIsntPressedWhenTheScreenChangedOnTheWay() async throws {
        let screen = Screen(["No, exit", "Yes, I trust this folder"])
        screen.numbered = false
        let desk = desk(screen)
        desk.pick(1)
        screen.subject = "something else"
        try await Task.sleep(for: .milliseconds(400))
        #expect(!screen.sent.contains("\r"))
    }

    @Test func whileTypingANumberWouldOnlyBeTyped() async throws {
        let screen = Screen(["Apple", "Pear", "fig"], on: 2)
        screen.typing = true
        let desk = desk(screen)
        desk.pick(0)
        #expect(screen.sent == ["\u{1b}[A", "\u{1b}[A"])
        try await Task.sleep(for: .milliseconds(400))
        #expect(screen.sent.last == "1")
    }

    @Test func submitIsWalkedTo() async throws {
        let screen = Screen(["Nuts", "Salt"])
        screen.goOn = "Submit"
        let desk = desk(screen)
        desk.goOn()
        try await Task.sleep(for: .milliseconds(400))
        #expect(screen.sent == ["\u{1b}[B", "\u{1b}[B", "\r"])
    }

    @Test func aQuestionShowsOnceItsScreenHasSettled() {
        let screen = Screen(["Yes", "No"])
        let desk = QuestionDesk()
        desk.see(ScreenQuestion.read(screen.rows))
        #expect(desk.asked == nil && !desk.looked)
        desk.see(ScreenQuestion.read(screen.rows))
        #expect(desk.asked?.options.count == 2)
        // Its cursor moving shows at once; one glimpse of nothing changes nothing.
        screen.on = 1
        desk.see(ScreenQuestion.read(screen.rows))
        #expect(desk.asked?.selected == 1)
        desk.see(nil)
        #expect(desk.asked != nil)
        desk.see(nil)
        #expect(desk.asked == nil)
    }
}
