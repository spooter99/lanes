import Foundation
import Testing
@testable import LanesCore

/// What Claude Code 2.1.358 really drew (a terminal of 100 columns), with neutral folder names.
@Suite struct ScreenQuestionTests {
    static let bash = #"""



    ────────────────────────────────────────────────────────────────────────────────────────────────────
     Bash command
     Create made.txt and list the directory

    ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
     touch made.txt && ls -la
    ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌

     Do you want to proceed?
     ❯ 1. Yes
       2. Yes, and always allow access to /Users/sam/Documents/projects/the-long-name-of-a-shop/web-ap
          from this project
       3. Yes, and switch to auto mode · auto mode handles these prompts for you
       4. No

     tab to amend · ctrl+x r to report unwanted prompt · esc to cancel
    """#.components(separatedBy: "\n")

    static let write = #"""



    ────────────────────────────────────────────────────────────────────────────────────────────────────
     Create file
     d.txt

    ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
      1 one
      2 two
    ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌

     Do you want to create d.txt?
     ❯ 1. Yes
       2. Yes, and switch to accept edits (auto-approve file edits and common file commands) for this
          session (shift+tab)
       3. No

     tab to amend · ctrl+x r to report unwanted prompt · esc to cancel
    """#.components(separatedBy: "\n")

    static let edit = #"""

    ⏺ Update(d.txt)

    ────────────────────────────────────────────────────────────────────────────────────────────────────
     Edit file
     d.txt

    ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
     1  one
     2 -two
     2 +three
    ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌

     Do you want to make this edit to d.txt?
     ❯ 1. Yes
       2. Yes, and switch to accept edits (auto-approve file edits and common file commands) for this
          session (shift+tab)
       3. No

     tab to amend · ctrl+x r to report unwanted prompt · esc to cancel
    """#.components(separatedBy: "\n")

    static let web = #"""



    ────────────────────────────────────────────────────────────────────────────────────────────────────
     Fetch · from the web-fetch agent                                ctrl+x r to report unwanted prompt
     Claude wants to fetch content from example.com

    ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
     url: https://example.com/
     │ prompt: What is the exact text of the page's <title> element? Reply with just the exact title
     │ text.
    ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌

     Do you want to allow Claude to fetch this content?
     ❯ 1. Yes
       2. Yes, and don't ask again for example.com
       3. No, and tell Claude what to do differently

     enter to confirm · esc to cancel
    """#.components(separatedBy: "\n")

    static let plan = #"""



      ────────────────────────────────────────────────────────────────────────────────────────────────
       Would you like to proceed?

       ❯ 1. Yes, and use auto mode
         2. Yes, manually approve edits
         3. Tell Claude what to change
            shift+tab to approve with this feedback

       ctrl+g to edit in VS Code · …-grove-of-36c8dc1d-426f-477a-bdfa-8868a755932c.md · esc to cancel
    """#.components(separatedBy: "\n")

    static let twoQuestions = #"""



    ────────────────────────────────────────────────────────────────────────────────────────────────────
      Ask  Fruit   Toppings   Submit

      Which fruit?
      ❯ 1. Apple
           Crisp and sweet, a common everyday choice.
        2. Pear
           Soft and juicy with a mild, floral sweetness.
        3. Plum
           Tart-sweet with a dense, juicy flesh.
        4. Type something else

      ↑/↓ to navigate · ←/→ to switch · enter to select · esc to cancel
    """#.components(separatedBy: "\n")

    static let ticked = #"""



    ────────────────────────────────────────────────────────────────────────────────────────────────────
      Ask  Fruit ✔   Toppings ✔   Submit

      Which toppings?
      ❯ 1. [✔] Nuts
               Adds crunch and a rich, toasty flavor.
        2. [ ] Honey
               Adds sweetness and a sticky finish.
        3. [✔] Salt
               Adds a savory contrast that sharpens the flavor.
        4. [ ] Type something else
           Next

      ↑/↓ to navigate · ←/→ to switch · space to toggle · esc to cancel
    """#.components(separatedBy: "\n")

    static let submit = #"""



    ────────────────────────────────────────────────────────────────────────────────────────────────────
      Ask  Fruit ✔   Toppings ✔   Submit

      Fruit:     Pear
      Toppings:  Nuts

      ❯ 1. Submit answers
        2. Cancel

