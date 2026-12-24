// Screens with the SwiftUI parts, charts, maps and symbols in gaps/. Each is shown for a moment, and a picture is taken of it.
import AppIntents
import Charts
import MapKit
import AVKit
import SwiftUI
import TipKit
import UIKit.UIGestureRecognizerSubclass

enum Page: String, CaseIterable {
    case text, scrolling, rows, bars, tabs, sections, lists, symbols, movement, keyframes, gestures, touch, keyboard, effects, controls, charts, map, tips

    nonisolated(unsafe) static var seen: [String: Double] = [:]     // what the page notices
    static func see(_ what: String, _ value: Double) { seen[what] = value }

    @MainActor @ViewBuilder var view: some View {
        switch self {
        case .text: TextPage()
        case .scrolling: ScrollPage()
        case .rows: RowsPage()
        case .bars: BarsPage()
        case .tabs: TabsPage()
        case .sections: SectionsPage()
        case .lists: ListsPage()
        case .symbols: SymbolsPage()
        case .movement: MovementPage()
        case .keyframes: KeyframesPage()
        case .gestures: GesturesPage()
        case .touch: TouchPage()
        case .keyboard: KeyboardPage()
        case .effects: EffectsPage()
        case .controls: ControlsPage()
        case .charts: ChartsPage()
        case .map: MapPage()
        case .tips: TipsPage()
        }
    }
}

@MainActor private func rest(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
/// The views of a kind on the screen.
@MainActor private func all<V: UIView>(_ type: V.Type) -> [V] {
    func find(in view: UIView) -> [V] { (view as? V).map { [$0] } ?? view.subviews.flatMap(find) }
    return UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first.map(find) ?? []
}
/// The first view of a kind on the screen.
@MainActor private func shown<V: UIView>(_ type: V.Type) -> V? {
    func find(in view: UIView) -> V? {
        if let own = view as? V { return own }
        for next in view.subviews { if let own = find(in: next) { return own } }
        return nil
    }
    return UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first.flatMap(find)
}

struct Plainly: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout { for run in line { context.draw(run) } }
    }
}
struct TextPage: View {
    @State private var text = "Some text to choose from"
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool
    var body: some View {
        VStack(spacing: 12) {
            Text(.currentDate, format: Date.FormatStyle(date: .omitted, time: .standard))
            Text(.durationOffset(to: Date(timeIntervalSinceNow: 75)), format: .time(pattern: .minuteSecond))
            Text("Drawn by a renderer").textRenderer(Plainly())
            Text("Language").typesettingLanguage(.explicit(Locale.Language(identifier: "th")))
            Text("42").contentTransition(.numericText(value: 42))
            TextField("Selected", text: $text, selection: $selection).focused($focused).textFieldStyle(.roundedBorder)
            TextEditor(text: $text).textEditorStyle(.plain).frame(height: 80)
            Text("Hint").accessibilityHint(Text("A hint"), isEnabled: true).accessibilityLabel(Text("Label"), isEnabled: true)
        }
        .padding()
        .onChange(of: selection) { _, new in if case .selection(let range)? = new?.indices { Page.seen["selection"] = Double(text.distance(from: text.startIndex, to: range.lowerBound)) } }
        .task {
            selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: 4))
            focused = true; await rest(0.5); focused = false
        }
    }
}

struct ScrollPage: View {
    @State private var position = ScrollPosition(idType: Int.self)
    var body: some View {
        ScrollView {
            LazyVStack {
                ForEach(0..<60, id: \.self) { number in
                    Text("Row \(number)").frame(maxWidth: .infinity, minHeight: 40).background(.gray.opacity(0.2))
                        .scrollTransition { content, phase in content.opacity(phase.isIdentity ? 1 : 0.3).scaleEffect(phase.isIdentity ? 1 : 0.8) }
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: Double.self) { Double($0.contentOffset.y) } action: { _, new in Page.seen["scrolled"] = new }
        .onScrollPhaseChange { _, new in Page.seen["scrolling"] = new.isScrolling ? 1 : 0 }
        .contentMargins(.vertical, 8).scrollClipDisabled()
        .task {
            await rest(0.3); position.scrollTo(y: 300); await rest(0.3); Page.seen["scrolled to 300"] = Page.seen["scrolled"]
            position.scrollTo(id: 40, anchor: .top); await rest(0.4); Page.seen["scrolled to row 40"] = Page.seen["scrolled"]
        }
    }
}

/// An app's own rule for where a scroll view stops.
struct ToHundred: ScrollTargetBehavior {
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        Page.seen["own rule asked"] = (Page.seen["own rule asked"] ?? 0) + 1
        Page.seen["speed it is told"] = Double(context.velocity.dy)
        target.rect.origin.y = (target.rect.minY / 100).rounded() * 100
    }
}

@_silgen_name("fingerAt") @MainActor private func fingerAt(_ window: UIWindow, _ x: Double, _ y: Double, _ phase: Int) -> Bool
/// A finger that moves over the middle of a view, and rests before it leaves or not.
@MainActor private func drag(_ view: UIView, by way: CGSize, seconds: Double, rests: Bool) async {
    guard let window = view.window else { return }
    let start = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil), steps = max(Int(seconds * 60), 3)
    guard fingerAt(window, start.x, start.y, 0) else { Page.seen["touches cannot be made"] = 1; return }
    var place = start
    for step in 1...steps {
        await rest(1 / 60)
        let part = CGFloat(step) / CGFloat(steps)
        place = CGPoint(x: start.x + way.width * part, y: start.y + way.height * part)
        _ = fingerAt(window, place.x, place.y, 1)
    }
    if rests { for _ in 1...10 { await rest(0.02); _ = fingerAt(window, place.x, place.y, 1) } }
    _ = fingerAt(window, place.x, place.y, 3)
}

