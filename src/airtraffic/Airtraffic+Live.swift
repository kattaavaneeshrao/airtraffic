import Foundation
import Darwin

private struct InlineLiveView {
    private var renderedRows = 0

    mutating func render(_ frame: String, tty: FileHandle, rows: Int, cols: Int) {
        let lines = frame.components(separatedBy: "\n").flatMap { line -> [String] in
            guard !line.isEmpty else { return [""] }
            return stride(from: 0, to: line.count, by: cols).map { offset in
                String(line.dropFirst(offset).prefix(cols))
            }
        }.suffix(rows)

        let previousRows = min(renderedRows, rows)
        // Wrap explicitly so the terminal cannot add untracked rows for wide characters.
        var output = "\r\u{1B}[?7l"
        if previousRows > 1 { output += "\u{1B}[\(previousRows - 1)A" }
        output += lines.map { "\u{1B}[2K" + $0 }.joined(separator: "\r\n")

        // Clear only the rows left over from the previous frame, then return to the footer.
        let extraRows = previousRows - lines.count
        if extraRows > 0 {
            output += String(repeating: "\r\n\u{1B}[2K", count: extraRows)
            output += "\u{1B}[\(extraRows)A"
        }
        output += "\u{1B}[?7h"
        Airtraffic.ttyWrite(tty, output)
        renderedRows = lines.count
    }
}

extension Airtraffic {
    static func exitLiveView(savedTermios: termios, tty: FileHandle) {
        var restored = savedTermios
        tcsetattr(rawModeInputFD, TCSAFLUSH, &restored)
        signal(SIGINT, SIG_DFL)
        ttyWrite(tty, "\u{1B}[?25h\n")
    }

    static func getTerminalSize(tty: FileHandle? = nil) -> (rows: Int, cols: Int) {
        var ws = winsize()
        if let fd = tty?.fileDescriptor, ioctl(fd, TIOCGWINSZ, &ws) == 0 && ws.ws_row > 0 && ws.ws_col > 0 {
            return (rows: Int(ws.ws_row), cols: Int(ws.ws_col))
        }
        if ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0 && ws.ws_row > 0 && ws.ws_col > 0 {
            return (rows: Int(ws.ws_row), cols: Int(ws.ws_col))
        }
        if ioctl(STDIN_FILENO, TIOCGWINSZ, &ws) == 0 && ws.ws_row > 0 && ws.ws_col > 0 {
            return (rows: Int(ws.ws_row), cols: Int(ws.ws_col))
        }
        return (rows: 24, cols: 80)
    }

    static func appColumnWidth(terminalCols: Int) -> Int {
        let otherCols = 4 + 4 + colDown + colUp + colTotal
        return min(colName - 5, max(5, terminalCols - otherCols))
    }

    private static func tablePage(
        currentPage: inout Int, itemCount: Int, title: String,
        terminalRows: Int, terminalCols: Int, tableWidth: Int
    ) -> (range: Range<Int>, footer: String) {
        let titleRows = (title.count - 1) / terminalCols + 1
        let tableLineRows = (tableWidth - 1) / terminalCols + 1
        // The column header, two dividers, and totals all span the table width.
        // Reserve a row each for the page count and controls.
        let availableRows = terminalRows - titleRows - 4 * tableLineRows - 2
        let pageSize = max(1, availableRows / tableLineRows)
        let totalPages = itemCount == 0 ? 1 : (itemCount - 1) / pageSize + 1
        currentPage = min(currentPage, totalPages - 1)
        let start = currentPage * pageSize
        let pageCount = "Page \(currentPage + 1)/\(totalPages)"
        let controls = "Controls: → - Next, ← - Previous, Esc - Exit"
        let footer = "\(pageCount.prefix(terminalCols))\n\(controls.prefix(terminalCols))"
        return (start..<min(start + pageSize, itemCount), footer)
    }

