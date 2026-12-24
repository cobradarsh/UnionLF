// Shows on a phone that an adapted app opens and that its screen follows its data. It needs iOS 18: it uses the Observation and
// Synchronization libraries and SwiftUI parts that iOS 16 does not have. The results go to Documents/report.txt, pictures of its screens
// next to it. When a step ends the app, the report ends with the step's name: opened again, the app goes on with the step after it.
import MachO
import Observation
import SwiftUI
import Synchronization
import Translation

private let lines = Mutex(((try? String(contentsOf: .documentsDirectory.appending(path: "report.txt"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
private let start = Date()

func report(_ line: String) {
    let text = lines.withLock { all -> String in
        all.append(String(format: "%5.2f  ", Date().timeIntervalSince(start)) + line)
        return all.joined(separator: "\n") + "\n"
    }
    try? text.write(to: .documentsDirectory.appending(path: "report.txt"), atomically: true, encoding: .utf8)
}

/// A step that keeps the main thread busy for ever is ended, so that the others get their turn at the next start.
private let missed = Mutex(0)
@MainActor private func watch() {
    Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in missed.withLock { $0 = 0 } }
    Thread.detachNewThread {
        while true {
            Thread.sleep(forTimeInterval: 1)
            if missed.withLock({ $0 += 1; return $0 }) > 8 { report("FAIL it hangs"); abort() }
        }
    }
}

/// The steps that were begun, in earlier starts too.
@MainActor enum Steps {
    private static let file = URL.documentsDirectory.appending(path: "steps.txt")
    private static var begun = Set(((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
    /// Whether the step is still to be done.
    static func begin(_ name: String) -> Bool {
        guard begun.insert(name).inserted else { return false }
        try? begun.sorted().joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        report("     \(name) ...")
        return true
    }
}

@MainActor private enum Seen {
    static var runs = [String: Int](), shown = [String: Int]()
    static func body(_ view: String, _ value: Int) { runs[view, default: 0] += 1; shown[view] = value }
}

@MainActor private func takePicture(_ name: String) {
    guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return report("no window") }
    let size = CGSize(width: window.bounds.width / 2, height: window.bounds.height / 2)
    let png = UIGraphicsImageRenderer(size: size).pngData { _ in window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: false) }
    try? png.write(to: .documentsDirectory.appending(path: name + ".png"))
}

@Observable final class Counter {
    var value = 0
    var other = 0
}

// The ways an app holds a model.
struct Plain: View {
    let counter: Counter
    var body: some View {
        let _ = Seen.body("no state", counter.value)
        Text("No state: \(counter.value)")
    }
}
struct WithState: View {
    let counter: Counter
    @State private var pressed = false
    var body: some View {
        let _ = Seen.body("own state", counter.value)
        Text("Own state: \(counter.value)").opacity(pressed ? 0.5 : 1).onTapGesture { pressed.toggle() }
    }
}
struct FromEnvironment: View {
    @Environment(Counter.self) private var counter
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let _ = Seen.body("environment", counter.value)
        Text("Environment: \(counter.value)").foregroundStyle(scheme == .dark ? .white : .black)
    }
}
struct Bound: View {
    @Bindable var counter: Counter
    var body: some View {
        let _ = Seen.body("bindable", counter.value)
        Stepper("Bindable: \(counter.value)", value: $counter.value).fixedSize()
    }
}

// Functions that EncoreGaps16 provides. The parts of a screen only have to show.
struct Empty: View {
    let title = "Nothing here"
    var body: some View {
        VStack {
            HStack {
                ContentUnavailableView("Nothing here", systemImage: "tray", description: Text("With a text"))
                ContentUnavailableView(title, systemImage: "star")
                ContentUnavailableView.search
            }
            Parts(Text("Three"), Image(systemName: "shippingbox"), Text("parts"))
            Text("Lift and translation").hoverEffect(.lift).translationTask(nil as TranslationSession.Configuration?) { _ in }
        }.font(.caption)
    }
}
@MainActor private func checkFunctions() {
    let shapes: [UIShape] = [.rect, .capsule, .circle, .rect(cornerRadius: 8), .fixedRect(CGRect(x: 1, y: 2, width: 3, height: 4), cornerRadius: 5),
                             .path(UIBezierPath()), .capsule.inset(by: 2), .capsule.inset(by: UIEdgeInsets(top: 3, left: -8, bottom: 3, right: -8))]
    let button = UIButton(type: .system)
    for shape in shapes { button.hoverStyle = UIHoverStyle(effect: .lift, shape: shape) }
    let made = shapes.map { shape -> String in
        let object = unsafeBitCast(shape, to: NSObject.self)            // what EncoreApps16 keeps in it
        return ["kind", "cornerRadius", "inset"].map { "\(object.value(forKey: $0) ?? "-")" }.joined(separator: "/")
    }.joined(separator: " ")
    report((made == "0/0/0 1/0/0 2/0/0 0/8/0 0/5/0 3/0/0 1/0/2 1/0/3" ? "ok  " : "FAIL") + " shapes: " + made)
}

struct Screen: View {
    @State private var counter = Counter()
    @State private var plain = 0
    @State private var picker = false
    @State private var page: Page?

    var body: some View {
        ZStack { if let page { page.view } else { first } }.task { await check() }
    }
    @ViewBuilder private var first: some View {
        let _ = Seen.body("owner", counter.value)
        ContentUnavailableView {
            Label("Encore Check", systemImage: "checkmark.seal")
        } description: {
            Text("Made for iOS 18, running on iOS \(UIDevice.current.systemVersion). Count: \(counter.value), plain: \(plain)")
            Plain(counter: counter); WithState(counter: counter); FromEnvironment(); Bound(counter: counter)
        } actions: {
            Button("Add one") { counter.value += 1 }.buttonStyle(.borderedProminent)
            Empty()
            Pickers(open: $picker)
        }
        .environment(counter)
        .sensoryFeedback(.success, trigger: counter.value)
        .onChange(of: counter.value, initial: true) { old, new in report("onChange \(old) -> \(new)") }
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    private func verdict(_ step: String) {
        for view in Seen.shown.keys.sorted() { report("\(Seen.shown[view] == counter.value ? "ok  " : "FAIL") \(step), \(view): shows \(Seen.shown[view]!) of \(counter.value), \(Seen.runs[view]!) runs") }
    }

    private func check() async {
        watch()
        let images = (0..<_dyld_image_count()).compactMap { _dyld_get_image_name($0).map { URL(filePath: String(cString: $0)).lastPathComponent } }
        report("screen shown on iOS \(UIDevice.current.systemVersion), libraries: \(images.filter { $0.hasPrefix("Encore") || $0.contains("ellekit") }.joined(separator: ", "))")
        if Steps.begin("shapes") { checkFunctions() }
        if Steps.begin("packs") { checkPackNames(report) }
        if Steps.begin("methods") { checkMethods(report) }
        await AddedCheck(report: report).all()
        await AddedCheck(report: report).services()
        if Steps.begin("changes") { await changes() }
        if Steps.begin("the photo picker") {
            picker = true; await pause(1.5)
            let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
            report((window?.rootViewController?.presentedViewController == nil ? "FAIL" : "ok  ") + " the photo picker opens")
            picker = false; await pause(1)
        }
        if Steps.begin("sign-in") {
            report("a sign-in that ends at an address of the app: " + (await SignIn().run(host: "example.com", seconds: 8)))
            report("a sign-in that ends at an address of others: " + (await SignIn().run(host: "www.iana.org", seconds: 4)))
        }
        await showPages()
        report("finished")
    }
    private func changes() async {
        await pause(0.5); plain += 1; await pause(0.5); verdict("a plain change")
        counter.value += 1; await pause(0.5); verdict("one change")
        for _ in 1...20 { counter.value += 1; await pause(0.02) }
        await pause(0.5); verdict("20 quick changes")
        for _ in 1...50 { counter.other += 1 }
        await pause(0.5); verdict("a value nobody shows")
        await Task.detached { [counter] in counter.value += 1 }.value
        await pause(0.5); verdict("a change off the main thread")
        await pause(1.5); verdict("at rest")
        takePicture("screen")
    }
    private func showPages() async {
        for next in Page.allCases where Steps.begin("page \(next.rawValue)") {
            (page, Page.seen) = (next, [:])
            await pause(next == .rows ? 6.5 : next == .controls ? 2 : next == .movement || next == .scrolling || next == .keyframes ? 1.6 : 1)
            for _ in 0..<60 where (next == .touch || next == .keyboard) && Page.seen["done"] == nil { await pause(0.5) }
            takePicture("page-" + next.rawValue)
            let seen = Page.seen.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.formatted(.number.precision(.fractionLength(0...2))))" }
            if !seen.isEmpty { report("     seen: " + seen.joined(separator: ", ")) }
        }
        page = nil; await pause(0.3)
    }
}

@main struct EncoreCheck: App {
    init() { report("started") }
    var body: some Scene { WindowGroup { Screen() } }
}