struct RowsPage: View {
    @State private var first: Int?
    @State private var position = ScrollPosition(idType: String.self)
    private let letters = (0..<12).map { String(UnicodeScalar(UInt8(97 + $0))) }

    private var thousand: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(0..<1000, id: \.self) { number in
                    Text("Row \(number)").frame(maxWidth: .infinity).frame(height: 50).border(.gray)
                        .onAppear { Page.seen["rows built"] = (Page.seen["rows built"] ?? 0) + 1 }
                }
            }
            .scrollTargetLayout()
        }
        .frame(height: 250).scrollTargetBehavior(.viewAligned).scrollPosition(id: $first, anchor: .top)
        .onScrollTargetVisibilityChange(idType: Int.self) { ids in
            (Page.seen["rows in sight"], Page.seen["first in sight"]) = (Double(ids.count), Double(ids.first ?? -1))
        }
    }
    private var alphabet: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("Title").frame(height: 30)
                ForEach(letters, id: \.self) { letter in
                    Text(letter).frame(maxWidth: .infinity).frame(height: 70).background(.yellow)
                        .scrollTransition(.interactive(timingCurve: .linear)) { content, phase in
                            content.opacity(phase.isIdentity ? 1 : 0.2).scaleEffect(phase.isIdentity ? 1 : 0.2)
                        }
                }
            }
            .scrollTargetLayout()
        }
        .frame(height: 200).border(.blue).scrollTargetBehavior(ToHundred()).scrollPosition($position)
    }
    private var pages: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) { ForEach(0..<5) { Color(hue: Double($0) / 5, saturation: 0.5, brightness: 1).containerRelativeFrame(.horizontal) } }.scrollTargetLayout()
        }
        .frame(height: 100).scrollTargetBehavior(.paging)
    }

    var body: some View {
        VStack(spacing: 8) { thousand; alphabet; pages }
        .onChange(of: first) { _, new in Page.seen["row it is told"] = Double(new ?? -1) }
        .task {
            await rest(0.5)
            let views = all(UIScrollView.self).sorted { $0.convert(CGPoint.zero, to: nil).y < $1.convert(CGPoint.zero, to: nil).y }
            Page.seen["scroll views"] = Double(views.count)
            guard views.count == 3 else { return }
            Page.seen["built at first"] = Page.seen["rows built"]
            Page.seen["pages"] = views[2].isPagingEnabled ? 1 : 0
            first = 500
            await rest(0.6); Page.seen["row 500 is at"] = Double(views[0].contentOffset.y)
            await drag(views[0], by: CGSize(width: 0, height: -115), seconds: 0.3, rests: true)
            await rest(0.7); Page.seen["a drag by 115 ends at"] = Double(views[0].contentOffset.y)
            await drag(views[1], by: CGSize(width: 0, height: -125), seconds: 0.3, rests: true)
            await rest(0.7); Page.seen["own rule ends at"] = Double(views[1].contentOffset.y)
            Page.seen["moved by the user"] = position.isPositionedByUser ? 1 : 0
            Page.seen["letter it is told"] = position.viewID(type: String.self).flatMap { letters.firstIndex(of: $0) }.map { Double($0) } ?? -1
            await drag(views[2], by: CGSize(width: -150, height: 0), seconds: 0.15, rests: false)
            await rest(0.6); Page.seen["pages turned"] = Double(views[2].contentOffset.x / max(views[2].bounds.width, 1))
            Page.seen["came to the end"] = 1
        }
    }
}

struct BarsPage: View {
    @State private var search = ""
    var body: some View {
        NavigationStack {
            List { Text("The bar above has no title") }
                .navigationTitle("Not to be seen").toolbarTitleDisplayMode(.inline).toolbar(removing: .title)
                .toolbar { Button("Edit") {} }
                .searchable(text: $search).searchPresentationToolbarBehavior(.avoidHidingContent)
        }
        .task {
            await rest(0.5)
            guard let bar = shown(UINavigationBar.self), let item = bar.topItem else { Page.seen["no bar"] = 1; return }
            func titles(_ view: UIView) -> Int { ((view as? UILabel)?.text == "Not to be seen" && view.alpha > 0 && !view.isHidden ? 1 : 0) + view.subviews.map(titles).reduce(0, +) }
            Page.seen["titles"] = Double(titles(bar))
            Page.seen["named"] = item.title == "Not to be seen" ? 1 : 0
            Page.seen["search hides the bar"] = item.searchController.map { $0.hidesNavigationBarDuringPresentation ? 1 : 0 } ?? -1
        }
    }
}

