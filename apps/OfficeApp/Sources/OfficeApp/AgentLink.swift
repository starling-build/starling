#if !os(WASI)
import Foundation
import Flutter
import FluentSystemIcons
import OfficeText

/// The window half of the agent endpoint for Sheets and Slides (Writer's is in OfficeShell): one switch in the status bar
/// starts a socket the MCP wrapper connects to, and the indicator shows who is connected. Requests run on the main thread
/// against the window's own controller, so the user sees each edit at once and can undo it.
final class AgentLink {
    private var server: AgentSocketServer?
    var path: String? { server?.path }
    var on: Bool { server != nil }

    /// Starts or stops the endpoint. `handler` answers a request line; `changed` redraws the window's status bar.
    func toggle(session: OfficeSession, say: @escaping (String) -> Void, changed: @escaping (() -> Void) -> Void,
                handler: @escaping (String) -> String) {
        if let server {
            server.stop()
            self.server = nil
            changed { session.agentOn = false; session.agentClients = 0 }
            return
        }
        let s = AgentSocketServer { line in handler(line) }
        s.onClients = { n in changed { session.agentClients = n } }
        do { try s.start() } catch let f as AgentSocketServer.Failure { say(f.message); return } catch { return }
        server = s
        changed { session.agentOn = true; session.agentClients = 0 }
    }

    func stop() { server?.stop(); server = nil }

    /// The status bar's "Agent: listening" text, when the endpoint is on.
    static func indicator(_ session: OfficeSession, _ fluent: FluentThemeData, caption: TextStyle?, dim: TextStyle?) -> [Widget] {
        guard session.agentOn else { return [] }
        return [Chrome.gap(20),
                Text(session.agentClients == 0 ? "Agent: listening" : session.agentClients == 1 ? "Agent connected" : "\(session.agentClients) agents connected",
                     style: session.agentClients == 0 ? dim : caption?.copyWith(color: fluent.accentColor.defaultBrushFor(fluent.brightness)))]
    }

    /// The status bar's switch.
    static func button(_ session: OfficeSession, _ fluent: FluentThemeData) -> [Widget] {
        // A touch device (an iPad) has no use for a local agent socket, and the switch would widen the status bar past a narrow screen.
        guard let toggle = session.onToggleAgent, !fluent.isTouch else { return [] }
        return [Chrome.toggle(FluentSystemIcons.link, session.agentOn ? "Stop letting an agent control this window" : "Let an agent control this window", session.agentOn, fluent, action: toggle),
                Chrome.gap(12)]
    }
}
#endif
