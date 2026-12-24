// The functions and types in gaps/: each is used here the way apps use it. What can be checked is reported; the rest has to be drawn
// without a crash (Pages.swift).
import AuthenticationServices
import CryptoKit
import JavaScriptCore
import LocalAuthentication
import PhotosUI
import SwiftUI
import TipKit

private struct Item { var value: Int; var name: String }
private struct Stored<Value: Codable>: Codable { var value: Value? }
private struct Broken: Error { let number: Int }

struct ExampleTip: Tip {
    @Parameter static var ready: Bool = false
    var title: Text { Text("A tip") }
    var message: Text? { Text("iOS 16 never shows it") }
    var actions: [Action] {
        Action(id: "more", title: "More")
        Action(id: "less", title: "Less")
    }
    var rules: [Rule] { #Rule(Self.$ready) { $0 == true } }
    var options: [any TipOption] {
        Tips.MaxDisplayCount(3)
        Tips.IgnoresDisplayFrequency(true)
    }
}

/// Types that write only what they have to: the protocols do the rest.
struct PlainTip: Tip { var title: Text { Text("Plain") } }
private struct PlainTransition: Transition { func body(content: Content, phase: TransitionPhase) -> some View { content } }
private struct PlainKey: TransactionKey { static var defaultValue: Int { 3 } }
private final class PlainExecutor: TaskExecutor { func enqueue(_ job: consuming ExecutorJob) {} }
private struct PlainAnimation: CustomAnimation {
    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        let merges = shouldMerge(previous: .default, value: value, time: time, context: &context)
        return velocity(value: value, time: time, context: context) == nil && !merges && time < 0.2 ? value.scaled(by: time / 0.2) : nil
    }
}

@_silgen_name("exceptionsWork") private func exceptionsWork() -> Int32

private func bytes(_ hexadecimal: String) -> Data {
    let digits = Array(hexadecimal)
    return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...($0 + 1)]), radix: 16)! })
}

/// An app's own kinds of keyframes.
private struct Up: KeyframeTrackContent {
    var body: some KeyframeTrackContent<Double> { LinearKeyframe(10, duration: 1); MoveKeyframe(4) }
}
private struct Way: Keyframes {
    var body: some Keyframes<CGPoint> {
        KeyframeTrack(\.x) { LinearKeyframe(6, duration: 2) }
        KeyframeTrack(\.y) { CubicKeyframe(3, duration: 1); CubicKeyframe(0, duration: 1) }
    }
}

struct AddedCheck {
    let report: (String) -> Void
    func check(_ what: String, _ good: Bool, _ seen: Any = "") { report((good ? "ok  " : "FAIL") + " \(what)" + ("\(seen)" == "" ? "" : ": \(seen)")) }
    @MainActor func step(_ name: String, _ run: () async throws -> Void) async {
        guard Steps.begin(name) else { return }
        do { try await run() } catch { report("FAIL \(name): \(error)") }
    }

    @MainActor func all() async {
        await step("picker") { picker() }
        await step("concurrency") { await concurrency() }
        await step("ranges") { try ranges() }
        await step("predicates") { try predicates() }
        await step("formats") { formats() }
        await step("line breaks") { lineBreaks() }
        await step("encryption") { try encryption() }
        await step("JavaScript") { javaScript() }
        await step("exceptions") { let wrong = exceptionsWork(); check("exceptions", wrong == 0, wrong) }
        await step("tips") { try await tips() }
        await step("animation values") { animationValues() }
        await step("keyframes") { keyframes() }
        await step("defaults") { defaults() }
        await step("authentication state") {
            let state = LAContext().domainState
            check("authentication state", state.companion.availableCompanionTypes.isEmpty && state.stateHash == state.biometry.stateHash)
        }
        await step("names of types") {
            let names = [_typeName(TipView<AnyTip>.self), _typeName(Predicate<Int>.self), _typeName(HPKE.Sender.self), _typeName(RangeSet<Int>.self), _typeName(ScrollPosition.self)]
            check("names of types", names == ["TipKit.TipView<TipKit.AnyTip>", "Foundation.Predicate<Pack{Swift.Int}>", "CryptoKit.HPKE.Sender", "Swift.RangeSet<Swift.Int>", "SwiftUI.ScrollPosition"], names)
            check("a type by its name", _typeByName("6TipKit6AnyTipV") == AnyTip.self)
        }
    }