struct TabsPage: View {
    @State private var chosen = 1
    var body: some View {
        TabView(selection: $chosen) {
            Tab("One", systemImage: "1.circle", value: 1) { Text("First tab") }
            Tab("Two", systemImage: "2.circle", value: 2) { Text("Second tab") }
            Tab("Find", systemImage: "magnifyingglass", value: 3, role: .search) { Text("Third tab") }
        }
        .tabViewStyle(.tabBarOnly)
        .task { await rest(0.4); chosen = 2; await rest(0.3); Page.seen["tabs"] = Double(bar()?.items?.count ?? 0); Page.seen["tab"] = Double(bar().flatMap { bar in bar.items?.firstIndex { $0 === bar.selectedItem } } ?? -1) }
    }
    private func bar() -> UITabBar? {
        func find(_ view: UIView) -> UITabBar? { (view as? UITabBar) ?? view.subviews.lazy.compactMap(find).first }
        return UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first.flatMap(find)
    }
}

struct Rows: View {
    var body: some View {
        Section("First") { Text("a"); Text("b") }
        Section { Text("c") } header: { Text("Second") } footer: { Text("the end") }
    }
}
struct SectionsPage: View {
    var body: some View {
        Group(sections: Rows()) { sections in
            let _ = Page.see("sections", Double(sections.count))
            let _ = Page.see("their parts", Double(sections.reduce(0) { $0 + $1.content.count }))
            VStack {
                ForEach(sections) { section in
                    VStack {
                        section.header.font(.headline)
                        HStack { ForEach(section.content) { part in part.padding().border(.gray) } }
                        section.footer.font(.footnote)
                    }
                    .padding().border(.blue)
                }
            }
        }
    }
}

/// A section as apps have it that were built with Xcode 26: they put its four values together by themselves.
private struct Values<Parent, Content, Footer> { let header: Parent, content: Content, footer: Footer, isExpanded: Binding<Bool>? }
private func built<P, C, F>(_ header: P, _ content: C, _ footer: F, open: Binding<Bool>? = nil) -> Section<P, C, F> {
    unsafeBitCast(Values(header: header, content: content, footer: footer, isExpanded: open), to: Section<P, C, F>.self)
}
private struct Line: Identifiable { let id: Int }
struct ListsPage: View {
    private func pair(_ name: String) -> some View {
        List { Section { Text(name) }; Section { Text("2") } }.scrollDisabled(true)
    }
    private func headed(_ name: String) -> some View {
        List { Section("1") { Text(name) }; Section("2") { Text(name) } }.listStyle(.plain).scrollDisabled(true)
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                pair("usual").listStyle(.insetGrouped)
                pair("compact").listStyle(.insetGrouped).listSectionSpacing(.compact)
                pair("4 points").listStyle(.insetGrouped).listSectionSpacing(4)
            }
            HStack(spacing: 0) { headed("plain"); headed("plain, 40 points").listSectionSpacing(40) }
            List {
                built(Text("Header"), Text("in a section built here").onAppear { Page.see("rows of built sections", 1) }, Text("Footer"))
                built(EmptyView(), Text("closed").onAppear { Page.see("rows of closed sections", 1) }, EmptyView(), open: .constant(false))
                Section("Opened", isExpanded: .constant(true)) { Text("open").onAppear { Page.see("rows of open sections", 1) } }
                Section { Text("close to it") }.listSectionSpacing(.compact)
            }
            .frame(height: 380)
            Table(of: Line.self) { TableColumn("Line") { Text("line \($0.id)") } } rows: {
                Section("Lines") { TableRow(Line(id: 1)); TableRow(Line(id: 2)) }
            }
            .frame(height: 120)
        }
        .task {
            await rest(0.5)
            for (list, name) in zip(all(UICollectionView.self), ["usual", "compact", "4 points", "plain", "plain, 40 points"]) {
                let rows = list.visibleCells.map { $0.convert($0.bounds, to: nil) }.sorted { $0.minY < $1.minY }
                if rows.count > 1 { Page.see("space, \(name)", rows[1].minY - rows[0].maxY) }
            }
        }
    }
}

