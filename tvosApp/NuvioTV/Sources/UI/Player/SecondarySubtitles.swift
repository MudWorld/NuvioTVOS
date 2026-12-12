import SwiftUI

/// WatchParty: second subtitle shown at the same time (e.g. German + English).
///
/// MPV renders it itself (`secondary-sid`, drawn at the top). Aether only
/// decodes one track, so for Aether the second subtitle is an external
/// subtitle file that is downloaded and parsed here and drawn by
/// `SecondarySubtitleOverlay` on top of the picture.
struct SecondarySubtitleCue: Equatable {
    let start: Double
    let end: Double
    let text: String
}

@MainActor
final class SecondarySubtitleState: ObservableObject {
    @Published private(set) var cues: [SecondarySubtitleCue] = []
    private var loadTask: Task<Void, Never>?
    private var loadedURL: String?

    func load(url urlString: String) {
        guard urlString != loadedURL else { return }
        clear()
        guard let url = URL(string: urlString) else { return }
        loadedURL = urlString
        loadTask = Task { @MainActor [weak self] in
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            guard let answer = try? await URLSession.shared.data(for: request),
                  !Task.isCancelled,
                  let self, self.loadedURL == urlString else { return }
            let parsed = SecondarySubtitleParser.parse(answer.0)
            self.cues = parsed
        }
    }

    func clear() {
        loadTask?.cancel()
        loadTask = nil
        loadedURL = nil
        if !cues.isEmpty { cues = [] }
    }

    func text(at seconds: Double) -> String? {
        guard !cues.isEmpty else { return nil }
        // Binary search for the last cue starting at or before `seconds`.
        var low = 0
        var high = cues.count - 1
        var found = -1
        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].start <= seconds {
                found = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard found >= 0 else { return nil }
        var lines: [String] = []
        var index = found
        // Overlapping cues: collect the few before that are still running.
        while index >= 0, found - index < 4 {
            let cue = cues[index]
            if cue.start <= seconds, seconds <= cue.end {
                lines.insert(cue.text, at: 0)
            }
            index -= 1
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

enum SecondarySubtitleParser {
    static func parse(_ data: Data) -> [SecondarySubtitleCue] {
        let content = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        return parse(content)
    }

    static func parse(_ content: String) -> [SecondarySubtitleCue] {
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var cues: [SecondarySubtitleCue] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            guard line.contains("-->") else {
                index += 1
                continue
            }
            let parts = line.components(separatedBy: "-->")
            guard parts.count >= 2,
                  let start = timestamp(parts[0]),
                  let end = timestamp(parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? "") else {
                index += 1
                continue
            }
            index += 1
            var textLines: [String] = []
            while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                textLines.append(lines[index])
                index += 1
            }
            let text = clean(textLines.joined(separator: "\n"))
            if !text.isEmpty, end > start {
                cues.append(SecondarySubtitleCue(start: start, end: end, text: text))
            }
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// "01:02:03,456", "01:02:03.456" or "02:03.456" → seconds.
    private static func timestamp(_ raw: String) -> Double? {
        let value = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let pieces = value.split(separator: ":").map(String.init)
        guard pieces.count == 2 || pieces.count == 3 else { return nil }
        var total = 0.0
        for piece in pieces {
            guard let number = Double(piece) else { return nil }
            total = total * 60 + number
        }
        return total
    }

    private static func clean(_ text: String) -> String {
        var result = text
        // <i>, </font>, {\an8} …
        while let open = result.range(of: "<"), let close = result.range(of: ">", range: open.upperBound..<result.endIndex) {
            result.removeSubrange(open.lowerBound..<close.upperBound)
        }
        while let open = result.range(of: "{\\"), let close = result.range(of: "}", range: open.upperBound..<result.endIndex) {
            result.removeSubrange(open.lowerBound..<close.upperBound)
        }
        return result
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Aether only: draws the second subtitle at the top of the picture.
struct SecondarySubtitleOverlay: View {
    @ObservedObject var state: SecondarySubtitleState
    @ObservedObject var playback: AetherSubtitleOverlayState
    let subtitleDelaySeconds: Double

    var body: some View {
        VStack {
            if let text = state.text(at: playback.sourceTime - subtitleDelaySeconds) {
                Text(text)
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundColor(Color(red: 1.0, green: 0.92, blue: 0.55))
                    .multilineTextAlignment(.center)
                    .shadow(color: .black.opacity(0.95), radius: 3, x: 0, y: 1)
                    .shadow(color: .black.opacity(0.8), radius: 8)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.top, 70)
                    .padding(.horizontal, 160)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}
