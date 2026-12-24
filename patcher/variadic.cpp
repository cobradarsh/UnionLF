// Make an app's variadic types (`struct Row<each Part>`) and their conformances readable for iOS 16.
//
// EncoreApps16 builds these types itself (Encore's scripts/modern/swiftrt/proto/packs.cpp) and marks the result as complete, so that
// iOS 16 does not look at their arguments. The mark is only read if a flag of the type's pattern says there is one. The original sets
// that flag in memory by replacing a page of the app's program, which an A16 refuses. Here it is set in the file.
//
// `extension Row: View where repeat each Part: View` puts a description of the packs after its conditional requirements since
// Swift 5.9. iOS 16 expects the resilient witnesses and the generic witness table right there and reads garbage. This takes the
// descriptions out; the runtime finds the packs without them (gaps/TypeNames.cpp). Encore's desktop edition does the same for
// SwiftUI's own file (adapt_witness_packs in its relink27.py).
#include "rewrite.h"

#include <cstring>
#include <stdexcept>

namespace {

enum : uint32_t {
    // of a type's descriptor, its generic context and its pattern
    KIND = 0x1F, STRUCT = 17, ENUM = 18, GENERIC = 1 << 7, TYPE_PACKS = 1 << 0, VALUES = 1 << 2, HAS_TRAILING_FLAGS = 1 << 1,
    // of a protocol conformance's descriptor
    RETROACTIVE = 1 << 6, RESILIENT_WITNESSES = 1 << 16, GENERIC_TABLE = 1 << 17, GLOBAL_ACTOR = 1 << 19, PACKS_SHIFT = 24,
};

template <class T> T load(const Bytes &d, uint64_t at) {
    if (at > d.size() || d.size() - at < sizeof(T)) throw std::runtime_error("damaged Swift records");
    T v; memcpy(&v, d.data() + at, sizeof v); return v;
}
template <class T> void store(Bytes &d, uint64_t at, T v) { (void)load<T>(d, at); memcpy(d.data() + at, &v, sizeof v); }

bool markPattern(Bytes &d, uint64_t descriptor) {
    const uint32_t flags = load<uint32_t>(d, descriptor);
    if (!(flags & GENERIC) || ((flags & KIND) != STRUCT && (flags & KIND) != ENUM)) return false;      // classes have the mark elsewhere
    const uint64_t pattern = descriptor + 32 + (int64_t)load<int32_t>(d, descriptor + 32);
    if (!(load<uint16_t>(d, descriptor + 42) & (TYPE_PACKS | VALUES))) return false;
    store<uint32_t>(d, pattern + 8, load<uint32_t>(d, pattern + 8) | HAS_TRAILING_FLAGS);
    return true;
}

bool takeOutPacks(Bytes &d, uint64_t descriptor) {
    const uint32_t flags = load<uint32_t>(d, descriptor + 12), gap = 8 * (flags >> PACKS_SHIFT);
    if (!gap) return false;
    uint64_t to = descriptor + 16 + (flags & RETROACTIVE ? 4 : 0) + 12 * (flags >> 8 & 0xFF);
    auto number = [&] { uint32_t v = load<uint32_t>(d, to + gap); store(d, to, v); to += 4; return v; };
    auto pointer = [&] { int32_t v = load<int32_t>(d, to + gap); store<int32_t>(d, to, v ? v + (int32_t)gap : 0); to += 4; };     // relative to its own place
    if (flags & RESILIENT_WITNESSES) for (uint32_t n = number(); n; n--) { pointer(); pointer(); }
    if (flags & GENERIC_TABLE) { number(); pointer(); pointer(); }
    if (flags & GLOBAL_ACTOR) { pointer(); pointer(); }
    store<uint32_t>(d, descriptor + 12, flags & ((1u << PACKS_SHIFT) - 1));
    return true;
}

} // namespace

int encore_adapt_variadic(Bytes &d) {
    int changed = 0; uint64_t at = 32;
    for (uint32_t i = 0, n = load<uint32_t>(d, 16); i < n; i++) {
        const uint32_t command = load<uint32_t>(d, at), size = load<uint32_t>(d, at + 4);
        if (command == 0x19) for (uint32_t s = 0, sections = load<uint32_t>(d, at + 64); s < sections; s++) {
            const uint64_t section = at + 72 + 80 * (uint64_t)s;
            char name[17] = {}; (void)load<uint8_t>(d, section + 79); memcpy(name, d.data() + section, 16);
            const bool types = !strcmp(name, "__swift5_types") || !strcmp(name, "__swift5_types2");
            if (!types && strcmp(name, "__swift5_proto")) continue;
            // Relative pointers to descriptors, which are in __TEXT too. The low bits tell a type that is another library's.
            const uint64_t start = load<uint32_t>(d, section + 48), end = start + load<uint64_t>(d, section + 40);
            for (uint64_t record = start; record + 4 <= end; record += 4) {
                const int64_t offset = load<int32_t>(d, record);
                if (!(offset & 3)) changed += types ? markPattern(d, record + offset) : takeOutPacks(d, record + offset);
            }
        }
        if (size < 8) throw std::runtime_error("bad load command");
        at += size;
    }
    return changed;
}
