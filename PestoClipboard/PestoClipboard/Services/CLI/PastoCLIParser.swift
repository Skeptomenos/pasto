import Foundation

public enum PastoParsedInvocation: Equatable, Sendable {
    case help
    case version
    case mcp(httpMode: Bool, host: String, port: Int, socketPathOverride: String?)
    case execute(
        request: PastoIPCRequest,
        jsonOutput: Bool,
        quietOutput: Bool,
        rawOutput: Bool,
        ocrOnly: Bool,
        outputPath: String?,
        socketPathOverride: String?
    )
}

public enum PastoCLIParseError: LocalizedError, Equatable, Sendable {
    case message(String)

    public var errorDescription: String? {
        switch self {
        case .message(let msg): return msg
        }
    }
}

public enum PastoCLIParser {
    public nonisolated static let versionString = "pasto 0.5.5"

    public nonisolated static let helpText = """
    pasto — Command-line interface for Pasto visual clipboard manager

    USAGE:
      pasto <command> [options] [arguments]

    CLIPBOARD & HISTORY:
      add [text...]              Add text (or stdin), --image <path>, or --file <path>
      list, ls                   List recent clipboard items (--kind, --app, --pinboard, --since)
      search, find <query>       Search text, titles, links, apps, files, and image OCR
      get, cat [target]          Print raw content of an item to stdout (default: 1 = latest)
      copy, cp [target]          Copy item back to the macOS clipboard (--plain)
      paste [target]             Copy item and paste (⌘V) into active or --app <name>

    ORGANIZE & PINBOARDS:
      pin <target> [pinboard]    Pin item (optionally into a named Pinboard; --create)
      unpin <target> [pinboard]  Remove item from a Pinboard (or unpin completely)
      rename <target> [title]    Set or --clear custom card title
      rm, delete <target...>     Delete one or more items from history
      clear --yes                Clear unpinned history (--include-pinned to clear all)
      pinboards [subcommand]     Manage Pinboards: list | create <name> [--color <c>]
                                 | rename <board> <new> | color <board> <c> | rm <board>

    PASTE STACK & DAEMON:
      stack [subcommand]         Manage Paste Stack: status | push <target...>
                                 | pop [--paste] | paste-all [--sep <mode>] | undo | reverse | clear
      mcp [--http] [--port <p>]  Start MCP server (Streamable HTTP inside Pasto.app on :19845 by default;
                                 --http runs standalone HTTP, default CLI subcommand runs stdio)
      status                     Show Pasto daemon, IPC socket, SQLite store, and item counts
      pause | resume             Pause or resume live clipboard monitoring
      open | close               Open or close the bottom Pasto drawer

    TARGETS:
      Items accept a 1-based index (1 = newest), 'latest', 4+ char ID prefix, or full UUID.
      Pinboards accept a Pinboard name (case-insensitive), 1-based index, or ID prefix.

    GLOBAL FLAGS:
      -j, --json                 Emit machine-readable JSON
      -q, --quiet                Compact tabular / ID-only output
      -h, --help                 Show this help message
      -v, --version              Show version
    """

