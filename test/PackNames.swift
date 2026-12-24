// Types with parameter packs in their names, which iOS 16 cannot read by itself (gaps/TypeNames.cpp, patcher/variadic.cpp).
// Every "got" type comes from a mangled name (an associated type or a field), every "want" type from compiled generic code; they must be
// the same type. Taken from Encore's scripts/modern/swiftrt/proto/tests/pack_lookup.swift.
import Foundation
import SwiftUI

struct Box<each T> {}
struct Need<each E: Hashable> {}
struct Failure: Error {}
protocol HasX { associatedtype X }

@inline(never) @_optimize(none) func got<C: HasX>(_: C.Type) -> Any.Type { C.X.self }
@inline(never) @_optimize(none) func box<each T>(_ t: repeat (each T).Type) -> Box<repeat each T>.Type { Box<repeat each T>.self }
@inline(never) @_optimize(none) func need<each T: Hashable>(_ t: repeat (each T).Type) -> Need<repeat each T>.Type { Need<repeat each T>.self }
@inline(never) @_optimize(none) func opt<T>(_: T.Type) -> T?.Type { T?.self }
@inline(never) @_optimize(none) func dict<K: Hashable, V>(_: K.Type, _: V.Type) -> [K: V].Type { [K: V].self }
@inline(never) @_optimize(none) func array<T>(_: T.Type) -> Any.Type { [T].self }
@inline(never) @_optimize(none) func allowing<A, B>(_: A.Type, _: B.Type) -> Any.Type { (preferring: A, allowing: B).self }
@inline(never) @_optimize(none) func typed<E: Error>(_: E.Type) -> Any.Type { (() throws(E) -> Int).self }
@inline(never) @_optimize(none) func isolatedAny<T>(_: T.Type) -> Any.Type { (@isolated(any) @Sendable () async -> T).self }
typealias SendingFunction<T> = () -> sending T
@inline(never) @_optimize(none) func sendingResult<T>(_: T.Type) -> Any.Type { SendingFunction<T>.self }
@inline(never) @_optimize(none) func function<each T, R>(_: R.Type, _ t: repeat (each T).Type) -> Any.Type { ((repeat each T) -> R).self }

struct Scenes: HasX { typealias X = (preferring: Box<String>?, allowing: Box<String>?) }
struct Nothing: HasX { typealias X = Box< >? }
struct Nested: HasX { typealias X = [Box<Box<String, Int>, Box< >, Int?>?] }
struct Witnesses: HasX { typealias X = Need<String, Int>? }
struct Existentials: HasX { typealias X = Box<any Hashable & Sendable, Int.Type, any NSCopying, NSString, CGRect>? }
struct Functions: HasX { typealias X = (Int, String) -> Box<Int, String> }
struct Typed: HasX { typealias X = () throws(Failure) -> Int }
struct IsolatedAny: HasX { typealias X = @isolated(any) @Sendable () async -> Int }
struct Sending: HasX { typealias X = () -> sending String }
struct Generic<A: Hashable, B>: HasX { typealias X = Box<A, [A: B], B?>? }
struct Outer<A> { struct Inner<B>: HasX { typealias X = Box<B, A> } }
struct Member<S: Sequence>: HasX { typealias X = Box<S.Element, S> }
struct Packs<each T>: HasX { typealias X = Box<repeat (each T)?> }
struct Wrapped<Z, each T>: HasX { typealias X = (repeat [each T], Z) }
struct PlainName<Z, each T>: HasX { typealias X = [Z] }
struct Around<each T: Hashable>: HasX { typealias X = Need<Int, repeat each T, String> }
struct Elements<each S: Sequence>: HasX { typealias X = Box<repeat (each S).Element> }
struct Callbacks<each T>: HasX { typealias X = (repeat each T) -> Box<repeat each T> }
protocol HasBody { associatedtype Body; var body: Body { get } }
struct OpaquePack<each T>: HasBody { var body: some Any { Box<repeat each T>() } }
struct OpaqueFixed<T>: HasBody { var body: some Any { Box<T, Int>() } }
@inline(never) @_optimize(none) func gotBody<C: HasBody>(_: C.Type) -> Any.Type { C.Body.self }

