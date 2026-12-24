// Where the rewriter learns what iOS 16's libraries export: the shared cache every process has mapped, or .tbd files.
#include "rewrite.h"

#include <algorithm>
#include <cstring>
#include <dirent.h>
#include <fstream>
#include <iterator>
#include <stdexcept>
#include <unordered_map>

extern "C" const void *_dyld_get_shared_cache_range(size_t *length);

namespace {

template <class T> T at(const uint8_t *p) { T v; memcpy(&v, p, sizeof v); return v; }

class CacheExports : public ExportSource {
    struct Image { const uint8_t *header = nullptr, *trie = nullptr, *trieEnd = nullptr; std::vector<std::string> reexports; bool parsed = false; };
    const uint8_t *base; size_t length = 0; int64_t slide;
    std::unordered_map<std::string, Image> images;
    std::vector<std::string> swift;

    Image *image(const std::string &path) {
        auto it = images.find(path);
        if (it == images.end()) return nullptr;
        Image &im = it->second;
        if (im.parsed) return &im;
        im.parsed = true;
        const uint8_t *c = im.header + 32; uint64_t linkeditDelta = 0; uint32_t trieOffset = 0, trieSize = 0;
        for (uint32_t i = 0, n = at<uint32_t>(im.header + 16); i < n; i++, c += at<uint32_t>(c + 4)) {
            uint32_t cmd = at<uint32_t>(c);
            if (cmd == 0x19 && !strncmp((const char *)c + 8, "__LINKEDIT", 16)) linkeditDelta = at<uint64_t>(c + 24) - at<uint64_t>(c + 40);
            else if (cmd == 0x80000033) { trieOffset = at<uint32_t>(c + 8); trieSize = at<uint32_t>(c + 12); }
            else if ((cmd & 0x7fffffff) == 0x22 && at<uint32_t>(c + 44)) { trieOffset = at<uint32_t>(c + 40); trieSize = at<uint32_t>(c + 44); }
            else if (cmd == 0x8000001F) im.reexports.push_back((const char *)c + at<uint32_t>(c + 8));
        }
        if (trieSize) { im.trie = (const uint8_t *)(linkeditDelta + trieOffset + (uint64_t)slide); im.trieEnd = im.trie + trieSize; }
        return &im;
    }

    static uint64_t uleb(const uint8_t *&p, const uint8_t *end) {
        uint64_t v = 0; unsigned shift = 0;
        while (p < end) { uint8_t b = *p++; if (shift < 64) v |= (uint64_t)(b & 0x7f) << shift; shift += 7; if (!(b & 0x80)) break; }
        return v;
    }
    static bool inTrie(const Image &im, const char *s) {
        const uint8_t *p = im.trie;
        while (p && p < im.trieEnd) {
            uint64_t size = uleb(p, im.trieEnd);
            if (!*s) return size != 0;
            p += size;
            if (p >= im.trieEnd) return false;
            const uint8_t *next = nullptr;
            for (unsigned n = *p++; n && !next; n--) {
                const char *t = s; bool match = true;
                while (p < im.trieEnd && *p) { if (match && (char)*p == *t) t++; else match = false; p++; }
                p++;
                uint64_t child = uleb(p, im.trieEnd);
                if (match) { next = im.trie + child; s = t; }
            }
            p = next;
        }
        return false;
    }
    bool lookup(const std::string &path, const char *symbol, std::set<std::string> &seen) {
        if (!seen.insert(path).second) return false;
        Image *im = image(path);
        if (!im) return false;
        if (inTrie(*im, symbol)) return true;
        for (auto &r : im->reexports) if (lookup(r, symbol, seen)) return true;
        return false;
    }

public:
    CacheExports() {
        base = (const uint8_t *)_dyld_get_shared_cache_range(&length);
        if (!base || strncmp((const char *)base, "dyld_v1", 7)) throw std::runtime_error("no shared cache");
        uint32_t mappings = at<uint32_t>(base + 16);
        slide = (int64_t)((uint64_t)base - at<uint64_t>(base + mappings));
        uint32_t offset = at<uint32_t>(base + 24), count = at<uint32_t>(base + 28);
        if (mappings >= 0x1c8 && !count) { offset = at<uint32_t>(base + 0x1c0); count = at<uint32_t>(base + 0x1c4); }
        for (uint32_t i = 0; i < count; i++) {
            const uint8_t *e = base + offset + (uint64_t)i * 32;
            std::string path = (const char *)base + at<uint32_t>(e + 24);
            images[path].header = (const uint8_t *)(at<uint64_t>(e) + (uint64_t)slide);
            if (!path.compare(0, 23, "/usr/lib/swift/libswift") && path.size() > 6 && !path.compare(path.size() - 6, 6, ".dylib")) swift.push_back(path);
        }
        if (images.empty()) throw std::runtime_error("empty shared cache");
        std::sort(swift.begin(), swift.end());
    }
    bool listed(const std::string &path) override {
        Image *im = image(path);
        return im && (im->trie || !im->reexports.empty());
    }
    bool has(const std::string &path, const std::string &symbol) override { std::set<std::string> seen; return lookup(path, symbol.c_str(), seen); }
    const std::vector<std::string> &overlays() override { return swift; }
    bool ships(const std::string &path) override { return images.count(path) != 0; }
};

class TbdExports : public ExportSource {
    std::string folder;
    std::unordered_map<std::string, std::unordered_set<std::string>> cache;
    std::vector<std::string> swift; std::unordered_set<std::string> shipped;

    const std::unordered_set<std::string> &names(const std::string &path) {
        std::string file = path.substr(path.rfind('/') + 1) + ".tbd";
        auto [it, isNew] = cache.try_emplace(path);
        if (!isNew) return it->second;
        if (!path.compare(0, 27, "/System/Library/Frameworks/") && !ships(path)) return it->second;      // only shares its name
        std::ifstream in(folder + "/" + file, std::ios::binary);
        std::string token;
        for (std::istreambuf_iterator<char> c(in), end; c != end; ++c) {
            if (isalnum((unsigned char)*c) || *c == '_' || *c == '$' || *c == '.') token.push_back(*c);
            else if (!token.empty()) { it->second.insert(token); token.clear(); }
        }
        if (!token.empty()) it->second.insert(token);
        return it->second;
    }

public:
    explicit TbdExports(const std::string &f) : folder(f) {
        std::vector<std::string> files;
        if (DIR *d = opendir(f.c_str())) { while (dirent *e = readdir(d)) files.push_back(e->d_name); closedir(d); }
        std::sort(files.begin(), files.end());
        for (auto &n : files) if (!n.compare(0, 8, "libswift") && n.size() > 18 && !n.compare(n.size() - 10, 10, ".dylib.tbd")) swift.push_back("/usr/lib/swift/" + n.substr(0, n.size() - 4));
        std::ifstream in(f + "/_cache_images.txt"); std::string line;
        while (in >> line) shipped.insert(line);
    }
    bool listed(const std::string &path) override { return !names(path).empty(); }
    bool has(const std::string &path, const std::string &symbol) override { return names(path).count(symbol) != 0; }
    const std::vector<std::string> &overlays() override { return swift; }
    bool ships(const std::string &path) override { return shipped.empty() || shipped.count(path); }
};

} // namespace

std::unique_ptr<ExportSource> encore_cache_exports() { return std::make_unique<CacheExports>(); }
std::unique_ptr<ExportSource> encore_tbd_exports(const std::string &folder) { return std::make_unique<TbdExports>(folder); }