    static func runLiveCommand(interval: TimeInterval, once: Bool) async {
        var lastSnapshot: [String: (bytesIn: UInt64, bytesOut: UInt64)] = [:]
        let nettop = NettopParser()
        let appResolver = AppNameResolver()
        let tty = openTTY()
        var currentPage = 0

        if once {
            do {
                let rows = try nettop.sample()
                guard !rows.isEmpty else {
                    ttyWrite(tty, "No network data available from nettop.\n")
                    return
                }
                let byApp = aggregateByApp(rows, resolver: appResolver)
                let deltas = byApp
                    .filter { ($0.bytesIn + $0.bytesOut) > 0 }
                    .sorted { ($0.bytesIn + $0.bytesOut) > ($1.bytesIn + $1.bytesOut) }
                let termSize = getTerminalSize(tty: tty)
                let oncePageSize = max(1, termSize.rows - 1)
                for row in deltas.prefix(oncePageSize) {
                    ttyWrite(tty, rowLine(name: row.name, bytesIn: row.bytesIn, bytesOut: row.bytesOut, interval: interval) + "\n")
                }
            } catch {
                ttyWrite(tty, "Error: \(error)\n")
            }
            return
        }

        var liveView = InlineLiveView()
        ttyWrite(tty, "\u{1B}[?25l")
        rawModeInputFD = STDIN_FILENO
        let savedTermios = enableRawMode(tty: FileHandle.standardInput)
        let sigHandler: @convention(c) (Int32) -> Void = { _ in
            var s = rawModeSaved
            tcsetattr(rawModeInputFD, TCSAFLUSH, &s)
            let restoreTTY = FileHandle(forWritingAtPath: "/dev/tty") ?? FileHandle.standardOutput
            if let d = "\u{1B}[?25h\n".data(using: .utf8) { restoreTTY.write(d) }
            exit(0)
        }
        rawModeSaved = savedTermios
        signal(SIGINT, sigHandler)

        let liveClockFormatter = DateFormatter()
        liveClockFormatter.locale = Locale(identifier: "en_US_POSIX")
        liveClockFormatter.dateFormat = "dd:MM:yyyy HH:mm:ss"

        var lastSampleTime = Date.distantPast
        var lastRows = -1
        var lastCols = -1
        var sampleMessage: String?
        var deltas: [(name: String, bytesIn: UInt64, bytesOut: UInt64)] = []

        while true {
            let key = readNavigationKeyNonBlocking(timeoutMs: 50)
            var needsRender = false

            if let key = key {
                if key == .nextPage {
                    currentPage += 1
                    needsRender = true
                } else if key == .previousPage {
                    currentPage = max(0, currentPage - 1)
                    needsRender = true
                } else if key == .goBack {
                    exitLiveView(savedTermios: savedTermios, tty: tty)
                    return
                }
            }

            let now = Date()
            let termSize = getTerminalSize(tty: tty)
            if termSize.rows != lastRows || termSize.cols != lastCols {
                needsRender = true
            }

            let sampleDue = now.timeIntervalSince(lastSampleTime) >= interval
            if sampleDue {
                lastSampleTime = now
                needsRender = true
                do {
                    let rows = try nettop.sample()
                    if rows.isEmpty {
                        sampleMessage = "No network data available from nettop."
                    } else {
                        sampleMessage = nil
                        let byApp = aggregateByApp(rows, resolver: appResolver)
                        deltas = byApp.map { row in
                            let (prevIn, prevOut) = lastSnapshot[row.name] ?? (0, 0)
                            let dIn = row.bytesIn >= prevIn ? row.bytesIn - prevIn : row.bytesIn
                            let dOut = row.bytesOut >= prevOut ? row.bytesOut - prevOut : row.bytesOut
                            return (row.name, dIn, dOut)
                        }
                        .filter { ($0.bytesIn + $0.bytesOut) > 0 }
                        .sorted { ($0.bytesIn + $0.bytesOut) > ($1.bytesIn + $1.bytesOut) }
                        lastSnapshot = Dictionary(uniqueKeysWithValues: byApp.map { ($0.name, ($0.bytesIn, $0.bytesOut)) })
                    }
                } catch {
                    sampleMessage = "Error: \(error)"
                }
            }

            if needsRender {
                lastRows = termSize.rows
                lastCols = termSize.cols
                let stamp = liveClockFormatter.string(from: Date())
                let title = "AirTraffic - Live (\(stamp))"
                if let sampleMessage {
                    liveView.render("\(title)\n\n\(sampleMessage)\n\nEsc - Exit", tty: tty, rows: termSize.rows, cols: termSize.cols)
                    continue
                }
                let nameColWidth = appColumnWidth(terminalCols: termSize.cols)
                let tableWidth = 4 + 4 + nameColWidth + colDown + colUp + colTotal
                let page = tablePage(
                    currentPage: &currentPage, itemCount: deltas.count, title: title,
                    terminalRows: termSize.rows, terminalCols: termSize.cols, tableWidth: tableWidth
                )
                let display = deltas[page.range]
                var out = title + "\n"
                out += fit("No.", width: 4) + " "
                out += fit("App", width: nameColWidth) + " "
                out += fit("↓ Down/s", width: colDown) + " "
                out += fit("↑ Up/s", width: colUp) + " "
                out += fit("Total/s", width: colTotal) + "\n"
                let lineSep = String(repeating: "─", count: tableWidth) + "\n"
                out += lineSep
                for index in page.range {
                    let row = deltas[index]
                    let inRate = Double(row.bytesIn) / interval
                    let outRate = Double(row.bytesOut) / interval
                    let totalRate = inRate + outRate
                    out += fit("\(index + 1)", width: 4) + " "
                    out += fit(row.name, width: nameColWidth) + " "
                    out += fit(formatRate(inRate), width: colDown) + " "
                    out += fit(formatRate(outRate), width: colUp) + " "
                    out += fit(formatRate(totalRate), width: colTotal) + "\n"
                }
                let totalInRate = display.reduce(0.0) { $0 + (Double($1.bytesIn) / interval) }
                let totalOutRate = display.reduce(0.0) { $0 + (Double($1.bytesOut) / interval) }
                let totalRate = totalInRate + totalOutRate
                out += lineSep
                out += fit("", width: 4) + " "
                out += fit("TOTAL", width: nameColWidth) + " "
                out += fit(formatRate(totalInRate), width: colDown) + " "
                out += fit(formatRate(totalOutRate), width: colUp) + " "
                out += fit(formatRate(totalRate), width: colTotal) + "\n"
                out += page.footer
                liveView.render(out, tty: tty, rows: termSize.rows, cols: termSize.cols)
            }
        }
    }
}