struct SymbolsPage: View {
    /// iOS 16 stops at a picture that says it has less than one dot per point.
    private let small = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { UIColor.orange.setFill(); $0.fill($0.format.bounds) }.cgImage
    @State private var on = false
    @State private var count = 0
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "bell").symbolEffect(.bounce, value: count)
            Image(systemName: "heart").symbolEffect(.pulse)
            Image(systemName: "wifi").symbolEffect(.variableColor.iterative, options: .repeating, isActive: on)
            Image(systemName: on ? "play" : "pause").contentTransition(.symbolEffect(.replace))
            Image(systemName: "star").symbolEffect(.scale.up, isActive: on)
            if on { Image(systemName: "moon").transition(.symbolEffect(.appear)) }
            if let small { Image(uiImage: UIImage(cgImage: small, scale: 0.5, orientation: .up)).resizable().frame(width: 30, height: 30) }
        }
        .font(.largeTitle).onCameraCaptureEvent(isEnabled: false) { _ in }
        .task { await rest(0.2); withAnimation { on = true }; count += 1; await rest(0.2); inUIKit() }
    }
    private func inUIKit() {
        let view = UIImageView(image: UIImage(systemName: "bell"))
        view.addSymbolEffect(.bounce)
        view.addSymbolEffect(.pulse, options: .repeating)
        view.setSymbolImage(UIImage(systemName: "star")!, contentTransition: .replace)
        view.removeAllSymbolEffects()
        Page.seen["symbols"] = 1
    }
}

struct Halfway: CustomAnimation {
    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? { time < 0.3 ? value.scaled(by: time / 0.3) : nil }
}
struct Aside: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        let _ = Page.see("transition \(phase)", 1)
        content.offset(x: phase.isIdentity ? 0 : 40)
    }
}
struct MovementPage: View {
    @State private var on = false
    var body: some View {
        VStack(spacing: 20) {
            if on {
                Text("Blurred in").transition(.blurReplace)
                Text("Moved in").transition(Aside())
                Text("Both").transition(AsymmetricTransition(insertion: MoveTransition(edge: .leading), removal: PushTransition(edge: .top)).combined(with: ScaleTransition(0.5)).animation(.easeIn))
            }
            Text("Own animation").offset(x: on ? 20 : 0).animation(Animation(Halfway()), value: on)
            Text("Animated here only").animation(.spring(duration: 0.3, bounce: 0.2)) { $0.scaleEffect(on ? 1.2 : 1) }
            Text("Spring").offset(x: on ? 30 : 0).animation(.snappy(extraBounce: 0.1), value: on)
        }
        .task {
            await rest(0.2)
            let start = Date()
            withAnimation(.smooth) { on = true } completion: { Page.seen["smooth took"] = Date().timeIntervalSince(start) }
            withAnimation(.linear(duration: 0.2).delay(0.1).speed(2)) {} completion: { Page.seen["linear took"] = Date().timeIntervalSince(start) }
            UIView.animate(.spring(duration: 0.2)) {} completion: { Page.seen["completion in UIKit"] = 1 }
            await rest(0.8); withAnimation { on = false }
        }
    }
}

struct KeyframesPage: View {
    @State private var on = false
    var body: some View {
        VStack(spacing: 20) {
            Text("Keyframes").keyframeAnimator(initialValue: 0.0, trigger: on) { view, value in
                let _ = Page.see("keyframes ended at", value)
                view.offset(x: value)
            } keyframes: { _ in
                KeyframeTrack { LinearKeyframe(30, duration: 0.2); SpringKeyframe(10, duration: 0.3) }
            }
            KeyframeAnimator(initialValue: 0.0, repeating: true) { value in
                let _ = Page.see("furthest", max(value, Page.seen["furthest"] ?? 0))
                Text("Again and again").offset(y: value)
            } keyframes: { _ in
                KeyframeTrack { CubicKeyframe(8, duration: 0.3); CubicKeyframe(0, duration: 0.3) }
            }
            Text("Phases").phaseAnimator([0.2, 1]) { view, phase in view.opacity(phase) }
            Text("Phases once").phaseAnimator([1, 2, 3], trigger: on) { view, phase in
                let _ = Page.see("highest phase", max(Double(phase), Page.seen["highest phase"] ?? 0))
                let _ = Page.see("last phase", Double(phase))
                view.scaleEffect(1 + Double(phase) / 10)
            } animation: { _ in .linear(duration: 0.1) }
        }
        .task { await rest(0.2); on = true }
    }
}

