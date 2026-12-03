import AppKit
import SwiftUI

/// Claude's access to the notes, through Emerson's MCP server. The server is a
/// separate program Claude starts; before each thing it does it asks here, and
/// the person decides: allow it once, always (for that kind of access, from
/// that app), or not at all.
@MainActor
final class ApprovalCenter: ObservableObject {
    struct Pending: Identifiable {
        let id = UUID()
        var request: MCPLink.Request
        var answer: (MCPLink.Reply) -> Void
    }

    @Published private(set) var pending: [Pending] = []
    /// Decisions kept, by client and kind: allowed or refused.
    @Published private(set) var remembered: [String: Bool]
    @Published var on: Bool { didSet { UserDefaults.standard.set(on, forKey: Self.onKey) } }
    private static let onKey = "claudeAccessOn"
    private static let keptKey = "claudeAccess"

    init() {
        remembered = UserDefaults.standard.dictionary(forKey: Self.keptKey) as? [String: Bool] ?? [:]
        on = UserDefaults.standard.object(forKey: Self.onKey) as? Bool ?? true
    }

    static func key(_ client: String, _ kind: MCPLink.Kind) -> String { client + "|" + kind.rawValue }

    private var started = false

    func start() {
        guard !started else { return }
        started = true
        MCPLink.listen { [weak self] request, answer in
            Task { @MainActor in self?.receive(request, answer) }
        }
    }

    private func receive(_ request: MCPLink.Request, _ answer: @escaping (MCPLink.Reply) -> Void) {
        guard on else {
            return answer(.init(allow: false, why: "Access for Claude is turned off in Emerson (File > Claude Access…)."))
        }
        if let known = remembered[Self.key(request.client, request.kind)] {
            return answer(known ? .init(allow: true, why: nil)
                                : .init(allow: false, why: "The person has said no to this kind of access."))
        }
        pending.append(Pending(request: request, answer: answer))
        NSApp.activate(ignoringOtherApps: true)
    }

    func decide(_ item: Pending, allow: Bool, always: Bool) {
        pending.removeAll { $0.id == item.id }
        if always { keep(Self.key(item.request.client, item.request.kind), allow) }
        item.answer(.init(allow: allow, why: allow ? nil : "The person didn't allow that."))
        // The same answer settles anything else waiting for the same thing.
        if always {
            for other in pending where Self.key(other.request.client, other.request.kind) == Self.key(item.request.client, item.request.kind) {
                decide(other, allow: allow, always: false)
            }
        }
    }

    private func keep(_ key: String, _ allowed: Bool) {
        remembered[key] = allowed
        UserDefaults.standard.set(remembered, forKey: Self.keptKey)
    }

    func forget(_ key: String) {
        remembered[key] = nil
        UserDefaults.standard.set(remembered, forKey: Self.keptKey)
    }
}

/// Asks whether Claude may do something, over whatever is on screen.
struct ApprovalPanel: View {
    @EnvironmentObject var claude: ApprovalCenter
    let item: ApprovalCenter.Pending
    let palette: Palette

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.3)
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkle").font(.system(size: 17)).foregroundStyle(palette.accent)
                    Text("\(item.request.client) wants to \(item.request.kind.phrase)")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.text)
                }
                Text("It is about to \(item.request.summary).")
                    .font(.system(size: 14)).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
                if claude.pending.count > 1 {
                    Text("\(claude.pending.count - 1) more waiting.").font(.system(size: 12)).foregroundStyle(palette.secondary)
                }
                HStack(spacing: 10) {
                    Button("Don't Allow") { claude.decide(item, allow: false, always: false) }
                        .buttonStyle(PanelButtonStyle(palette: palette, quiet: true))
                        .keyboardShortcut(.cancelAction)
                    Spacer(minLength: 0)
                    Button("Allow Once") { claude.decide(item, allow: true, always: false) }
                        .buttonStyle(PanelButtonStyle(palette: palette, quiet: true))
                    Button("Always Allow") { claude.decide(item, allow: true, always: true) }
                        .buttonStyle(PanelButtonStyle(palette: palette))
                        .keyboardShortcut(.defaultAction)
                }
                Text("“Always” covers this kind of access from this app. Change it in File > Claude Access….")
                    .font(.system(size: 11)).foregroundStyle(palette.secondary)
            }
            .padding(22)
            .frame(width: 480)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.panel)
                .shadow(color: .black.opacity(0.22), radius: 5, y: 2)
                .shadow(color: .black.opacity(0.32), radius: 32, y: 16))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.border, lineWidth: 1))
            .padding(.top, 80)
        }
    }
}

/// File > Claude Access…: how to connect Claude, and what it has been allowed.
struct ClaudeAccessPanel: View {
    @EnvironmentObject var claude: ApprovalCenter
    @EnvironmentObject var window: WindowModel
    let palette: Palette
    @State private var copied: String?

    private var program: String { Bundle.main.bundlePath + "/Contents/MacOS/emerson-mcp" }
    private var command: String { "claude mcp add emerson -- \"\(program)\"" }
    private var config: String {
        "{ \"mcpServers\": { \"emerson\": { \"command\": \"\(program)\" } } }"
    }

    var body: some View {
        PanelCard(palette: palette, width: 600) {
            PanelHeading(title: "Claude Access", palette: palette)
            VStack(alignment: .leading, spacing: 18) {
                Toggle("Let Claude reach my notes", isOn: $claude.on).toggleStyle(.switch)
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(palette.text)
                Text("Claude can read, search, add to, move and delete notes, through a small program Emerson includes. Each kind of thing is asked about here first. Private (locked) notes stay out of reach. This works on this Mac only, with Emerson open.")
                    .font(.system(size: 13)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                snippet("In Claude Code, run:", command)
                snippet("In Claude Desktop, add this to its settings (Developer > Edit Config):", config)
                VStack(alignment: .leading, spacing: 8) {
                    Text("What it has been told").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text)
                    if claude.remembered.isEmpty {
                        Text("Nothing yet. You will be asked the first time Claude tries something.")
                            .font(.system(size: 13)).foregroundStyle(palette.secondary)
                    }
                    ForEach(claude.remembered.keys.sorted(), id: \.self) { key in
                        let parts = key.components(separatedBy: "|")
                        HStack {
                            Image(systemName: claude.remembered[key] == true ? "checkmark.circle" : "xmark.circle")
                                .foregroundStyle(claude.remembered[key] == true ? palette.accent : .red)
                            Text("\(parts[0]): \(MCPLink.Kind(rawValue: parts.last ?? "")?.phrase ?? "")")
                                .font(.system(size: 13)).foregroundStyle(palette.text)
                            Spacer(minLength: 0)
                            Button("Ask Again") { claude.forget(key) }.buttonStyle(.link)
                        }
                    }
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 22)
        }
    }

    private func snippet(_ heading: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(heading).font(.system(size: 12)).foregroundStyle(palette.secondary)
            HStack(alignment: .top, spacing: 10) {
                Text(text).font(.system(size: 12, design: .monospaced)).foregroundStyle(palette.text)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(copied == text ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = text
                }
                .buttonStyle(PanelButtonStyle(palette: palette, quiet: true))
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.faint))
        }
    }
}