    /// iOS 16's Foundation stops when a paragraph is looked for from a line break at the very start of a text.
    func lineBreaks() {
        for start in ["\nfirst\r\nsecond\n", "\r\nfirst", "\n"] {
            var text = AttributedString(start)
            text.uiKit.paragraphStyle = NSParagraphStyle()
            let first = text.startIndex..<text.characters.index(after: text.startIndex)
            text[first].setAttributes(AttributeContainer().link(URL(string: "https://example.com")!))
            text[first].uiKit.paragraphStyle = NSParagraphStyle()
            text.replaceSubrange(first, with: AttributedString("\n"))
            let part = AttributedString(text[text.startIndex..<text.characters.index(after: text.startIndex)])
            check("a line break at the start", part.characters.count == 1 && text.characters.count == start.count, text.runs.count)
        }
    }

    @MainActor func picker() {
        var settings = PHPickerConfiguration(photoLibrary: .shared())
        settings.selection = .continuousAndOrdered
        settings.mode = .compact
        settings.filter = .any(of: [.images, .not(.livePhotos)])
        settings.disabledCapabilities.insert(.search)
        settings.edgesWithoutContentMargins = .all
        settings.selectionLimit = 3
        let controller = PHPickerViewController(configuration: settings)
        var change = PHPickerConfiguration.Update()
        change.selectionLimit = 2
        controller.updatePicker(using: change)
        check("picker", controller.configuration.selectionLimit == 3 && settings.selection == .ordered && settings.disabledCapabilities.isEmpty)
    }

    func concurrency() async {
        let numbers = AsyncStream<Int> { stream in
            for number in 1...5 { stream.yield(number) }
            stream.finish()
        }
        var seen: [Int] = []
        for await number in numbers.dropFirst(2) { seen.append(number) }
        check("dropFirst", seen == [3, 4, 5], seen)
        // The error of a stream or a group has to arrive as it was thrown.
        seen = []
        do {
            for try await number in AsyncThrowingStream<Int, any Error> { $0.yield(1); $0.finish(throwing: Broken(number: 7)) } { seen.append(number) }
        } catch { seen.append((error as? Broken)?.number ?? -1) }
        check("a stream's error", seen == [1, 7], seen)
        seen = []
        do {
            try await withThrowingTaskGroup(of: Int.self) { group in
                group.addTask { 2 }
                group.addTask { try await Task.sleep(for: .milliseconds(100)); throw Broken(number: 8) }
                for try await number in group { seen.append(number) }
            }
        } catch { seen.append((error as? Broken)?.number ?? -1) }
        check("a group's error", seen == [2, 8], seen)
        let answer = await withTaskExecutorPreference(globalConcurrentExecutor) { 7 }
        check("executor preference", answer == 7)
    }

    func ranges() throws {
        var set = RangeSet<Int>()
        set.insert(contentsOf: 1..<4)
        set.insert(contentsOf: 6..<9)
        set.remove(contentsOf: 2..<3)
        check("set of ranges", Array(set.ranges) == [1..<2, 3..<4, 6..<9] && set.contains(7) && !set.contains(2), set)
        var letters = Array("abcdefghij")
        let vowels = letters.indices(where: { "aeiou".contains($0) })
        let chosen = String(letters[vowels])
        letters.removeSubranges(vowels)
        let moved = letters.moveSubranges(RangeSet(0..<2), to: 5)
        check("moved ranges", chosen == "aei" && String(letters) == "dfgbchj" && moved == 3..<5, "\(chosen) \(String(letters)) \(moved)")
        let data = try JSONEncoder().encode(Stored<Never>()), back = try JSONDecoder().decode(Stored<Never>.self, from: data)
        check("Never as data", String(decoding: data, as: UTF8.self) == "{}" && back.value == nil)
    }

    func predicates() throws {
        let limit = 3, items = [Item(value: 2, name: "two"), Item(value: 4, name: "four"), Item(value: 5, name: "five")]
        let large = #Predicate<Item> { $0.value >= limit && $0.name == "four" }
        let found = try items.filter { try large.evaluate($0) }.map(\.value)
        check("predicate", found == [4], found)
        let same = #Predicate<Int, Int> { $0 == $1 }
        let (yes, no) = (try same.evaluate(3, 3), try same.evaluate(3, 4))
        check("two inputs", yes && !no)
    }