// Conformances that depend on every element, of one's own protocol and, like in the Claude app, of the system's.
protocol Named { static var name: String { get } }
extension Int: Named { static var name: String { "Int" } }
extension String: Named { static var name: String { "String" } }
struct Tup<each T> { let all: (repeat each T) }
extension Tup: Named where repeat each T: Named {
    static var name: String { var text = ""; for part in repeat (each T).self { text += part.name + ";" }; return text }
}
extension Tup: Equatable where repeat each T: Equatable {
    static func == (a: Self, b: Self) -> Bool {
        for (x, y) in repeat (each a.all, each b.all) { if x != y { return false } }
        return true
    }
}
extension Tup: Hashable where repeat each T: Hashable {
    func hash(into hasher: inout Hasher) { repeat hasher.combine(each all) }
}
struct Holder<H: Named> {}
@inline(never) @_optimize(none) func holder<H: Named>(_: H.Type) -> Holder<H>.Type { Holder<H>.self }
@inline(never) @_optimize(none) func tup<each T>(_ t: repeat (each T).Type) -> Tup<repeat each T>.Type { Tup<repeat each T>.self }
@inline(never) @_optimize(none) func name(of type: Any.Type) -> String { (type as? any Named.Type)?.name ?? "not Named" }
@inline(never) @_optimize(none) func equal<each T: Hashable>(_ a: repeat each T, with b: repeat each T) -> Bool {      // calls with a pack on the stack
    let set: Set = [Tup(all: (repeat each a)), Tup(all: (repeat each b))]
    return set.count == 1
}
struct Conditional: HasX { typealias X = Holder<Tup<Int, String>>? }
struct PackOuter<each T> { struct Inner<U> {} }
struct NestedInPack: HasX { typealias X = PackOuter<Int, String>.Inner<Bool>? }
@inline(never) @_optimize(none) func nestedInPack<each T, U>(_: U.Type, _ t: repeat (each T).Type) -> PackOuter<repeat each T>.Inner<U>.Type {
    PackOuter<repeat each T>.Inner<U>.self
}
// Classes: iOS 16 finds methods and overrides by their place in a table. Like a query of the Claude app's database, this one overrides;
// it also has a method of its own. (Swift lets no class inherit from a variadic one.)
class Cursor<Element> { func next() -> Element? { nil }; func count() -> Int { -1 }; final func both() -> String { "\(count()) \(next().map { "\($0)" } ?? "end")" } }
class PackCursor<each T>: Cursor<(repeat each T)> {
    let values: (repeat each T); var lists: (repeat [each T]); var tag = 5
    init(_ values: repeat each T) { self.values = (repeat each values); lists = (repeat [each values]) }
    override func next() -> (repeat each T)? { (repeat each values) }
    override func count() -> Int { var n = 0; for _ in repeat (each T).self { n += 1 }; return n }
    func sizes() -> [Int] { var all = [tag]; for list in repeat each lists { all.append(list.count) }; return all }
}
@inline(never) @_optimize(none) func cursor<each T>(_ values: repeat each T) -> Cursor<(repeat each T)> { PackCursor(repeat each values) }
@inline(never) @_optimize(none) func sizes<each T>(_ object: PackCursor<repeat each T>) -> [Int] { object.sizes() }
// What comes behind the arguments of a type: the metaclass in a class without fields and methods of its own, as another query of the Claude
// app has it, and the places of the fields in a type that is laid out in advance.
final class PlainCursor<each T: Hashable>: Cursor<(repeat each T)> {
    override func count() -> Int { var n = 0; for _ in repeat (each T).self { n += 1 }; return n }
}
@inline(never) @_optimize(none) func plain<each T: Hashable>(_ t: repeat (each T).Type) -> Cursor<(repeat each T)> { PlainCursor<repeat each T>() }
struct Fixed<each T> { var small: Int8 = 3; var large = 4; var text = "five" }
struct Sometimes<T: ~Copyable>: ~Copyable { var small: Int8 = 3; var large = 4; var text = "five" }
extension Sometimes: Copyable where T: Copyable {}
@inline(never) @_optimize(none) func places<T>(_ value: T) -> String { Mirror(reflecting: value).children.map { "\($0.value)" }.joined(separator: " ") }
struct Fields<each T> {
    var all: Box<repeat each T>? = nil
    var count: Int = 7
    var lists: (repeat [each T])
    var last: Box<Int, repeat each T>? = nil
}