    public nonisolated static func parse(
        arguments: [String],
        stdinReader: () -> String? = { nil }
    ) throws -> PastoParsedInvocation {
        guard !arguments.isEmpty else {
            return .help
        }

        var jsonOutput = false
        var quietOutput = false
        var rawOutput = false
        var ocrOnly = false
        var outputPath: String?
        var socketOverride: String?
        var remaining: [String] = []

        var i = 0
        while i < arguments.count {
            let arg = arguments[i]
            if arg == "--" {
                remaining.append(contentsOf: arguments[(i + 1)...])
                break
            }
            switch arg {
            case "-h", "--help":
                return .help
            case "-v", "--version":
                return .version
            case "-j", "--json":
                jsonOutput = true
            case "-q", "--quiet":
                quietOutput = true
            case "--raw":
                rawOutput = true
            case "--ocr":
                ocrOnly = true
            case "-o", "--out", "--output":
                guard i + 1 < arguments.count else {
                    throw PastoCLIParseError.message("Missing path after \(arg)")
                }
                outputPath = arguments[i + 1]
                i += 1
            case "--socket":
                guard i + 1 < arguments.count else {
                    throw PastoCLIParseError.message("Missing path after --socket")
                }
                socketOverride = arguments[i + 1]
                i += 1
            default:
                remaining.append(arg)
            }
            i += 1
        }

        guard let subcommand = remaining.first?.lowercased() else {
            return .help
        }
        let subArgs = Array(remaining.dropFirst())

        func wrap(_ req: PastoIPCRequest) -> PastoParsedInvocation {
            .execute(
                request: req,
                jsonOutput: jsonOutput,
                quietOutput: quietOutput,
                rawOutput: rawOutput,
                ocrOnly: ocrOnly,
                outputPath: outputPath,
                socketPathOverride: socketOverride
            )
        }

        switch subcommand {
        case "help":
            return .help
        case "version":
            return .version
        case "mcp":
            var httpMode = false
            var host = "127.0.0.1"
            var port = PastoMCPHTTPServer.defaultPort
            var idx = 0
            while idx < subArgs.count {
                let arg = subArgs[idx]
                switch arg {
                case "--http":
                    httpMode = true
                case "--stdio":
                    httpMode = false
                case "--host", "--bind":
                    guard idx + 1 < subArgs.count else {
                        throw PastoCLIParseError.message("Missing host after \(arg)")
                    }
                    host = subArgs[idx + 1]
                    httpMode = true
                    idx += 1
                case "--port", "-p":
                    guard idx + 1 < subArgs.count, let parsedPort = Int(subArgs[idx + 1]), (1024...65535).contains(parsedPort) else {
                        throw PastoCLIParseError.message("Expected valid port (1024-65535) after \(arg)")
                    }
                    port = parsedPort
                    httpMode = true
                    idx += 1
                default:
                    throw PastoCLIParseError.message("Unknown flag '\(arg)' for `pasto mcp`")
                }
                idx += 1
            }
            return .mcp(httpMode: httpMode, host: host, port: port, socketPathOverride: socketOverride)
        case "status":
            return wrap(PastoIPCRequest(command: .status))
        case "pause":
            return wrap(PastoIPCRequest(command: .pause))
        case "resume":
            return wrap(PastoIPCRequest(command: .resume))
        case "open":
            return wrap(PastoIPCRequest(command: .openDrawer))
        case "close":
            return wrap(PastoIPCRequest(command: .closeDrawer))

        case "add":
            return wrap(try parseAdd(subArgs, stdinReader: stdinReader))

        case "list", "ls":
            return wrap(try parseListOrSearch(command: .list, args: subArgs, requiresQuery: false))

        case "search", "find":
            return wrap(try parseListOrSearch(command: .search, args: subArgs, requiresQuery: true))

        case "get", "cat":
            var plain = false
            var uti: String?
            var positionals: [String] = []
            var idx = 0
            while idx < subArgs.count {
                let a = subArgs[idx]
                if a == "--plain" {
                    plain = true
                } else if a == "--uti" || a == "--format" {
                    guard idx + 1 < subArgs.count else {
                        throw PastoCLIParseError.message("Missing UTI or format name after \(a)")
                    }
                    uti = subArgs[idx + 1]
                    idx += 1
                } else if a.hasPrefix("-") {
                    throw PastoCLIParseError.message("Unknown flag '\(a)' for `pasto get`")
                } else {
                    positionals.append(a)
                }
                idx += 1
            }
            let target = positionals.first ?? "1"
            return wrap(PastoIPCRequest(
                command: .get,
                targets: [target],
                plainText: plain,
                includeRawData: !ocrOnly && !jsonOutput && uti == nil,
                uti: uti
            ))

        case "copy", "cp":
            var plain: Bool?
            var positionals: [String] = []
            for a in subArgs {
                if a == "--plain" {
                    plain = true
                } else if a.hasPrefix("-") {
                    throw PastoCLIParseError.message("Unknown flag '\(a)' for `pasto copy`")
                } else {
                    positionals.append(a)
                }
            }
            let target = positionals.first ?? "1"
            return wrap(PastoIPCRequest(command: .copy, targets: [target], plainText: plain))

        case "paste":
            var plain: Bool?
            var targetApp: String?
            var positionals: [String] = []
            var idx = 0
            while idx < subArgs.count {
                let a = subArgs[idx]
                switch a {
                case "--plain":
                    plain = true
                case "-a", "--app":
                    guard idx + 1 < subArgs.count else {
                        throw PastoCLIParseError.message("Missing application name after \(a)")
                    }
                    targetApp = subArgs[idx + 1]
                    idx += 1
                default:
                    if a.hasPrefix("-") {
                        throw PastoCLIParseError.message("Unknown flag '\(a)' for `pasto paste`")
                    }
                    positionals.append(a)
                }
                idx += 1
            }
            let target = positionals.first ?? "1"
            return wrap(PastoIPCRequest(
                command: .paste,
                targets: [target],
                plainText: plain,
                targetApp: targetApp
            ))

        case "pin":
            var createBoard = false
            var color: String?
            var boardFlag: String?
            var positionals: [String] = []
            var idx = 0
            while idx < subArgs.count {
                let a = subArgs[idx]
                switch a {
                case "--create", "--create-pinboard":
                    createBoard = true
                case "-c", "--color":
                    guard idx + 1 < subArgs.count else {
                        throw PastoCLIParseError.message("Missing color after \(a)")
                    }
                    color = subArgs[idx + 1]
                    idx += 1
                case "-p", "--pinboard":
                    guard idx + 1 < subArgs.count else {
                        throw PastoCLIParseError.message("Missing pinboard name after \(a)")
                    }
                    boardFlag = subArgs[idx + 1]
                    idx += 1
                default:
                    if a.hasPrefix("-") {
                        throw PastoCLIParseError.message("Unknown flag '\(a)' for `pasto pin`")
                    }
                    positionals.append(a)
                }
                idx += 1
            }
            guard let target = positionals.first else {
                throw PastoCLIParseError.message("Usage: pasto pin <target> [pinboard]")
            }
            let board = boardFlag ?? (positionals.count > 1 ? positionals.dropFirst().joined(separator: " ") : nil)
            return wrap(PastoIPCRequest(
                command: .pin,
                targets: [target],
                pinboard: board,
                createPinboardIfMissing: createBoard,
                color: color
            ))

        case "unpin":
            var boardFlag: String?
            var positionals: [String] = []
            var idx = 0
            while idx < subArgs.count {
                let a = subArgs[idx]
                if a == "-p" || a == "--pinboard" {
                    guard idx + 1 < subArgs.count else {
                        throw PastoCLIParseError.message("Missing pinboard name after \(a)")
                    }
                    boardFlag = subArgs[idx + 1]
                    idx += 1
                } else if a.hasPrefix("-") {
                    throw PastoCLIParseError.message("Unknown flag '\(a)' for `pasto unpin`")
                } else {
                    positionals.append(a)
                }
                idx += 1
            }
            guard let target = positionals.first else {
                throw PastoCLIParseError.message("Usage: pasto unpin <target> [pinboard]")
            }
            let board = boardFlag ?? (positionals.count > 1 ? positionals.dropFirst().joined(separator: " ") : nil)
            return wrap(PastoIPCRequest(command: .unpin, targets: [target], pinboard: board))

        case "rename":
            var clearTitle = false
            var positionals: [String] = []
            for a in subArgs {
                if a == "--clear" {
                    clearTitle = true
                } else if a.hasPrefix("-") {
                    throw PastoCLIParseError.message("Unknown flag '\(a)' for `pasto rename`")
                } else {
                    positionals.append(a)
                }
            }
            guard let target = positionals.first else {
                throw PastoCLIParseError.message("Usage: pasto rename <target> <title> (or --clear)")
            }
            let newTitle = positionals.count > 1 ? positionals.dropFirst().joined(separator: " ") : nil
            if !clearTitle && newTitle == nil {
                throw PastoCLIParseError.message("Provide a new title or pass --clear")
            }
            return wrap(PastoIPCRequest(
                command: .rename,
                targets: [target],
                title: newTitle,
                clearTitle: clearTitle || (newTitle?.isEmpty == true)
            ))

        case "rm", "delete":
            let targets = subArgs.filter { !$0.hasPrefix("-") }
            guard !targets.isEmpty else {
                throw PastoCLIParseError.message("Usage: pasto rm <target...>")
            }
            return wrap(PastoIPCRequest(command: .delete, targets: targets))

        case "clear":
            var includePinned = false
            var confirmed = false
            for a in subArgs {
                switch a {
                case "--include-pinned", "--all":
                    includePinned = true
                case "-y", "--yes", "--force":
                    confirmed = true
                default:
                    throw PastoCLIParseError.message("Unknown flag '\(a)' for `pasto clear`")
                }
            }
            guard confirmed else {
                throw PastoCLIParseError.message("Pass --yes to confirm clearing clipboard history")
            }
            return wrap(PastoIPCRequest(command: .clear, includePinned: includePinned))

        case "pinboards", "boards":
            return wrap(try parsePinboards(subArgs))

        case "stack":
            return wrap(try parseStack(subArgs))

        default:
            throw PastoCLIParseError.message("Unknown command '\(subcommand)'. Run `pasto --help` for usage.")
        }
    }