      ↑/↓ to navigate · ←/→ to switch · enter to select · esc to cancel
    """#.components(separatedBy: "\n")

    static let oneMulti = #"""



    ────────────────────────────────────────────────────────────────────────────────────────────────────
      Ask · Toppings

      Which toppings?
      ❯ 1. [ ] Nuts
               Add nuts as a topping.
        2. [ ] Honey
               Add honey as a topping.
        3. [ ] Type something else
           Submit

      ↑/↓ to navigate · space to toggle · esc to cancel
    """#.components(separatedBy: "\n")

    static let onSubmit = #"""



    ────────────────────────────────────────────────────────────────────────────────────────────────────
      Ask · Toppings

      Which toppings?
        1. [✔] Nuts
               Add nuts as a topping.
        2. [ ] Honey
               Add honey as a topping.
        3. [ ] Type something else
      ❯    Submit

      ↑/↓ to navigate · enter to confirm · esc to cancel
    """#.components(separatedBy: "\n")

    static let one = #"""



    ────────────────────────────────────────────────────────────────────────────────────────────────────
      Ask · Fruit

      Which fruit?
      ❯ 1. Apple
           Choose apple.
        2. Pear
           Choose pear.
        3. Type something else

      ↑/↓ to navigate · enter to select · esc to cancel
    """#.components(separatedBy: "\n")

    static let other = #"""



    ────────────────────────────────────────────────────────────────────────────────────────────────────
      Ask · Fruit

      Which fruit?
        1. Apple
           Choose apple.
        2. Pear
           Choose pear.
      ❯ 3. Type something else

      ↑/↓ to navigate · enter to submit · ctrl+g to edit in VS Code · esc to cancel
    """#.components(separatedBy: "\n")

    static let typed = #"""



    ────────────────────────────────────────────────────────────────────────────────────────────────────
      Ask · Fruit

      Which fruit?
        1. Apple
           Choose apple.
        2. Pear
           Choose pear.
      ❯ 3. fig

      ↑/↓ to navigate · enter to submit · ctrl+g to edit in VS Code · esc to cancel
    """#.components(separatedBy: "\n")

    static let working = #"""



    ────────────────────────────────────────────────────────────────────────────────────────────────────
    ❯
    ────────────────────────────────────────────────────────────────────────────────────────────────────
      ⏵⏵ auto mode on (shift+tab to cycle) · ← for agents
    """#.components(separatedBy: "\n")

    static let trust = #"""
    Trust this folder?

    /Users/sam/projects/cart

    Files here can run code without asking.
    Learn more: https://code.claude.com/docs/en/permissions

    ❯ No, exit
      Yes, I trust this folder

