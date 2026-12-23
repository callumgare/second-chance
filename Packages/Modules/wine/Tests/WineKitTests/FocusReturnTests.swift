import Testing
@testable import WineHost

struct FocusReturnTests {
    /// Whether each of the minimises after `events` is taken for an answer
    /// to a loss of focus.
    private enum Event { case lost, got, focused, minimised }

    private func answers(_ events: [Event]) -> [Bool] {
        var focus = FocusReturn()
        var answers: [Bool] = []
        for event in events {
            switch event {
            case .lost: focus.told(lost: true)
            case .got: focus.told(lost: false)
            case .focused: focus.programFocused()
            case .minimised: answers.append(focus.programMinimised())
            }
        }
        return answers
    }

    @Test("A minimise after focus was lost and given back is the answer to the loss, once")
    func lateMinimise() {
        #expect(answers([.got, .focused, .lost, .got, .minimised, .minimised]) == [true, false])
    }

    @Test("A minimise while focus is away is left to the window taking key again")
    func minimiseWhileAway() {
        #expect(answers([.got, .lost, .minimised, .got, .focused, .minimised]) == [false, false])
    }

    @Test("A minimise with no loss before it, or once the program has taken focus back, is its own")
    func ownMinimise() {
        #expect(answers([.got, .minimised]) == [false])
        #expect(answers([.lost, .got, .focused, .minimised]) == [false])
    }
}
