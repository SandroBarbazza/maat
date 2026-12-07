import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0018 MCPSettingsModel", .timeLimit(.minutes(1)))
@MainActor
struct WP0018MCPSettingsTests {
    private struct Setup {
        let env: UITestEnvironment
        let model: MCPSettingsModel

        var mcp: MCPControllingDouble { env.mcp }
    }

    /// Das Double bildet den Dienst nach: Einschalten startet auf dem aktuellen Port, Port wechseln startet dort neu.
    private func makeSetup(status: MCPStatus, simulate: Bool = true) -> Setup {
        let env = UITestEnvironment()
        let mcp = env.mcp
        mcp.statusValue = status
        mcp.tokenValue = "mcp-test-WP0018-anzeige-0001"
        mcp.regeneratedTokenValue = "mcp-test-WP0018-anzeige-0002"
        if simulate {
            mcp.onCall { call in
                switch call {
                case .setEnabled(let enabled):
                    mcp.statusValue = enabled ? .running(port: 8787) : .disabled
                case .setPort(let port):
                    if case .running = mcp.statusValue {
                        mcp.statusValue = .running(port: port)
                    }
                default:
                    break
                }
            }
        }
        return Setup(env: env, model: MCPSettingsModel(environment: env.environment))
    }

    private func expectTokenAbsent(_ model: MCPSettingsModel, _ token: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(!(model.errorMessage ?? "").contains(token), sourceLocation: sourceLocation)
        #expect(!String(reflecting: model.status).contains(token), sourceLocation: sourceLocation)
        #expect(!model.endpoint().contains(token), sourceLocation: sourceLocation)
        #expect(!wp0018StoredText(of: model).contains(token), sourceLocation: sourceLocation)
    }

    // Fall 24

    @Test("load zeigt Stand und Port, holt das Token nicht; endpoint nennt 127.0.0.1 und den Port")
    func loadWithoutToken() async {
        let setup = makeSetup(status: .running(port: 8787))
        await setup.model.load()

        #expect(setup.model.status == .running(port: 8787))
        #expect(setup.model.port == 8787)
        #expect(setup.model.endpoint() == "http://127.0.0.1:8787/mcp")
        #expect(setup.model.tokenVisible == nil)
        #expect(setup.model.errorMessage == nil)
        #expect(setup.mcp.count(.accessToken) == 0)
        #expect(setup.mcp.count(.regenerateToken) == 0)
        #expect(setup.mcp.count(.setEnabled) == 0)
        #expect(setup.mcp.count(.setPort) == 0)
        expectTokenAbsent(setup.model, setup.mcp.tokenValue)
    }

    @Test("setEnabled ruft den Dienst und zeigt den neuen Stand")
    func setEnabledCallsService() async {
        let setup = makeSetup(status: .disabled)
        await setup.model.load()
        #expect(setup.model.status == .disabled)

        await setup.model.setEnabled(true)
        #expect(setup.mcp.calls.filter { $0.method == .setEnabled } == [.setEnabled(true)])
        #expect(setup.model.status == .running(port: 8787))

        await setup.model.setEnabled(false)
        #expect(setup.mcp.calls.filter { $0.method == .setEnabled } == [.setEnabled(true), .setEnabled(false)])
        #expect(setup.model.status == .disabled)
        #expect(setup.model.errorMessage == nil)
        #expect(setup.mcp.count(.accessToken) == 0)
    }

    @Test("setPort ruft den Dienst; Port und Adresse folgen")
    func setPortCallsService() async {
        let setup = makeSetup(status: .running(port: 8787))
        await setup.model.load()

        await setup.model.setPort(9100)

        #expect(setup.mcp.calls.filter { $0.method == .setPort } == [.setPort(9100)])
        #expect(setup.model.port == 9100)
        #expect(setup.model.endpoint() == "http://127.0.0.1:9100/mcp")
        #expect(setup.model.status == .running(port: 9100))
        #expect(setup.model.errorMessage == nil)
    }

    @Test("Token erst nach revealToken sichtbar, nach hideToken leer und nirgends mehr gespeichert")
    func tokenOnlyOnReveal() async {
        let setup = makeSetup(status: .running(port: 8787))
        await setup.model.load()
        let token = setup.mcp.tokenValue
        #expect(setup.model.tokenVisible == nil)

        await setup.model.revealToken()
        #expect(setup.mcp.count(.accessToken) == 1)
        #expect(setup.model.tokenVisible == token)
        #expect(!(setup.model.errorMessage ?? "").contains(token))

        setup.model.hideToken()
        #expect(setup.model.tokenVisible == nil)
        expectTokenAbsent(setup.model, token)
        #expect(setup.mcp.count(.regenerateToken) == 0)
    }

    @Test("regenerateToken ersetzt den angezeigten Wert")
    func regenerateReplacesShown() async {
        let setup = makeSetup(status: .running(port: 8787))
        await setup.model.load()
        await setup.model.revealToken()
        #expect(setup.model.tokenVisible == setup.mcp.tokenValue)

        await setup.model.regenerateToken()

        #expect(setup.mcp.count(.regenerateToken) == 1)
        #expect(setup.model.tokenVisible == setup.mcp.regeneratedTokenValue)
        #expect(setup.model.errorMessage == nil)
    }

    @Test("Token anzeigen scheitert: Meldung, kein Token sichtbar")
    func revealFailure() async {
        let setup = makeSetup(status: .running(port: 8787))
        await setup.model.load()
        setup.mcp.fail(.accessToken, with: MaatError.unavailable("Schlüsselbund gesperrt"))

        await setup.model.revealToken()

        #expect(setup.model.tokenVisible == nil)
        #expect(setup.model.errorMessage?.isEmpty == false)
    }

    // Fall 25

    @Test("Port belegt beim Einschalten: status .failed, Meldung, kein Abbruch")
    func enableFailureShowsFailed() async {
        let setup = makeSetup(status: .disabled, simulate: false)
        await setup.model.load()
        let mcp = setup.mcp
        mcp.onCall { call in
            if case .setEnabled = call {
                mcp.statusValue = .failed("Port 8787 belegt")
            }
        }
        mcp.fail(.setEnabled, with: MaatError.unavailable("Port 8787 belegt"))

        await setup.model.setEnabled(true)

        #expect(setup.mcp.count(.setEnabled) == 1)
        if case .failed = setup.model.status {
        } else {
            Issue.record("status zeigt nicht .failed")
        }
        #expect(setup.model.errorMessage?.isEmpty == false)
        expectTokenAbsent(setup.model, setup.mcp.tokenValue)
    }

    @Test("Port belegt beim Wechsel: status .failed, Meldung, kein Abbruch")
    func portFailureShowsFailed() async {
        let setup = makeSetup(status: .running(port: 8787), simulate: false)
        await setup.model.load()
        let mcp = setup.mcp
        mcp.onCall { call in
            if case .setPort(let port) = call {
                mcp.statusValue = .failed("Port \(port) belegt")
            }
        }
        mcp.fail(.setPort, with: MaatError.unavailable("Port 9100 belegt"))

        await setup.model.setPort(9100)

        #expect(setup.mcp.count(.setPort) == 1)
        if case .failed = setup.model.status {
        } else {
            Issue.record("status zeigt nicht .failed")
        }
        #expect(setup.model.errorMessage?.isEmpty == false)
    }
}
