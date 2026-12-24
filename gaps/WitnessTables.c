// Witness tables that apps use directly. Swift can make them from the description of a conformance; here that is done once, when the
// library is loaded, because the compiler writes none for a protocol of another library. tables.inc comes from tools/link_names.py.
#include <stddef.h>
#include <stdint.h>
#include <string.h>

enum { ROOM = 48 };
typedef struct { const void *type; uintptr_t state; } Response;
extern const void *swift_getWitnessTable(const void *conformance, const void *type, const void *const *arguments);

static void fill(const void **table, const int32_t *conformance, const void *type) {
    // A conformance begins with where its protocol is, and a protocol's fifth number is that of its requirements.
    const char *there = (const char *)conformance + (conformance[0] & ~1);
    const uint32_t *protocol = conformance[0] & 1 ? *(const uint32_t *const *)there : (const uint32_t *)there;
    size_t count = protocol[4] + 1;
    const void *made = swift_getWitnessTable(conformance, type, NULL);
    if (!made || count > ROOM) __builtin_trap();
    memcpy(table, made, count * sizeof *table);
}

#define JOIN2(a, b) a##b
#define JOIN(a, b) JOIN2(a, b)
#define TABLE(table_name, conformance_name, type_kind, type_name, type_value) \
    extern const int32_t JOIN(conformance, __LINE__)[] __asm__(conformance_name); \
    extern type_kind __asm__(type_name); \
    const void *JOIN(table, __LINE__)[ROOM] __asm__(table_name); \
    __attribute__((constructor)) static void JOIN(make, __LINE__)(void) { fill(JOIN(table, __LINE__), JOIN(conformance, __LINE__), type_value); }
#define GET(table_name, conformance_name, type_name) \
    TABLE(table_name, conformance_name, Response JOIN(kind, __LINE__)(uintptr_t), type_name, JOIN(kind, __LINE__)(0).type)
#define VALUE(table_name, conformance_name, type_name) TABLE(table_name, conformance_name, const char JOIN(kind, __LINE__)[], type_name, JOIN(kind, __LINE__))
#include "tables.inc"