    // MARK: - Sub-parsers

    private nonisolated static func parseAdd(
        _ args: [String],
        stdinReader: () -> String?
    ) throws -> PastoIPCRequest {
        var title: String?
        var pinboard: String?
        var createBoard = false
        var color: String?
        var files: [String] = []
        var imagePath: String?
        var plainText = false
        var noClipboard = false
        var textParts: [String] = []

        var idx = 0
        while idx < args.count {
            let a = args[idx]
            switch a {
            case "-t", "--title":
                guard idx + 1 < args.count else { throw PastoCLIParseError.message("Missing title after \(a)") }
                title = args[idx + 1]
                idx += 1
            case "-p", "--pinboard":
                guard idx + 1 < args.count else { throw PastoCLIParseError.message("Missing pinboard after \(a)") }
                pinboard = args[idx + 1]
                idx += 1
            case "--create", "--create-pinboard":
                createBoard = true
            case "-c", "--color":
                guard idx + 1 < args.count else { throw PastoCLIParseError.message("Missing color after \(a)") }
                color = args[idx + 1]
                idx += 1
            case "-f", "--file":
                guard idx + 1 < args.count else { throw PastoCLIParseError.message("Missing file path after \(a)") }
                files.append(args[idx + 1])
                idx += 1
            case "-i", "--image":
                guard idx + 1 < args.count else { throw PastoCLIParseError.message("Missing image path after \(a)") }
                imagePath = args[idx + 1]
                idx += 1
            case "--plain":
                plainText = true
            case "--no-clipboard", "--history-only":
                noClipboard = true
            default:
                if a.hasPrefix("-") {
                    throw PastoCLIParseError.message("Unknown flag '\(a)' for `pasto add`")
                }
                textParts.append(a)
            }
            idx += 1
        }

        if let imagePath {
            return PastoIPCRequest(
                command: .addImage,
                title: title,
                pinboard: pinboard,
                createPinboardIfMissing: createBoard,
                color: color,
                imagePath: imagePath,
                noClipboard: noClipboard
            )
        }

        if !files.isEmpty {
            return PastoIPCRequest(
                command: .addFiles,
                title: title,
                pinboard: pinboard,
                createPinboardIfMissing: createBoard,
                color: color,
                filePaths: files,
                noClipboard: noClipboard
            )
        }

        let resolvedText: String?
        if !textParts.isEmpty {
            resolvedText = textParts.joined(separator: " ")
        } else {
            resolvedText = stdinReader()
        }

        guard let text = resolvedText, !text.isEmpty else {
            throw PastoCLIParseError.message("Provide text arguments, pipe stdin, or use --file / --image")
        }

        return PastoIPCRequest(
            command: .addText,
            text: text,
            title: title,
            pinboard: pinboard,
            createPinboardIfMissing: createBoard,
            color: color,
            plainText: plainText,
            noClipboard: noClipboard
        )
    }

