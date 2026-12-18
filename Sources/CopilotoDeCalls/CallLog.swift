import Foundation

/// Registro simples dos tempos da sugestão, para achar onde demora ou trava.
/// Fica só no seu Mac, em ~/Library/Logs/Copiloto de Calls.log.
enum CallLog {
    private static let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/Copiloto de Calls.log")
    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static func write(_ msg: String) {
        let line = "\(fmt.string(from: Date())) \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(data)
            try? h.close()
        } else {
            try? data.write(to: url)
        }
    }
}
