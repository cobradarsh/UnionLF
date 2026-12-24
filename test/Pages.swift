// Screens with the SwiftUI parts, charts, maps and symbols in gaps/. Each is shown for a moment; a small picture of each goes to
// Documents/pages.png.
import Charts
import MapKit
import AVKit
import SwiftUI
import TipKit

enum Page: String, CaseIterable {
    case text, scrolling, tabs, sections, symbols, movement, keyframes, effects, controls, charts, map, tips

    @MainActor static var seen: [String: Double] = [:]          // what the pages notice
    @MainActor static func see(_ what: String, _ value: Double) { seen[what] = value }

    @MainActor @ViewBuilder var view: some View {
        switch self {
        case .text: TextPage()
        case .scrolling: ScrollPage()
        case .tabs: TabsPage()
        case .sections: SectionsPage()
        case .symbols: SymbolsPage()
        case .movement: MovementPage()
        case .keyframes: KeyframesPage()
        case .effects: EffectsPage()
        case .controls: ControlsPage()
        case .charts: ChartsPage()
        case .map: MapPage()
        case .tips: TipsPage()
        }
    }
}

@MainActor private func rest(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

/// Puts small pictures of the window next to each other.
@MainActor final class ContactSheet {
    private var pictures: [UIImage] = []
    private let size = CGSize(width: 215, height: 466)
    func add() {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        pictures.append(UIGraphicsImageRenderer(size: size).image { _ in window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: false) })
        let form = UIGraphicsImageRendererFormat(); form.scale = 1
        let columns = 6, rows = (pictures.count + columns - 1) / columns
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: size.width * Double(columns), height: size.height * Double(rows)), format: form).pngData { _ in
            for (number, picture) in pictures.enumerated() {
                picture.draw(in: CGRect(origin: CGPoint(x: Double(number % columns) * size.width, y: Double(number / columns) * size.height), size: size).insetBy(dx: 2, dy: 2))
            }
        }
        try? sheet.write(to: .documentsDirectory.appending(path: "pages.png"))
    }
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

struct SymbolsPage: View {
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
    func body(content: Content, phase: TransitionPhase) -> some View { content.offset(x: phase.isIdentity ? 0 : 40) }
}
struct MovementPage: View {
    @State private var on = false
    var body: some View {
        VStack(spacing: 20) {
            if on {
                Text("Blurred in").transition(.blurReplace)
                Text("Moved in").transition(Aside())
            }
            Text("Own animation").offset(x: on ? 20 : 0).animation(Animation(Halfway()), value: on)
            Text("Animated here only").animation(.spring(duration: 0.3, bounce: 0.2)) { $0.scaleEffect(on ? 1.2 : 1) }
            Text("Spring").offset(x: on ? 30 : 0).animation(.snappy(extraBounce: 0.1), value: on)
        }
        .task {
            await rest(0.2)
            withAnimation(.smooth) { on = true } completion: { Page.seen["completion"] = 1 }
            UIView.animate(.spring(duration: 0.2)) {} completion: { Page.seen["completion in UIKit"] = 1 }
        }
    }
}

struct KeyframesPage: View {
    @State private var on = false
    var body: some View {
        VStack(spacing: 20) {
            Text("Keyframes").keyframeAnimator(initialValue: 0.0, trigger: on) { view, value in view.offset(x: value) } keyframes: { _ in
                KeyframeTrack { LinearKeyframe(30, duration: 0.2); SpringKeyframe(0, duration: 0.3) }
            }
            KeyframeAnimator(initialValue: 0.0, repeating: true) { value in Text("Again and again").offset(y: value) } keyframes: { _ in
                KeyframeTrack { CubicKeyframe(8, duration: 0.3); CubicKeyframe(0, duration: 0.3) }
            }
            Text("Phases").phaseAnimator([0.2, 1]) { view, phase in view.opacity(phase) }
        }
        .task { await rest(0.2); on = true }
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

struct ControlsPage: View {
    @State private var choice = 1
    @State private var importing = false
    @State private var sheet = false
    @Namespace private var space
    var body: some View {
        NavigationStack {
            List {
                Section("Rows") {
                    Picker(selection: $choice) { Text("One").tag(1); Text("Two").tag(2) } label: { Text("Choice") } currentValueLabel: { Text("Now \(choice)") }
                    NavigationLink("Zoom") { Text("There").navigationTransition(.zoom(sourceID: 1, in: space)) }.matchedTransitionSource(id: 1, in: space) { $0.background(.red) }
                    Menu("Palette") { ControlGroup { Button("A") {}; Button("B") {} }.controlGroupStyle(.palette) }
                }
                Section("More") { Text("Turn me").gesture(RotateGesture().onChanged { _ in }) }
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
        .task { await rest(0.2); sheet = true; await rest(0.6); sheet = false }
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
        VStack { TipView(ExampleTip()).tipViewStyle(.miniTip); Text("Nothing above").popoverTip(ExampleTip()) }
    }
}