// MARK: - Shared live-table helpers for cumulative views

extension Airtraffic {
    enum NavigationKey {
        case nextPage
        case previousPage
        case goBack
    }

    static func readNavigationKeyNonBlocking(timeoutMs: Int32 = 0) -> NavigationKey? {
        var pfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        let ready = Darwin.poll(&pfd, 1, timeoutMs)
        guard ready > 0, (pfd.revents & Int16(POLLIN)) != 0 else { return nil }

        var byte: UInt8 = 0
        let bytesRead = Darwin.read(STDIN_FILENO, &byte, 1)
        guard bytesRead == 1 else { return nil }

        if byte == 0x1B {
            var pfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            let hasSecond = Darwin.poll(&pfd, 1, 20)
            guard hasSecond > 0, (pfd.revents & Int16(POLLIN)) != 0 else {
                return .goBack
            }

            var second: UInt8 = 0
            let secondRead = Darwin.read(STDIN_FILENO, &second, 1)
            guard secondRead == 1 else { return .goBack }
            guard second == 0x5B else { return .goBack }

            let hasThird = Darwin.poll(&pfd, 1, 20)
            guard hasThird > 0, (pfd.revents & Int16(POLLIN)) != 0 else { return nil }
            var third: UInt8 = 0
            let thirdRead = Darwin.read(STDIN_FILENO, &third, 1)
            guard thirdRead == 1 else { return nil }
            if third == 0x44 { return .previousPage }
            if third == 0x43 { return .nextPage }
            return nil
        } else if byte == 0x03 || byte == 0x11 || byte == 0x71 || byte == 0x51 { // Ctrl-C, Ctrl-Q, 'q', 'Q'
            return .goBack
        }
        return nil
    }

    static func cumulativeHeaderLines(nameColWidth: Int = colName - 5) -> [String] {
        let no = fit("No.", width: 4)
        let app = fit("App", width: nameColWidth)
        let down = fit("↓ Down", width: colDown)
        let up = fit("↑ Up", width: colUp)
        let tot = fit("Total", width: colTotal)
        return [
            "\(no) \(app) \(down) \(up) \(tot)",
            String(repeating: "─", count: 4 + 1 + nameColWidth + 1 + colDown + 1 + colUp + 1 + colTotal),
        ]
    }