    func formats() {
        let date = Date(timeIntervalSince1970: 0), first = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, second = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let style = Date.FormatStyle(date: .numeric, time: .omitted, locale: Locale(identifier: "en_US"), timeZone: .gmt)
        check("a styled date", String(style.attributedStyle.format(date).characters) == "1/1/1970", String(style.attributedStyle.format(date).characters))
        check("order of UUIDs", first < second && !(second < first))
        check("iOS 16's own way to write minus 75 seconds", true, Duration.seconds(-75).formatted(.time(pattern: .minuteSecond)))
        check("currency", 1234.formatted(.currency(code: "USD").notation(.compactName).locale(Locale(identifier: "en_US"))).contains("1"))
    }

    /// The first example of RFC 9180, A.2.1, and a round trip with each kind of key.
    func encryption() throws {
        let info = bytes("4f6465206f6e2061204772656369616e2055726e")
        let key = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: bytes("8057991eef8f1f1af18f4a9491d16a1ce333f695d4db8e38da75975c4478e0fb"))
        var recipient = try HPKE.Recipient(privateKey: key, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: info,
                                           encapsulatedKey: bytes("1afa08d3dec047a643885163f1180476fa7ddb54c6a8029ea33f95796bf2ac4a"))
        let text = try recipient.open(bytes("1c5250d8034ec2b784ba2cfd69dbdb8af406cfe3ff938e131f0def8c8b60b4db21993c62ce81883d2dd1b51a28"), authenticating: bytes("436f756e742d30"))
        check("encryption, RFC 9180", text == bytes("4265617574792069732074727574682c20747275746820626561757479"))
        func trip<Key: HPKEDiffieHellmanPrivateKey>(_ key: Key, _ suite: HPKE.Ciphersuite) throws -> Bool {
            var sender = try HPKE.Sender(recipientKey: key.publicKey, ciphersuite: suite, info: info)
            var recipient = try HPKE.Recipient(privateKey: key, ciphersuite: suite, info: info, encapsulatedKey: sender.encapsulatedKey)
            for message in ["one", "two"].map({ Data($0.utf8) }) {
                let sealed = try sender.seal(message, authenticating: info)
                if try recipient.open(sealed, authenticating: info) != message { return false }
            }
            return true
        }
        let trips = [try trip(P256.KeyAgreement.PrivateKey(), .P256_SHA256_AES_GCM_256), try trip(P384.KeyAgreement.PrivateKey(), .P384_SHA384_AES_GCM_256),
                     try trip(P521.KeyAgreement.PrivateKey(), .P521_SHA512_AES_GCM_256), try trip(Curve25519.KeyAgreement.PrivateKey(), .Curve25519_SHA256_ChachaPoly)]
        check("encryption, both ways", trips == [true, true, true, true], trips)
    }

    func javaScript() {
        let context = JSContext()!, raw = context.jsGlobalContextRef!, digits = JSStringCreateWithUTF8CString("-9007199254740993")!
        defer { JSStringRelease(digits) }
        let big = JSBigIntCreateWithString(raw, digits, nil), same = JSBigIntCreateWithInt64(raw, -9007199254740993, nil)
        let numbers = [JSValueToInt64(raw, big, nil), JSValueToInt64(raw, same, nil), Int64(JSValueCompareInt64(raw, big, 5, nil).rawValue), context.evaluateScript("2n ** 64n + 7n").toInt64()]
        check("big numbers", numbers == [-9007199254740993, -9007199254740993, 3, 7], numbers)
    }

    @MainActor func tips() async throws {
        try Tips.configure([.displayFrequency(.immediate), .datastoreLocation(.applicationDefault)])
        ExampleTip.ready = true
        let tip = ExampleTip()
        let names = tip.actions.map(\.id), counts = [tip.rules.count, tip.options.count]
        check("tip", names == ["more", "less"] && counts == [1, 2], "\(names) \(counts)")
        check("tip's state", tip.status == .pending && !tip.shouldDisplay && ExampleTip.ready, tip.status)
        tip.invalidate(reason: .actionPerformed)
        for await shown in tip.shouldDisplayUpdates { check("tip that is not shown", !shown); break }
    }

    /// What the protocols do by themselves.
    @MainActor func defaults() {
        func words(_ tip: some Tip) -> String { "\(tip.id) \(tip.message == nil) \(tip.image == nil) \(tip.actions.count) \(tip.rules.count) \(tip.options.count)" }
        func moves<T: Transition>(_ transition: T) -> Bool { T.properties.hasMotion }
        func equal<K: TransactionKey>(_ key: K.Type, _ first: K.Value, _ second: K.Value) -> Bool { K._valuesEqual(first, second) }
        func use(_ executor: some TaskExecutor) { _ = executor.asUnownedTaskExecutor() }
        check("a plain tip", words(PlainTip()) == "PlainTip true true 0 0 0", words(PlainTip()))
        check("a plain transition", moves(PlainTransition()))
        check("a plain key", equal(PlainKey.self, 1, 1) && !equal(PlainKey.self, 1, 2))
        check("a plain animation", Animation(PlainAnimation()) != .default, Animation(PlainAnimation()))
        use(PlainExecutor()); check("a plain executor", true)
    }

    func keyframes() {
        let line = KeyframeTimeline(initialValue: 0.0) { Up(); CubicKeyframe(0, duration: 1); for end in [2.0, 0.0] { LinearKeyframe(end, duration: 0.5) } }
        let seen = [0, 0.5, 1, 1.5, 2, 2.5, 9].map { line.value(time: $0) }
        check("keyframes", line.duration == 3 && zip(seen, [0, 5, 4, 2, 0, 2, 0]).allSatisfy { abs($0 - $1) < 1e-6 }, seen)
        let way = KeyframeTimeline(initialValue: CGPoint(x: 2, y: 0)) { Way() }, half = way.value(progress: 0.5)
        check("an app's own keyframes", way.duration == 2 && abs(half.x - 4) < 1e-6 && abs(half.y - 3) < 1e-6 && way.value(time: 5) == CGPoint(x: 6, y: 0), "\(half) \(way.value(time: 5))")
    }

    func animationValues() {
        let spring = Spring(duration: 0.5, bounce: 0.2), end = spring.value(target: 1.0, initialVelocity: 0, time: 5)
        let same = Spring(mass: 1, stiffness: spring.stiffness, damping: spring.damping).duration
        check("spring", abs(end - 1) < 0.001 && abs(same - 0.5) < 0.001, "\(end) \(same)")
        let animation = CASpringAnimation(perceptualDuration: 0.5, bounce: 0.2)
        let (length, bounce) = (animation.perceptualDuration, Double(animation.bounce))
        check("Core Animation's spring", abs(length - 0.5) < 0.001 && abs(bounce - 0.2) < 0.001, "\(length) \(bounce)")
    }
}

