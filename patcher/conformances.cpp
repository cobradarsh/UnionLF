// Make the conformances of variadic types readable for iOS 16.
//
// `extension Row: View where repeat each Part: View` puts a description of the packs after its conditional requirements since
// Swift 5.9. iOS 16 expects the resilient witnesses and the generic witness table right there and reads garbage. This takes the
// descriptions out; the runtime finds the packs without them (gaps/TypeNames.cpp). Encore's desktop edition does the same for
// SwiftUI's own file (adapt_witness_packs in its relink27.py).
#include "rewrite.h"

#include <cstring>
#include <stdexcept>

namespace {

enum : uint32_t {       // of a protocol conformance descriptor
    RETROACTIVE = 1 << 6, RESILIENT_WITNESSES = 1 << 16, GENERIC_TABLE = 1 << 17, GLOBAL_ACTOR = 1 << 19, PACKS_SHIFT = 24,
};

template <class T> T load(const Bytes &d, uint64_t at) {
    if (at > d.size() || d.size() - at < sizeof(T)) throw std::runtime_error("damaged Swift conformance");
    T v; memcpy(&v, d.data() + at, sizeof v); return v;
}
template <class T> void store(Bytes &d, uint64_t at, T v) { (void)load<T>(d, at); memcpy(d.data() + at, &v, sizeof v); }

void takeOutPacks(Bytes &d, uint64_t descriptor) {
    const uint32_t flags = load<uint32_t>(d, descriptor + 12), gap = 8 * (flags >> PACKS_SHIFT);
    if (!gap) return;
    uint64_t to = descriptor + 16 + (flags & RETROACTIVE ? 4 : 0) + 12 * (flags >> 8 & 0xFF);
    auto number = [&] { uint32_t v = load<uint32_t>(d, to + gap); store(d, to, v); to += 4; return v; };
    auto pointer = [&] { int32_t v = load<int32_t>(d, to + gap); store<int32_t>(d, to, v ? v + (int32_t)gap : 0); to += 4; };     // relative to its own place
    if (flags & RESILIENT_WITNESSES) for (uint32_t n = number(); n; n--) { pointer(); pointer(); }
    if (flags & GENERIC_TABLE) { number(); pointer(); pointer(); }
    if (flags & GLOBAL_ACTOR) { pointer(); pointer(); }
    store<uint32_t>(d, descriptor + 12, flags & ((1u << PACKS_SHIFT) - 1));
}

} // namespace

int encore_adapt_conformances(Bytes &d) {
    int changed = 0; uint64_t at = 32;
    for (uint32_t i = 0, n = load<uint32_t>(d, 16); i < n; i++) {
        const uint32_t command = load<uint32_t>(d, at), size = load<uint32_t>(d, at + 4);
        if (command == 0x19) for (uint32_t s = 0, sections = load<uint32_t>(d, at + 64); s < sections; s++) {
            const uint64_t section = at + 72 + 80 * (uint64_t)s;
            if (load<uint8_t>(d, section + 79) || strncmp((const char *)d.data() + section, "__swift5_proto", 16)) continue;
            const uint64_t start = load<uint32_t>(d, section + 48), end = start + load<uint64_t>(d, section + 40);
            for (uint64_t record = start; record + 4 <= end; record += 4) {
                const uint64_t descriptor = record + (int64_t)load<int32_t>(d, record);        // both are in __TEXT
                if (load<uint32_t>(d, descriptor + 12) >> PACKS_SHIFT) { takeOutPacks(d, descriptor); changed++; }
            }
        }
        if (size < 8) throw std::runtime_error("bad load command");
        at += size;
    }
    return changed;
}