    private nonisolated static func parseListOrSearch(
        command: PastoCommand,
        args: [String],
        requiresQuery: Bool
    ) throws -> PastoIPCRequest {
        var kindFilter: String?
        var appFilter: String?
        var pinboard: String?
        var sinceFilter: String?
        var pinnedOnly = false
        var limit: Int?
        var queryParts: [String] = []

        var idx = 0
        while idx < args.count {
            let a = args[idx]
            switch a {
            case "-k", "--kind", "--type":
                guard idx + 1 < args.count else { throw PastoCLIParseError.message("Missing kind after \(a)") }
                kindFilter = args[idx + 1]
                idx += 1
            case "-a", "--app":
                guard idx + 1 < args.count else { throw PastoCLIParseError.message("Missing app filter after \(a)") }
                appFilter = args[idx + 1]
                idx += 1
            case "-p", "--pinboard":
                guard idx + 1 < args.count else { throw PastoCLIParseError.message("Missing pinboard after \(a)") }
                pinboard = args[idx + 1]
                idx += 1
            case "-s", "--since":
                guard idx + 1 < args.count else { throw PastoCLIParseError.message("Missing date filter after \(a)") }
                sinceFilter = args[idx + 1]
                idx += 1
            case "--pinned":
                pinnedOnly = true
            case "-n", "--limit":
                guard idx + 1 < args.count, let parsed = Int(args[idx + 1]), parsed >= 0 else {
                    throw PastoCLIParseError.message("Invalid non-negative integer after \(a)")
                }
                limit = parsed
                idx += 1
            case "--all":
                limit = 0
            default:
                if a.hasPrefix("-") {
                    throw PastoCLIParseError.message("Unknown flag '\(a)'")
                }
                queryParts.append(a)
            }
            idx += 1
        }

        let joinedQuery = queryParts.joined(separator: " ")
        if requiresQuery && joinedQuery.isEmpty && kindFilter == nil && appFilter == nil && pinboard == nil && sinceFilter == nil {
            throw PastoCLIParseError.message("Usage: pasto search <query> [--kind <kind>] [--app <app>] [--since <range>]")
        }

        return PastoIPCRequest(
            command: command,
            query: joinedQuery.isEmpty ? nil : joinedQuery,
            pinboard: pinboard,
            kindFilter: kindFilter,
            appFilter: appFilter,
            sinceFilter: sinceFilter,
            pinnedOnly: pinnedOnly ? true : nil,
            limit: limit ?? (command == .search ? 50 : 25)
        )
    }