    static func cumulativeRowLine(no: Int, name: String, bytesIn: UInt64, bytesOut: UInt64, nameColWidth: Int = colName - 5) -> String {
        let noCol = fit("\(no)", width: 4)
        let nameCol = fit(name, width: nameColWidth)
        let downStr = formatBytes(bytesIn)
        let upStr = formatBytes(bytesOut)
        let totStr = formatBytes(bytesIn + bytesOut)
        return "\(noCol) \(nameCol) \(fit(downStr, width: colDown)) \(fit(upStr, width: colUp)) \(fit(totStr, width: colTotal))"
    }

    static func runLiveCumulative(
        interval: TimeInterval = 1.0,
        emptyMessage: String = "Waiting for data",
        dataProvider: () -> (title: String, apps: [(name: String, bytesIn: UInt64, bytesOut: UInt64)])?
    ) async {
        let tty = openTTY()
        var currentPage = 0

        var liveView = InlineLiveView()
        ttyWrite(tty, "\u{1B}[?25l")
        rawModeInputFD = STDIN_FILENO
        let savedTermios = enableRawMode(tty: FileHandle.standardInput)
        let sigHandler: @convention(c) (Int32) -> Void = { _ in
            var s = rawModeSaved
            tcsetattr(rawModeInputFD, TCSAFLUSH, &s)
            let restoreTTY = FileHandle(forWritingAtPath: "/dev/tty") ?? FileHandle.standardOutput
            if let d = "\u{1B}[?25h\n".data(using: .utf8) { restoreTTY.write(d) }
            exit(0)
        }
        rawModeSaved = savedTermios
        signal(SIGINT, sigHandler)

        var lastRenderTime = Date.distantPast
        var lastRows = -1
        var lastCols = -1

        while true {
            let key = readNavigationKeyNonBlocking(timeoutMs: 50)
            var needsRender = false

            if let key = key {
                if key == .nextPage {
                    currentPage += 1
                    needsRender = true
                } else if key == .previousPage {
                    currentPage = max(0, currentPage - 1)
                    needsRender = true
                } else if key == .goBack {
                    exitLiveView(savedTermios: savedTermios, tty: tty)
                    return
                }
            }

            let now = Date()
            let termSize = getTerminalSize(tty: tty)
            if termSize.rows != lastRows || termSize.cols != lastCols {
                needsRender = true
            }

            if needsRender || now.timeIntervalSince(lastRenderTime) >= interval {
                lastRenderTime = now
                lastRows = termSize.rows
                lastCols = termSize.cols

                let frame: String
                if let (title, apps) = dataProvider() {
                    let nameColWidth = appColumnWidth(terminalCols: termSize.cols)
                    let header = cumulativeHeaderLines(nameColWidth: nameColWidth)
                    let page = tablePage(
                        currentPage: &currentPage, itemCount: apps.count, title: title,
                        terminalRows: termSize.rows, terminalCols: termSize.cols, tableWidth: header[1].count
                    )

                    var out = title + "\n"
                    for line in header { out += line + "\n" }
                    for index in page.range {
                        let row = apps[index]
                        out += cumulativeRowLine(no: index + 1, name: row.name, bytesIn: row.bytesIn, bytesOut: row.bytesOut, nameColWidth: nameColWidth) + "\n"
                    }
                    let totalIn = apps.reduce(UInt64(0)) { $0 + $1.bytesIn }
                    let totalOut = apps.reduce(UInt64(0)) { $0 + $1.bytesOut }
                    out += header[1] + "\n"
                    out += fit("", width: 4) + " "
                    out += fit("TOTAL", width: nameColWidth) + " "
                    out += fit(formatBytes(totalIn), width: colDown) + " "
                    out += fit(formatBytes(totalOut), width: colUp) + " "
                    out += fit(formatBytes(totalIn + totalOut), width: colTotal) + "\n"
                    frame = out + page.footer
                } else {
                    frame = "\(emptyMessage)\n\nEsc - Exit"
                }
                liveView.render(frame, tty: tty, rows: termSize.rows, cols: termSize.cols)
            }
        }
    }

    @discardableResult
    static func enableRawMode(tty: FileHandle) -> termios {
        var saved = termios()
        tcgetattr(tty.fileDescriptor, &saved)
        var raw = saved
        raw.c_lflag &= ~tcflag_t(ECHO | ICANON)
        tcsetattr(tty.fileDescriptor, TCSAFLUSH, &raw)
        return saved
    }
}