/// UIKit's recognizer on a SwiftUI view.
struct Touches: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let recognizer = UITapGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }
    func updateUIGestureRecognizer(_ recognizer: UITapGestureRecognizer, context: Context) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let zero = context.converter.convert(globalPoint: .zero, to: .local)
            Page.seen["gesture in a view"] = recognizer.view == nil ? 0 : 1
            Page.seen["gesture asks the app"] = recognizer.delegate?.gestureRecognizer?(recognizer, shouldRecognizeSimultaneouslyWith: recognizer) == true ? 1 : 0
            Page.seen["gesture's place"] = -zero.y
        }
    }
    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context: Context) {
        let place = context.converter.localLocation
        (Page.seen["touched x"], Page.seen["touched y"]) = (place.x, place.y)
    }
}
/// Writes only what it has to.
struct Silent: UIGestureRecognizerRepresentable {
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer { UILongPressGestureRecognizer() }
}
struct GesturesPage: View {
    var body: some View {
        NavigationStack {
            VStack {
                Text("Touch me").frame(width: 200, height: 100).background(.yellow).gesture(Touches())
                Text("Hold me").gesture(Silent())
                ScrollView { Rectangle().fill(.blue).frame(width: 40, height: 40).offset(x: -30) }.frame(width: 120, height: 60).border(.red).scrollClipDisabled()
            }
            .navigationTitle("Not to be seen").toolbarVisibility(.hidden, for: .navigationBar)
        }
        .task {
            await rest(0.5)
            if let scroll = shown(UIScrollView.self) { Page.seen["clips"] = scroll.clipsToBounds ? 1 : 0 }
            if let bar = shown(UINavigationBar.self) { Page.seen["bar"] = bar.isHidden || bar.frame.maxY <= 0 || bar.alpha == 0 ? 0 : 1 } else { Page.seen["bar"] = 0 }
        }
    }
}

/// Notices when a finger has left the screen, and does nothing else.
private final class Watcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var left = 0
    init() {
        super.init(target: nil, action: nil)
        (cancelsTouchesInView, delaysTouchesBegan, delaysTouchesEnded, delegate) = (false, false, false, self)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { left += 1; state = .failed }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { left += 1; state = .failed }
    func gestureRecognizer(_ one: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
private struct Behind: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { let view = UIView(); view.backgroundColor = .systemGray5; return view }
    func updateUIView(_ view: UIView, context: Context) {}
}
/// Leaves the touches to what lies under it, apart from those on its left if it keeps them.
private struct Before: UIViewRepresentable {
    final class Content: UIView {
        var keeps = false
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { keeps && point.x < bounds.midX ? super.hitTest(point, with: event) : nil }
    }
    let keeps: Bool
    func makeUIView(context: Context) -> Content { let view = Content(); view.keeps = keeps; return view }
    func updateUIView(_ view: Content, context: Context) {}
}
private struct Pressed: ButtonStyle {
    let name: String
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.3 : 1).onChange(of: configuration.isPressed) { _, new in TouchPage.pressed[name] = new }
    }
}
/// Fingers as the system reports them: the page writes down where it wants one, and a program on the phone (tap) does it.
struct TouchPage: View {
    @MainActor static var pressed: [String: Bool] = [:]
    @MainActor static var appeared = 0
    @State private var counts: [String: Int] = [:]
    @State private var holds = true
    private func count(_ what: String) { counts[what, default: 0] += 1 }