/// Web sign-ins that end at an https address: Safari's sheet has to return it, but only to an app that is associated with the address
/// (entitlements.plist).
@MainActor final class SignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private final class Result: @unchecked Sendable { var value: String? }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first!
    }
    func run(host: String, seconds: Double) async -> String {
        let result = Result(), start = URL(string: "https://\(host)/native/callback?code=7")!
        let session = ASWebAuthenticationSession(url: start, callback: .https(host: host, path: "/native/callback")) { url, error in
            result.value = url?.absoluteString ?? "error \((error as NSError?)?.code ?? 0)"
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = true        // or the user would be asked first
        guard session.start() else { return "not started" }
        for _ in 0..<Int(seconds * 10) where result.value == nil { try? await Task.sleep(for: .milliseconds(100)) }
        let seen = result.value ?? "nothing"
        session.cancel()
        return seen
    }
}

/// Opens the photo picker for a moment, as Grok and ChatGPT do.
struct Pickers: View {
    @Binding var open: Bool
    @State private var items: [PhotosPickerItem] = []
    var body: some View {
        PhotosPicker(selection: $items, maxSelectionCount: 3, selectionBehavior: .continuousAndOrdered, matching: .images, photoLibrary: .shared()) {
            Text("Photo picker")
        }
        .photosPicker(isPresented: $open, selection: $items, maxSelectionCount: 3, selectionBehavior: .continuous, matching: .any(of: [.images, .videos]),
                      preferredItemEncoding: .current, photoLibrary: .shared())
        .photosPickerStyle(.presentation).photosPickerDisabledCapabilities([.search]).photosPickerAccessoryVisibility(.hidden, edges: .bottom)
    }
}