    private nonisolated static func parsePinboards(_ args: [String]) throws -> PastoIPCRequest {
        guard let sub = args.first?.lowercased() else {
            return PastoIPCRequest(command: .pinboardsList)
        }
        let rest = Array(args.dropFirst())
        switch sub {
        case "list", "ls":
            return PastoIPCRequest(command: .pinboardsList)
        case "create", "add", "new":
            var color: String?
            var nameParts: [String] = []
            var idx = 0
            while idx < rest.count {
                let a = rest[idx]
                if a == "-c" || a == "--color" {
                    guard idx + 1 < rest.count else { throw PastoCLIParseError.message("Missing color after \(a)") }
                    color = rest[idx + 1]
                    idx += 1
                } else if a.hasPrefix("-") {
                    throw PastoCLIParseError.message("Unknown flag '\(a)' for `pasto pinboards create`")
                } else {
                    nameParts.append(a)
                }
                idx += 1
            }
            let name = nameParts.joined(separator: " ")
            guard !name.isEmpty else {
                throw PastoCLIParseError.message("Usage: pasto pinboards create <name> [--color <color>]")
            }
            return PastoIPCRequest(command: .pinboardCreate, title: name, color: color)

        case "rename":
            guard rest.count >= 2 else {
                throw PastoCLIParseError.message("Usage: pasto pinboards rename <board> <new-name>")
            }
            let board = rest[0]
            let newName = rest.dropFirst().joined(separator: " ")
            return PastoIPCRequest(command: .pinboardRename, title: newName, pinboard: board)

        case "color":
            guard rest.count >= 2 else {
                throw PastoCLIParseError.message("Usage: pasto pinboards color <board> <color>")
            }
            return PastoIPCRequest(command: .pinboardColor, pinboard: rest[0], color: rest[1])

        case "rm", "delete", "remove":
            guard !rest.isEmpty else {
                throw PastoCLIParseError.message("Usage: pasto pinboards rm <board>")
            }
            return PastoIPCRequest(command: .pinboardDelete, pinboard: rest.joined(separator: " "))

        default:
            throw PastoCLIParseError.message("Unknown pinboards subcommand '\(sub)'. Use: list, create, rename, color, rm")
        }
    }

