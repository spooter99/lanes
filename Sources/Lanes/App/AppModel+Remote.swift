import AppKit
import LanesCore

/// Sessions on other computers. Claude Code has no list of them with links, so the live list is
/// claude.ai's own, opened as the account; the ones worth keeping at hand are saved here by link.
extension AppModel {
    /// Every saved one, with whose it is, in the accounts' order.
    var remoteSessions: [(account: Account, session: RemoteSession)] {
        accounts.flatMap { account in account.remoteSessions.map { (account, $0) } }
    }

    func openRemoteSession(_ session: RemoteSession, of accountId: UUID) { openOnClaude(session.url, accountId: accountId) }

    /// False when the text holds no session's link.
    @discardableResult
    func saveRemoteSession(_ text: String, name: String = "", accountId: UUID) -> Bool {
        guard var account = account(accountId), let id = RemoteSession.id(in: text) else { return false }
        let clean = TextSafety.clean(name).trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = account.remoteSessions.firstIndex(where: { $0.id == id }) {
            if !clean.isEmpty { account.remoteSessions[index].name = clean }
        } else {
            account.remoteSessions.append(RemoteSession(id: id, name: clean.isEmpty ? "Session \(account.remoteSessions.count + 1)" : clean))
        }
        updateAccount(account)
        return true
    }

    func renameRemoteSession(_ id: String, of accountId: UUID, to name: String) {
        let clean = TextSafety.clean(name).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, var account = account(accountId), let index = account.remoteSessions.firstIndex(where: { $0.id == id }) else { return }
        account.remoteSessions[index].name = clean
        updateAccount(account)
    }

    /// Only its line here goes: the session itself isn't touched.
    func removeRemoteSession(_ id: String, of accountId: UUID) {
        guard var account = account(accountId) else { return }
        account.remoteSessions.removeAll { $0.id == id }
        updateAccount(account)
    }
}