    private func plus(_ name: String) -> some View {
        Button { count(name) } label: { Image(systemName: "plus").frame(width: 36, height: 36).background(.yellow) }
            .buttonStyle(Pressed(name: name))
            .highPriorityGesture(LongPressGesture(minimumDuration: 0.3).onEnded { _ in count(name + " held") })
    }
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.white
            // A plain button, and one with a long press before it.
            Button { count("plain") } label: { Text("Plain").frame(width: 100, height: 50).background(.green) }.offset(x: 40, y: 200)
            Button { count("both") } label: { Text("Both").frame(width: 100, height: 50).background(.green) }
                .buttonStyle(Pressed(name: "both"))
                .highPriorityGesture(LongPressGesture(minimumDuration: 0.3).onEnded { _ in count("both held") })
                .offset(x: 200, y: 200)
            // One that a drag comes before: a button gives up as soon as the drag begins.
            Button { count("dragged button") } label: { Text("Drag").frame(width: 100, height: 50).background(.green) }
                .highPriorityGesture(DragGesture(minimumDistance: 10).onEnded { _ in count("drag") })
                .offset(x: 40, y: 280)
            // One with the long press in its label, and one whose long press comes and goes: that must not make another button of it.
            Button { count("label") } label: {
                Text("Label").frame(width: 100, height: 50).background(.green).gesture(LongPressGesture(minimumDuration: 0.3).onEnded { _ in count("label held") })
            }
            .offset(x: 200, y: 280)
            Button { count("changing"); holds.toggle() } label: { Text("Changing").frame(width: 100, height: 50).background(.green).onAppear { Self.appeared += 1 } }
                .highPriorityGesture(holds ? LongPressGesture(minimumDuration: 0.3).onEnded { _ in count("changing held") } : nil)
                .offset(x: 40, y: 460)
            // A small one close to a strip with gestures of its own and before a view of UIKit, as in the box where a message is written.
            Behind().frame(width: 398, height: 56).offset(x: 16, y: 391)
            Color.orange.frame(width: 398, height: 36).contentShape(Rectangle()).gesture(DragGesture().onEnded { _ in count("strip") }).onTapGesture { count("strip") }
                .offset(x: 16, y: 355)
            plus("small").contentShape(RoundedRectangle(cornerRadius: 12).inset(by: -4)).offset(x: 26, y: 401)
            // Buttons behind a view of UIKit that leaves them all touches, or those on its right.
            Button { count("behind") } label: { Text("Behind").frame(width: 100, height: 50).background(.green) }
                .overlay { Before(keeps: false).onTapGesture { count("before") } }.offset(x: 40, y: 580)
            Button { count("half") } label: { Text("Half").frame(width: 100, height: 50).background(.green) }
                .overlay { Before(keeps: true).onTapGesture { count("left half") } }.offset(x: 200, y: 580)
            // A cross without anything around it that takes touches.
            Button { count("cross") } label: { Image(systemName: "xmark").frame(width: 16, height: 16).background(.red) }.buttonStyle(.plain).offset(x: 300, y: 520)
        }
        .ignoresSafeArea()
        .task {
            let watcher = Watcher(), file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("touch.txt")
            guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
            window.addGestureRecognizer(watcher)
            defer { window.removeGestureRecognizer(watcher); try? FileManager.default.removeItem(at: file); Page.see("done", 1) }
            await rest(0.5)
            let wanted: [(String, Double, Double, Int, Double)] = [
                ("plain button", 90, 225, 90, 24), ("button with a long press, tapped", 250, 225, 90, 24), ("the same, held", 250, 225, 700, 24),
                ("the same, tapped again", 250, 225, 90, 24), ("button with a drag, tapped", 90, 305, 90, 24),
                ("button with a long press in its label, tapped", 250, 305, 90, 24), ("the same, held", 250, 305, 700, 24),
                ("long press that comes and goes, tapped while there", 90, 485, 90, 24), ("the same, tapped while gone", 90, 485, 90, 24), ("the same, held", 90, 485, 700, 24),
                ("small button, centre", 44, 419, 90, 24), ("4 below its upper edge", 44, 405, 90, 24), ("1 below its upper edge", 44, 399, 90, 24),
                ("3 from its left edge", 25, 419, 90, 24), ("centre, large finger", 44, 419, 90, 40), ("8 below its upper edge, large finger", 44, 405, 90, 40),
                ("the strip, 4 above its lower edge", 44, 387, 90, 24), ("beside the small button", 100, 419, 90, 24),
                ("button behind a view that takes no touches", 90, 605, 90, 24), ("behind one that takes those on its left, touched on the right", 275, 605, 90, 24),
                ("the same, on the left", 225, 605, 90, 24),
                ("cross, centre", 308, 528, 90, 24), ("6 beside the cross", 322, 528, 90, 24), ("14 beside the cross", 330, 528, 90, 24),
            ]
            for (number, (name, x, y, milliseconds, size)) in wanted.enumerated() {
                let before = watcher.left
                counts = [:]
                try? "\(number + 1) \(x) \(y) \(milliseconds) \(size)\n".write(to: file, atomically: true, encoding: .utf8)
                for _ in 0..<60 where watcher.left == before { await rest(0.05) }
                guard watcher.left > before else { report("     nobody touches the screen: check_phone.sh and tap are missing"); return }
                await rest(0.4)
                let what = counts.isEmpty ? "nothing" : counts.sorted { $0.key < $1.key }.map { $0.value == 1 ? $0.key : "\($0.key) \($0.value) times" }.joined(separator: ", ")
                let still = Self.pressed.filter { $0.value }.keys.sorted()
                report("     \(name): \(what)" + (still.isEmpty ? "" : ", still pressed: " + still.joined(separator: ", ")))
            }
            report("     the button whose long press comes and goes appeared \(Self.appeared) times")
        }
    }
}

