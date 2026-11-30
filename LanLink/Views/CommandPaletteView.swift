import SwiftUI
import SwiftData

/// ⌘K: one field, conversations and commands in one ranked list.
struct CommandPaletteView: View {
    @Environment(LanLinkViewModel.self) private var viewModel
    @Environment(ThemeManager.self) private var theme
    @Environment(\.openSettings) private var openSettings
    @Query(sort: \Conversation.lastActivityAt, order: .reverse) private var conversations: [Conversation]

    @State private var query = ""
    @State private var selection = 0
    @FocusState private var focused: Bool

    private enum Item: Identifiable {
        case conversation(UUID, String)
        case room(UUID, String)
        case command(Command, available: Bool, reason: String?)

        var id: String {
            switch self {
            case .conversation(let id, _), .room(let id, _): return id.uuidString
            case .command(let command, _, _): return "cmd-\(command.id)"
            }
        }
    }

    private var items: [Item] {
        let context = viewModel.commandContext()
        let text = query.hasPrefix("/") ? String(query.dropFirst()) : query
        var chats: [(Item, Int)] = []
        if !query.hasPrefix("/") {
            for room in viewModel.rooms.sortedRooms {
                if let start = CommandRegistry.matchStart(text, in: room.title) {
                    chats.append((.room(room.id, room.title), start))
                }
            }
            for conversation in conversations {
                let title = viewModel.title(of: conversation)
                if let start = CommandRegistry.matchStart(text, in: title) {
                    chats.append((.conversation(conversation.id, title), start))
                }
            }
        }
        let commands: [Item] = CommandRegistry.match(text).map { command in
            let reason = context.flatMap { command.unavailableReason($0) }
            return .command(command, available: reason == nil, reason: reason)
        }
        let rankedChats = chats.sorted { $0.1 < $1.1 }.map(\.0)
        return Array((rankedChats + commands).prefix(12))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "command")
                    .foregroundStyle(.secondary)
                TextField("Search chats or type a command", text: $query)
                    .textFieldStyle(.plain)
                    .font(.lanlinkMono)
                    .focused($focused)
                    .onSubmit { runSelected() }
            }
            .padding(12)
            Divider()
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        row(item, selected: index == selection)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selection = index
                                runSelected()
                            }
                    }
                    if items.isEmpty {
                        Text("No matches").font(.caption).foregroundStyle(.secondary).padding(12)
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 320)
        }
        .frame(width: 480)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), enabled: theme.glassEnabled)
        .shadow(radius: 20)
        .onAppear {
            focused = true
            selection = 0
        }
        .onChange(of: query) { _, _ in selection = 0 }
        .onKeyPress(.downArrow) {
            selection = min(selection + 1, max(items.count - 1, 0))
            return .handled
        }
        .onKeyPress(.upArrow) {
            selection = max(selection - 1, 0)
            return .handled
        }
        .onKeyPress(.escape) {
            close()
            return .handled
        }
    }

    @ViewBuilder
    private func row(_ item: Item, selected: Bool) -> some View {
        HStack(spacing: 10) {
            switch item {
            case .conversation(_, let title):
                Image(systemName: "bubble.left.and.bubble.right").frame(width: 18)
                Text(title)
                Spacer()
                Text("chat").font(.caption2).foregroundStyle(.tertiary)
            case .room(_, let title):
                Image(systemName: "timer").frame(width: 18)
                Text(title)
                Spacer()
                Text("room").font(.caption2).foregroundStyle(.tertiary)
            case .command(let command, let available, let reason):
                Image(systemName: "chevron.right.2").frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(command.title)
                    if let reason, !available {
                        Text(reason).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let slash = command.slash {
                    Text("/\(slash)").font(.lanlinkMono.weight(.light)).foregroundStyle(.secondary)
                }
            }
        }
        .font(.lanlinkMono)
        .opacity(isAvailable(item) ? 1 : 0.45)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(selected ? theme.bubbleTheme.accent.opacity(0.18) : .clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func isAvailable(_ item: Item) -> Bool {
        if case .command(_, let available, _) = item { return available }
        return true
    }

    private func runSelected() {
        let list = items
        guard list.indices.contains(selection) else { return }
        switch list[selection] {
        case .conversation(let id, _), .room(let id, _):
            viewModel.selectedConversationID = id
            close()
        case .command(let command, _, _):
            // "/room 30m" typed in the palette passes "30m" as the argument.
            let argument = CommandRegistry.parse(query).map(\.1) ?? ""
            guard let context = viewModel.commandContext() else { return }
            let effect = CommandRegistry.run(command, argument: argument, context: context)
            close()
            if effect == .openSheet(.settings) {
                openSettings()
            } else {
                viewModel.apply(effect)
            }
        }
    }

    private func close() {
        query = ""
        viewModel.paletteVisible = false
    }
}

/// Commands matching the "/…" draft, shown above the chat input.
struct SlashSuggestionsView: View {
    let draft: String
    let context: CommandContext?

    var body: some View {
        let word = String(draft.dropFirst().prefix { !$0.isWhitespace })
        let matches = Array(CommandRegistry.match(word).prefix(5))
        if !matches.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(matches) { command in
                    let reason = context.flatMap { command.unavailableReason($0) }
                    HStack {
                        Text("/\(command.slash ?? command.id)").font(.lanlinkMono)
                        Text(command.title).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if let reason {
                            Text(reason).font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                    .opacity(reason == nil ? 1 : 0.5)
                }
            }
            .padding(10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 12)
        }
    }
}