// A view that holds a pack, with the state and the environment of an ordinary one.
struct Parts<each Part: View>: View {
    let parts: (repeat each Part)
    @State private var on = true
    @Environment(\.colorScheme) private var scheme
    init(_ parts: repeat each Part) { self.parts = (repeat each parts) }
    var body: some View { if on { HStack { TupleView((repeat each parts)) } } }
}

// The name of a class in Objective-C. UIKit asks for it whenever a view controller gets its view: in the Claude app that was one whose
// type has a view with a pack in it.
final class Keeper<T>: NSObject {}
@inline(never) @_optimize(none) func className<T>(_ type: T.Type) -> String { NSStringFromClass(Keeper<T>.self) }
struct Carrier<T> { var value: T }

@MainActor func checkPackNames(_ report: (String) -> Void) {
    var passed = 0, total = 0
    func expect(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        total += 1
        if ok { passed += 1 } else { report("FAIL packs, \(label) \(detail())") }
    }
    func check(_ label: String, _ actual: Any.Type, _ wanted: Any.Type) { expect(label, actual == wanted, "is \(actual)") }
    func mirror<each T>(_ label: String, _ value: repeat each T) {
        let fields = Fields<repeat each T>(lists: (repeat [each value]))
        let children = Array(Mirror(reflecting: fields).children)
        guard children.count == 4 else { return expect(label, false, "\(children.count) fields") }
        check("\(label) all", type(of: children[0].value), opt(box(repeat (each T).self)))
        check("\(label) count", type(of: children[1].value), Int.self)
        check("\(label) lists", type(of: children[2].value), type(of: fields.lists as Any))
        check("\(label) last", type(of: children[3].value), opt(box(Int.self, repeat (each T).self)))
    }
    check("two optionals", got(Scenes.self), allowing(opt(box(String.self)), opt(box(String.self))))
    check("none", got(Nothing.self), opt(box()))
    check("nested", got(Nested.self), array(opt(box(box(String.self, Int.self), box(), opt(Int.self)))))
    check("witness tables", got(Witnesses.self), opt(need(String.self, Int.self)))
    check("existentials", got(Existentials.self), opt(box((any Hashable & Sendable).self, Int.Type.self, (any NSCopying).self, NSString.self, CGRect.self)))
    check("function", got(Functions.self), function(box(Int.self, String.self), Int.self, String.self))
    check("typed throws", got(Typed.self), typed(Failure.self))
    check("@isolated(any)", got(IsolatedAny.self), isolatedAny(Int.self))
    check("sending", got(Sending.self), sendingResult(String.self))
    check("ordinary context", got(Generic<String, Int>.self), opt(box(String.self, dict(String.self, Int.self), opt(Int.self))))
    check("inner type", got(Outer<Int>.Inner<String>.self), box(String.self, Int.self))
    check("member type", got(Member<[Int]>.self), box(Int.self, [Int].self))
    check("pack context", got(Packs<Int, String>.self), box(Int?.self, String?.self))
    check("pack context, one", got(Packs<Int>.self), box(Int?.self))
    check("pack context, none", got(Packs< >.self), box())
    check("pack context, tuple", got(Wrapped<Bool, Int, String>.self), ([Int], [String], Bool).self)
    check("pack context, plain name", got(PlainName<Bool, Int, String>.self), [Bool].self)
    check("pack context, requirements", got(Around<Double, Bool>.self), need(Int.self, Double.self, Bool.self, String.self))
    check("pack member types", got(Elements<[Int], Set<String>>.self), box(Int.self, String.self))
    check("pack function", got(Callbacks<Int, String>.self), function(box(Int.self, String.self), Int.self, String.self))
    check("opaque in a pack context", gotBody(OpaquePack<Int, String>.self), box(Int.self, String.self))
    check("opaque with a pack", gotBody(OpaqueFixed<String>.self), box(String.self, Int.self))
    expect("distinct packs", box(Int.self) != box(String.self) && box(Int.self) != box())
    check("conformance in a name", got(Conditional.self), opt(holder(tup(Int.self, String.self))))
    expect("conformance", name(of: tup(Int.self, String.self, Int.self)) == "Int;String;Int;", name(of: tup(Int.self, String.self, Int.self)))
    expect("conformance, none", name(of: tup()) == "")
    expect("conformance, absent", name(of: tup(Int.self, Double.self)) == "not Named")
    expect("hashable, same", equal(1, "a", with: 1, "a"))
    expect("hashable, different", !equal(1, "a", with: 1, "b"))
    expect("hashable by a cast", (Tup(all: (1, "a")) as Any as? AnyHashable) == (Tup(all: (1, "a")) as Any as? AnyHashable))
    expect("not hashable", (Tup(all: (1, Failure())) as Any as? AnyHashable) == nil)
    expect("nested in a pack type", got(NestedInPack.self) == opt(nestedInPack(Bool.self, Int.self, String.self)))
    expect("class with overrides", cursor(1, "a").both() == "2 (1, \"a\")", cursor(1, "a").both())
    expect("class with overrides, others", cursor(true).both() == "1 true" && cursor("b", 2, 3).count() == 3, cursor(true).both())
    expect("class with a method", sizes(PackCursor(1, "a")) == [5, 1, 1], "\(sizes(PackCursor(1, "a")))")
    expect("class by a cast", cursor(1, "a") is PackCursor<Int, String> && !((cursor(1, "a") as AnyObject) is PackCursor<Int, Int>))
    expect("class without fields", plain(Int.self, String.self, Bool.self).count() == 3 && plain(Int.self).count() == 1, "\(plain(Int.self, String.self, Bool.self).count())")
    expect("class without fields, others", plain(Double.self, String.self).count() == 2 && plain().count() == 0 && plain(Int.self) is PlainCursor<Int>)
    expect("fixed layout", places(Fixed<Int, String>()) == "3 4 five" && places(Fixed<Bool>()) == "3 4 five", places(Fixed<Int, String>()))
    expect("fixed layout, sometimes Copyable", places(Sometimes<Int>()) == "3 4 five", places(Sometimes<Int>()))
    let made = "$SwiftEmergencyPlaceholderClassName"
    expect("class name, ordinary", className((Int, [String], any Hashable).self).hasPrefix("_TtGC11EncoreCheck6KeeperT"), className((Int, [String], any Hashable).self))
    expect("class name, pack", className(Box<Int, String>.self).hasPrefix(made) && className(Box<Int>.self) != className(Box<String>.self), className(Box<Int, String>.self))
    expect("class name, pack within", className((Int, Carrier<Carrier<Tup<Int>>?>).self).hasPrefix(made) && className(((Need<Int>) -> Void).self).hasPrefix(made))
    expect("class name, nested in a pack type", className(PackOuter<Int>.Inner<Int>.self).hasPrefix(made))
    expect("class name, any P<X>", className(Carrier<any Collection<Int>>.self).hasPrefix(made), className(Carrier<any Collection<Int>>.self))
    let screen = UIHostingController(rootView: HStack { Text("a"); Parts(Text("b"), Color.red) })
    expect("view controller with a pack", screen.view != nil && "\(screen)".contains(made), "\(screen)")
    mirror("fields <Int, String>", 1, "a")
    mirror("fields <Double>", 2.0)
    report("\(passed == total ? "ok  " : "FAIL") packs: \(passed) of \(total)")
}