/// Two views as large as the window, each with a box on its guide for the keyboard; the one's guide leaves out the safe area. Between them a list
/// that takes the keyboard along.
private final class Boxes: UIView {
    let field = UITextField(), free = UIView(), usual = UIView(), list = UIScrollView()
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 430, height: 932))
        let views: [(UIView, UIColor, CGFloat)] = [(usual, .systemGray4, 220), (free, .systemOrange, 20)]
        for (view, color, x) in views {
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            if view === free { free.keyboardLayoutGuide.usesBottomSafeArea = false }
            addSubview(view)
            let box = UIView()
            box.backgroundColor = color
            box.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(box)
            NSLayoutConstraint.activate([box.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: x), box.widthAnchor.constraint(equalToConstant: 180),
                                         box.heightAnchor.constraint(equalToConstant: 50), box.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)])
        }
        list.frame = bounds
        list.contentSize = CGSize(width: 430, height: 3000)
        list.keyboardDismissMode = .interactive
        free.insertSubview(list, at: 0)
        field.frame = CGRect(x: 20, y: 80, width: 200, height: 40)
        field.borderStyle = .roundedRect
        field.autocorrectionType = .no
        addSubview(field)
    }
    required init?(coder: NSCoder) { return nil }
    /// How far above the window's lower edge the guides of both views end.
    var ends: [CGFloat] {
        layoutIfNeeded()
        return [free, usual].map { view in (window?.bounds.height ?? 0) - view.convert(CGPoint(x: 0, y: view.keyboardLayoutGuide.layoutFrame.minY), to: nil).y }
    }
}
private struct Boxed: UIViewRepresentable {
    func makeUIView(context: Context) -> Boxes { Boxes() }
    func updateUIView(_ view: Boxes, context: Context) {}
}
struct KeyboardPage: View {
    var body: some View {
        Boxed().ignoresSafeArea().task {
            defer { Page.see("done", 1) }
            await rest(0.5)
            guard let boxes = shown(Boxes.self), let window = boxes.window else { return }
            let safe = window.safeAreaInsets.bottom, file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("touch.txt")
            @MainActor func verdict(_ step: String, _ free: CGFloat, _ usual: CGFloat) {
                let ends = boxes.ends
                report((abs(ends[0] - free) < 1 && abs(ends[1] - usual) < 1 ? "ok  " : "FAIL") + " the keyboard's guide, \(step): \(ends), not \([free, usual])")
            }
            /// How far a finger takes the keyboard down that drags to 40 points above it and stays there for a moment.
            @MainActor func drag(_ number: Int, _ height: CGFloat) async -> CGFloat {
                try? "k\(number) 215 300 300 24 215 \(Double(window.bounds.height - height) - 40) 700\n".write(to: file, atomically: true, encoding: .utf8)
                var down: CGFloat = 0
                for _ in 0..<60 {
                    await rest(0.04)
                    if boxes.list.panGestureRecognizer.state == .changed { down = height - boxes.ends[0] }
                }
                try? FileManager.default.removeItem(at: file)
                return down
            }
            verdict("away", 0, safe)
            boxes.field.becomeFirstResponder(); await rest(1.2)
            let height = boxes.ends[1]
            report((height > 200 ? "ok  " : "FAIL") + " the keyboard is \(height) high")
            verdict("shown", height, height)
            let without = await drag(1, height); await rest(0.4)
            boxes.free.keyboardLayoutGuide.keyboardDismissPadding = 60
            let with = await drag(2, height); await rest(0.4)
            report((without == 0 && abs(with - 20) < 3 ? "ok  " : "FAIL") + " a finger that drags to 40 above the keyboard takes it down by \(without), with 60 more \(with)")
            if boxes.ends[0] < height {     // the finger that let go sent it away
                verdict("dragged away", 0, safe)
                boxes.field.becomeFirstResponder(); await rest(1)
            }
            verdict("shown again", height, height)
            boxes.field.resignFirstResponder(); await rest(0.8)
            verdict("away again", 0, safe)
            boxes.free.removeFromSuperview(); await rest(0.1); boxes.insertSubview(boxes.free, at: 1); await rest(0.1)
            verdict("in the window again", 0, safe)
            boxes.free.keyboardLayoutGuide.usesBottomSafeArea = true
            verdict("with the safe area", safe, safe)
            boxes.free.keyboardLayoutGuide.usesBottomSafeArea = false
            boxes.usual.keyboardLayoutGuide.usesBottomSafeArea = false
            verdict("both without", 0, 0)
        }
    }
}

struct EffectsPage: View {
    var body: some View {
        VStack(spacing: 20) {
            Text("Moved by its size").visualEffect { content, proxy in content.offset(x: proxy.size.width / 10).rotationEffect(.degrees(5)).blur(radius: 0.5) }
            Text("Shader").colorEffect(ShaderLibrary.nothing(.float(1)))
            MeshGradient(width: 2, height: 2, points: [[0, 0], [1, 0], [0, 1], [1, 1]], colors: [.red, .orange, .blue, .green]).frame(width: 120, height: 60)
            Path { $0.addRect(CGRect(x: 0, y: 0, width: 60, height: 30)) }.subtracting(Path(ellipseIn: CGRect(x: 15, y: 0, width: 30, height: 30))).fill(.fill).frame(width: 60, height: 30)
            Text("Like a link").foregroundStyle(.link)
            Rectangle().fill(.red).stroke(.black, lineWidth: 2).frame(width: 60, height: 20)
        }
    }
}