    enter to confirm · esc to cancel
    """#.components(separatedBy: "\n")

    private func read(_ screen: [String]) throws -> ScreenQuestion { try #require(ScreenQuestion.read(screen)) }

    @Test func aCommandWithItsWordsAndItsAnswers() throws {
        let q = try read(Self.bash)
        #expect(q.heading == ["Bash command", "Create made.txt and list the directory"])
        #expect(q.code == ["touch made.txt && ls -la"])
        #expect(q.question == "Do you want to proceed?")
        #expect(q.options.map(\.number) == [1, 2, 3, 4])
        #expect(q.options[1].label.hasPrefix("Yes, and always allow access to /Users/sam/") && q.options[1].label.hasSuffix(" from this project"))
        #expect(q.options[2] == .init(number: 3, label: "Yes, and switch to auto mode", detail: "auto mode handles these prompts for you", isTicked: nil))
        #expect(q.options[3].label == "No")
        #expect(q.selected == 0 && !q.isTyping && q.goOn == nil)
    }

    @Test func filesPagesAndPlans() throws {
        let write = try read(Self.write), edit = try read(Self.edit), web = try read(Self.web), plan = try read(Self.plan)
        #expect(write.heading == ["Create file", "d.txt"] && write.code == ["1 one", "2 two"])
        #expect(edit.code == ["1  one", "2 -two", "2 +three"] && edit.question == "Do you want to make this edit to d.txt?")
        #expect(edit.options[1].label.hasSuffix("for this session") && edit.options.count == 3)
        #expect(web.heading == ["Fetch · from the web-fetch agent", "Claude wants to fetch content from example.com"])
        #expect(web.code.first == "url: https://example.com/" && web.options.count == 3)
        #expect(plan.question == "Would you like to proceed?")
        #expect(plan.options.map(\.label) == ["Yes, and use auto mode", "Yes, manually approve edits", "Tell Claude what to change"])
        #expect(plan.options[2].detail == "shift+tab to approve with this feedback")
    }

    @Test func questionsWithDescriptions() throws {
        let q = try read(Self.twoQuestions)
        #expect(q.tabs == [.init(name: "Fruit", isAnswered: false), .init(name: "Toppings", isAnswered: false), .init(name: "Submit", isAnswered: false)])
        #expect(q.question == "Which fruit?" && q.heading.isEmpty)
        #expect(q.options[0] == .init(number: 1, label: "Apple", detail: "Crisp and sweet, a common everyday choice.", isTicked: nil))
        #expect(q.options.last?.label == "Type something else")
        #expect(try read(Self.one).tabs.isEmpty)
    }

    @Test func severalAnswersAndSendingThem() throws {
        let q = try read(Self.ticked)
        #expect(q.options.map(\.isTicked) == [true, false, true, false])
        #expect(q.options[0].label == "Nuts" && q.goOn == "Next" && !q.isOnGoOn && q.tabs[0].isAnswered)
        let last = try read(Self.submit)
        #expect(last.question == "Fruit: Pear\nToppings: Nuts" && last.options.map(\.label) == ["Submit answers", "Cancel"])
        let one = try read(Self.oneMulti), on = try read(Self.onSubmit)
        #expect(one.goOn == "Submit" && !one.isOnGoOn && one.selected == 0)
        #expect(on.isOnGoOn && on.selected == nil && on.isSame(as: one))
    }

    @Test func typingAnAnswerIsStillTheSameQuestion() throws {
        let one = try read(Self.one), other = try read(Self.other), typed = try read(Self.typed)
        #expect(!one.isTyping && other.isTyping && typed.isTyping)
        #expect(typed.options[2].label == "fig" && typed.selected == 2)
        #expect(typed.isSame(as: other) && other.isSame(as: one))
    }

    @Test func trustingAFolderHasNoNumbers() throws {
        let q = try read(Self.trust)
        #expect(q.options.map(\.label) == ["No, exit", "Yes, I trust this folder"] && q.options.allSatisfy { $0.number == nil })
        #expect(q.selected == 0)
    }

    @Test func whatsOlderOnTheScreenIsLeftOut() throws {
        let line = String(repeating: "─", count: 100), dashes = String(repeating: "╌", count: 100)
        let q = try read(["❯ ", line, "  manual mode on", "Now run the tests"] + Self.bash)
        #expect(q == (try read(Self.bash)))
        // A line inside the command stays part of it, and so does a wrapped end of the dashes.
        let own = try read([line, " Bash command", dashes, String(repeating: "╌", count: 30), " echo '", line, " '", dashes, "", " Do you want to proceed?", " ❯ 1. Yes", "   2. No", "", " esc to cancel"])
        #expect(own.heading == ["Bash command"] && own.code.count == 3 && own.code[1] == line)
    }

    @Test func anotherQuestionIsNotTheSame() throws {
        #expect(!(try read(Self.bash)).isSame(as: try read(Self.edit)))
        var later = try read(Self.bash)
        later.code = ["rm -r everything"]
        #expect(!(try read(Self.bash)).isSame(as: later))
    }

    @Test func anAnswerThatCantBeReadIsNeverLeftOut() throws {
        // The terminal got narrower and Claude Code hasn't drawn it again: the rest of a label is at the edge.
        var screen = Self.bash
        let at = try #require(screen.firstIndex { $0.contains("from this project") })
        screen[at] = "from this project"
        #expect(ScreenQuestion.read(screen) == nil)
    }

    @Test func whatIsntAQuestionOrIsHalfDrawnIsNil() {
        #expect(ScreenQuestion.read(Self.working) == nil)
        #expect(ScreenQuestion.read([]) == nil)
        for screen in [Self.bash, Self.one, Self.trust] { #expect(ScreenQuestion.read(Array(screen.dropLast())) == nil) }
        // Every half-drawn screen reads as nothing or as something: it never stops Lanes.
        for screen in [Self.bash, Self.ticked, Self.submit, Self.trust] {
            for n in screen.indices { _ = ScreenQuestion.read(Array(screen.prefix(n))); _ = ScreenQuestion.read(Array(screen.dropFirst(n))) }
        }
    }
}
