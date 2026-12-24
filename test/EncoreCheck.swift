// Shows on a phone that an adapted app opens. It needs iOS 18: it uses the Observation and Synchronization libraries and SwiftUI
// parts that iOS 16 does not have. What happened goes to Documents/report.txt, a picture of its screen to Documents/screen.png.
import Observation
import SwiftUI
import Synchronization

private let lines = Mutex<[String]>([])

private func report(_ line: String) {
    let text = lines.withLock { all -> String in
        all.append(line)
        return all.joined(separator: "\n") + "\n"
    }
    try? text.write(to: .documentsDirectory.appending(path: "report.txt"), atomically: true, encoding: .utf8)
}

@MainActor private func takePicture() {
    guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return report("no window") }
    let png = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    try? png.write(to: .documentsDirectory.appending(path: "screen.png"))
    report("picture taken")
}

@Observable final class Counter { var value = 0 }

struct Screen: View {
    @State private var counter = Counter()

    var body: some View {
        ContentUnavailableView {
            Label("Encore Check", systemImage: "checkmark.seal")
        } description: {
            Text("Made for iOS 18, running on iOS \(UIDevice.current.systemVersion). Count: \(counter.value)")
        } actions: {
            Button("Add one") { counter.value += 1 }.buttonStyle(.borderedProminent)
        }
        .sensoryFeedback(.success, trigger: counter.value)
        .onChange(of: counter.value, initial: true) { old, new in report("view updated, count \(old) -> \(new)") }
        .task {
            report("screen shown on iOS \(UIDevice.current.systemVersion)")
            for _ in 1...3 {
                try? await Task.sleep(for: .seconds(1))
                counter.value += 1
            }
            try? await Task.sleep(for: .seconds(1))
            takePicture()
        }
    }
}

@main struct EncoreCheck: App {
    init() { report("started") }
    var body: some Scene { WindowGroup { Screen() } }
}