struct Switched: AppIntent {
    static let title: LocalizedStringResource = "Switched"
    func perform() async throws -> some IntentResult { Page.see("intent of a switch", 1); return .result() }
}
/// A button whose menu the page opens by itself.
private struct Opened: UIViewRepresentable {
    final class Content: UIButton {
        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
            super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
            Page.see("menu opened without a touch", 1)
        }
    }
    func makeUIView(context: Context) -> Content {
        let button = Content(type: .system)
        button.setTitle("Menu", for: .normal)
        button.menu = UIMenu(children: [UIAction(title: "One") { _ in }, UIAction(title: "Two") { _ in }])
        button.showsMenuAsPrimaryAction = true
        return button
    }
    func updateUIView(_ view: Content, context: Context) {}
}
struct ControlsPage: View {
    @State private var choice = 1
    @State private var importing = false
    @State private var sheet = false
    @Namespace private var space
    private var borders: some View {
        let shapes = [ButtonBorderShape.automatic, .capsule, .roundedRectangle(radius: 4), .circle]
        return ForEach(shapes.indices, id: \.self) { number in Button {} label: { Image(systemName: "plus") }.buttonBorderShape(shapes[number]) }
    }
    var body: some View {
        NavigationStack {
            List {
                Section("Rows") {
                    Picker(selection: $choice) { Text("One").tag(1); Text("Two").tag(2) } label: { Text("Choice") } currentValueLabel: { Text("Now \(choice)") }
                    NavigationLink("Zoom") { Text("There").navigationTransition(.zoom(sourceID: 1, in: space)) }.matchedTransitionSource(id: 1, in: space) { $0.background(.red) }
                    Menu("Palette") { ControlGroup { Button("A") {}; Button("B") {} }.controlGroupStyle(.palette) }
                }
                Section("Borders") {
                    HStack { borders }.buttonStyle(.bordered)
                    HStack { borders }.buttonStyle(.borderedProminent)
                    Rectangle().fill(.separator).frame(height: 2)
                }
                Section("More") {
                    Text("Turn me").gesture(RotateGesture().onChanged { _ in })
                    Toggle(isOn: false, intent: Switched()) { Text("Runs an intent") }.accessibilityAction(intent: Switched())
                    Opened()
                }
            }
            .listSectionSpacing(10)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") {} }
                if #available(iOS 18.4, *) { ToolbarItem(placement: .topBarLeading) { Text("Newer") } }
            }
            .toolbarTitleDisplayMode(.inlineLarge).navigationTitle("Controls")
            .fileImporter(isPresented: $importing, allowedContentTypes: [.text], allowsMultipleSelection: false) { _ in } onCancellation: {}
            .sheet(isPresented: $sheet) { Text("Sheet").presentationSizing(.form.fitted(horizontal: false, vertical: true)).presentationDetents([.medium]) }
        }
        .task {
            await rest(0.2)
            let control = shown(UISwitch.self)
            control?.setOn(true, animated: false); control?.sendActions(for: .valueChanged)
            let button = shown(Opened.Content.self)
            button?.performPrimaryAction(); await rest(0.4); button?.contextMenuInteraction?.dismissMenu(); await rest(0.4)
            sheet = true; await rest(0.6); sheet = false
        }
    }
}

struct ChartsPage: View {
    private struct Value: Identifiable { let id: Int; let amount: Double }
    private let values = [Value(id: 1, amount: 3), Value(id: 2, amount: 5), Value(id: 3, amount: 2)]
    var body: some View {
        VStack {
            Chart {
                ForEach(values) { LineMark(x: .value("x", $0.id), y: .value("y", $0.amount)) }
                RuleMark(y: .value("limit", 4)).annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) { Text("limit").font(.caption) }
                PointMark(x: .value("x", 2), y: .value("y", 5)).zIndex(1)
            }
            .chartXAxis { AxisMarks { _ in AxisGridLine(); AxisTick(); AxisValueLabel() } }
            .chartOverlay { proxy in
                GeometryReader { space in Color.clear.onAppear { Page.see("chart width", proxy.plotFrame.map { Double(space[$0].width) } ?? 0) } }
            }
            .chartGesture { proxy in SpatialTapGesture().onEnded { _ = proxy.value(atX: $0.location.x, as: Int.self) } }
            Chart(values) { SectorMark(angle: .value("y", $0.amount), innerRadius: .ratio(0.5), angularInset: 1).foregroundStyle(by: .value("x", "\($0.id)")) }.frame(height: 120)
        }
        .padding()
    }
}

struct MapPage: View {
    private static let tower = CLLocationCoordinate2D(latitude: 48.8584, longitude: 2.2945)
    private static let way = [tower, CLLocationCoordinate2D(latitude: 48.8530, longitude: 2.3030)]
    @State private var position = MapCameraPosition.region(MKCoordinateRegion(center: MapPage.tower, span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)))
    @State private var chosen: Int?
    var body: some View {
        Map(position: $position, selection: $chosen) {
            Marker("Tower", coordinate: Self.tower).annotationTitles(.hidden)
            Annotation("Bridge", coordinate: CLLocationCoordinate2D(latitude: 48.8597, longitude: 2.2925), anchor: .center) { Circle().fill(.blue).frame(width: 14, height: 14) }.tag(1)
            MapPolyline(MKPolyline(coordinates: Self.way, count: 2)).stroke(.green, style: StrokeStyle(lineWidth: 4))
            UserAnnotation { Circle().fill(.green).frame(width: 14, height: 14) }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll)).mapControlVisibility(.hidden)
        .onMapCameraChange { context in Page.seen["map"] = context.region.center.latitude }
    }
}

struct TipsPage: View {
    var body: some View {
        VStack { TipView(ExampleTip()).tipViewStyle(.miniTip); TipView(PlainTip()); Text("Nothing above").popoverTip(ExampleTip()) }
    }
}
