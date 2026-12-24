// Shows on a phone that an adapted app opens and that its screen follows its data. It needs iOS 18: it uses the Observation and
// Synchronization libraries and SwiftUI parts that iOS 16 does not have. The results go to Documents/report.txt, a picture of its
// screen to Documents/screen.png.
import Observation
import SwiftUI
import Synchronization

private let lines = Mutex<[String]>([])
private let start = Date()

private func report(_ line: String) {
    let text = lines.withLock { all -> String in
        all.append(String(format: "%5.2f  ", Date().timeIntervalSince(start)) + line)
        return all.joined(separator: "\n") + "\n"
    }
    try? text.write(to: .documentsDirectory.appending(path: "report.txt"), atomically: true, encoding: .utf8)
}

// Encore's and AttributeGraph's functions behind a redraw, to see which step fails.
private func function<T>(_ name: String, _ type: T.Type) -> T? {
    guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { report("missing function \(name)"); return nil }
    return unsafeBitCast(p, to: type)
}
private enum Steps {
    static let reader = function("encoreViewReader", (@convention(c) () -> UInt64).self)
    static let refresh = function("encoreRefreshReader", (@convention(c) (UInt64) -> Void).self)
    static let resolve = function("AGWeakAttributeGetAttribute", (@convention(c) (UInt64) -> UInt32).self)
    static let invalidate = function("AGGraphInvalidateValue", (@convention(c) (UInt32) -> Void).self)
    static let graph = function("AGGraphGetAttributeGraph", (@convention(c) (UInt32) -> UnsafeRawPointer?).self)
    static let needsUpdate = function("AGGraphSetNeedsUpdate", (@convention(c) (UnsafeRawPointer) -> Void).self)
}

@MainActor private enum Seen {
    static var runs = [String: Int](), shown = [String: Int](), readers = [String: UInt64]()
    static func body(_ view: String, _ value: Int) {
        runs[view, default: 0] += 1; shown[view] = value
        let reader = Steps.reader?() ?? 0; readers[view] = reader
        report("\(view): drawn \(runs[view]!) times, shows \(value), reader \(String(reader, radix: 16))")
    }
}

@MainActor private var window: UIWindow? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first }

@MainActor private func hostingViews(_ view: UIView?) -> [UIView] {
    guard let view else { return [] }
    return (String(cString: object_getClassName(view)).contains("HostingView") ? [view] : []) + view.subviews.flatMap(hostingViews)
}

@MainActor private func takePicture() {
    guard let window else { return report("no window") }
    let png = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    try? png.write(to: .documentsDirectory.appending(path: "screen.png"))
    report("picture taken")
}

@Observable final class Counter { var value = 0 }

struct Inner: View {            // no state of its own
    let counter: Counter
    var body: some View {
        let _ = Seen.body("inner", counter.value)
        Text("Count without state: \(counter.value)")
    }
}

struct Screen: View {
    @State private var counter = Counter()
    @State private var plain = 0

    var body: some View {
        let _ = Seen.body("screen", counter.value)
        ContentUnavailableView {
            Label("Encore Check", systemImage: "checkmark.seal")
        } description: {
            Text("Made for iOS 18, running on iOS \(UIDevice.current.systemVersion). Count: \(counter.value), plain: \(plain)")
            Inner(counter: counter)
        } actions: {
            Button("Add one") { counter.value += 1 }.buttonStyle(.borderedProminent)
        }
        .sensoryFeedback(.success, trigger: counter.value)
        .onChange(of: counter.value, initial: true) { old, new in report("onChange \(old) -> \(new)") }
        .task { await check() }
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    private func verdict(_ step: String) {
        for view in ["screen", "inner"] { report("\(Seen.shown[view] == counter.value ? "ok  " : "FAIL") \(view) after \(step): shows \(Seen.shown[view] ?? -1) of \(counter.value)") }
    }

    private func check() async {
        report("screen shown on iOS \(UIDevice.current.systemVersion), main thread \(Thread.isMainThread), scene state \(window?.windowScene?.activationState.rawValue ?? -9)")
        report("hosting views: \(hostingViews(window).map { String(cString: object_getClassName($0)).prefix(60) })")
        await pause(0.5)
        let before = Seen.runs["screen"] ?? 0; plain += 1; await pause(0.5)
        report("\(Seen.runs["screen"] ?? 0 > before ? "ok  " : "FAIL") plain state redraws the screen")
        counter.value += 1; await pause(2); verdict("a change")
        takePicture()
        counter.value += 1
        for view in ["screen", "inner"] { if let r = Seen.readers[view], r != 0 { Steps.refresh?(r) } }
        await pause(1.5); verdict("a change and an extra refresh")
        counter.value += 1
        for view in ["screen", "inner"] {
            guard let r = Seen.readers[view], r != 0, let attribute = Steps.resolve?(r) else { report("\(view): no reader"); continue }
            let graph = Steps.graph?(attribute)
            report("\(view): reader \(String(r, radix: 16)) is attribute \(String(attribute, radix: 16)), graph \(graph == nil ? "none" : "found")")
            guard attribute != 0, attribute & 3 == 0 else { continue }
            Steps.invalidate?(attribute); if let graph { Steps.needsUpdate?(graph) }
        }
        for host in hostingViews(window) { host.setNeedsLayout(); host.layoutIfNeeded() }
        verdict("doing it by hand, at once"); await pause(1); verdict("doing it by hand, a second later")
        plain += 1; await pause(0.5); verdict("a plain change")
        report("finished")
    }
}

@main struct EncoreCheck: App {
    init() { report("started") }
    var body: some Scene { WindowGroup { Screen() } }
}
