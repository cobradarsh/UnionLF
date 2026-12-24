#pragma once
#include <cstdint>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <unordered_set>
#include <vector>

// What iOS 16's libraries export. Paths are install names.
struct ExportSource {
    virtual ~ExportSource() = default;
    // Whether this library's exports are known at all.
    virtual bool listed(const std::string &path) = 0;
    // Whether a load of this library provides the symbol, itself or through a library it re-exports.
    virtual bool has(const std::string &path, const std::string &symbol) = 0;
    // Install names of the Swift overlays (/usr/lib/swift/libswift*.dylib), sorted.
    virtual const std::vector<std::string> &overlays() = 0;
    // Whether the library is part of iOS 16 (only asked for frameworks).
    virtual bool ships(const std::string &path) = 0;
};
// From the running system's shared cache (on the phone) or a folder of .tbd files (tests on a Mac).
std::unique_ptr<ExportSource> encore_cache_exports();
std::unique_ptr<ExportSource> encore_tbd_exports(const std::string &folder);

struct Import {
    std::string name, library;       // library: install name, empty for special ordinals
    uint64_t nameOffset, entryOffset;
    uint32_t ordinal;
    int format;
    bool weak;
};
struct ImportTable { std::vector<std::string> libraries; std::vector<Import> entries; };

struct Findings {                    // what the probe learned about symbols of libraries, by leaf name
    std::map<std::string, std::unordered_set<std::string>> missing, overlay;
    std::set<std::string> unavailable;
};

struct RewriteSettings {
    std::string compatPath;                                  // install name to load
    std::unordered_set<std::string> compatExports, own, forced, splitOverlaySymbols;     // own: those of compatExports that EncoreGaps16 has
    std::vector<std::string> reexportedLibraries;            // by the compat library
    std::unordered_set<std::string> catalog;                 // "leaf\tsymbol"
};

struct RewriteReport { int redirected = 0, weakened = 0, standIns = 0; bool addedLibrary = false; };

using Bytes = std::vector<uint8_t>;

std::string encore_library_leaf(const std::string &path);
bool encore_is_macho(const Bytes &data);
bool encore_is_encrypted(const Bytes &data);
ImportTable encore_parse_imports(const Bytes &data);         // throws std::runtime_error when there are no chained fixups
// Throws std::runtime_error when the image cannot be rewritten; it is then used as it is.
Bytes encore_rewrite_macho(const Bytes &original, const RewriteSettings &settings, const Findings &found, ExportSource &exports,
                           bool widget, RewriteReport &report);
// Whether the image has a strong import iOS 16 lacks, so it genuinely has to be rewritten. Reads only the import tables, which
// are never in the encrypted range, so it answers for an image that is still encrypted. Binaries the rewriter cannot touch
// (no chained fixups) answer false: it would copy them unchanged anyway.
bool encore_needs_rewrite(const Bytes &original, const RewriteSettings &settings, const Findings &found, ExportSource &exports);
// Point the image's loads of the libraries in `paths` (install name -> path to load instead) there. The order of the libraries, and
// so every import, stays the same. Adds what it moved to `moved`. Throws std::runtime_error when the header has no room.
Bytes encore_move_libraries(const Bytes &original, const std::map<std::string, std::string> &paths, std::set<std::string> &moved);
// Whether the image cannot start without one of these libraries.
bool encore_requires(const Bytes &original, const std::map<std::string, std::string> &paths);
// Variadic types and their conformances in a form iOS 16 can read (variadic.cpp). Returns how many it changed.
int encore_adapt_variadic(Bytes &data);
// Exported names and re-exported libraries of a Mach-O file (the compat library).
void encore_read_library(const Bytes &data, std::unordered_set<std::string> &exports, std::vector<std::string> &reexports);
