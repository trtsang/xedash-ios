import Foundation

/// Nhat ky hoat dong cua app (hien trong Dev mode). Giu toi da 800 dong gan nhat.
final class AppLog: ObservableObject {
    static let shared = AppLog()

    struct Entry: Identifiable {
        let id = UUID()
        let time: Date
        let tag: String
        let text: String
    }

    @Published private(set) var entries: [Entry] = []
    private let maxCount = 800
    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// Goi duoc tu moi luong.
    func add(_ tag: String, _ text: String) {
        let e = Entry(time: Date(), tag: tag, text: text)
        if Thread.isMainThread { append(e) } else { DispatchQueue.main.async { self.append(e) } }
    }

    private func append(_ e: Entry) {
        entries.append(e)
        if entries.count > maxCount { entries.removeFirst(entries.count - maxCount) }
    }

    func clear() { entries.removeAll() }

    func line(_ e: Entry) -> String { "\(AppLog.fmt.string(from: e.time)) [\(e.tag)] \(e.text)" }

    var fullText: String { entries.map(line).joined(separator: "\n") }
}