    private nonisolated static func parseStack(_ args: [String]) throws -> PastoIPCRequest {
        guard let sub = args.first?.lowercased() else {
            return PastoIPCRequest(command: .stackStatus)
        }
        let rest = Array(args.dropFirst())
        switch sub {
        case "status", "ls", "list":
            return PastoIPCRequest(command: .stackStatus)
        case "push", "add", "enqueue":
            let targets = rest.isEmpty ? ["1"] : rest
            return PastoIPCRequest(command: .stackPush, targets: targets)
        case "pop", "next":
            var paste = false
            var plain: Bool?
            for a in rest {
                switch a {
                case "--paste": paste = true
                case "--plain": plain = true
                default: throw PastoCLIParseError.message("Unknown flag '\(a)' for `pasto stack pop`")
                }
            }
            return PastoIPCRequest(command: .stackPop, plainText: plain, pasteOnPop: paste)
        case "paste-all", "join":
            var paste = false
            var plain: Bool?
            var sep = "newline"
            var idx = 0
            while idx < rest.count {
                let a = rest[idx]
                switch a {
                case "--paste":
                    paste = true
                case "--plain":
                    plain = true
                case "--sep", "--separator":
                    guard idx + 1 < rest.count else {
                        throw PastoCLIParseError.message("Missing separator after \(a)")
                    }
                    sep = rest[idx + 1]
                    idx += 1
                default:
                    throw PastoCLIParseError.message("Unknown flag '\(a)' for `pasto stack paste-all`")
                }
                idx += 1
            }
            return PastoIPCRequest(command: .stackPasteAll, plainText: plain, pasteOnPop: paste, separator: sep)
        case "undo":
            return PastoIPCRequest(command: .stackUndo)
        case "clear":
            return PastoIPCRequest(command: .stackClear)
        case "reverse":
            return PastoIPCRequest(command: .stackReverse)
        case "start":
            return PastoIPCRequest(command: .stackStart)
        case "stop":
            return PastoIPCRequest(command: .stackStop)
        default:
            throw PastoCLIParseError.message("Unknown stack subcommand '\(sub)'. Use: status, push, pop, reverse, clear, start, stop")
        }
    }
}
