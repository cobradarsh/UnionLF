// encore-patch: make installed App Store apps that require iOS 17 or 18 run on iOS 16, on the phone itself.
//
//   encore-patch list                  apps that need patching and those patched
//   encore-patch patch <bundle id>     decrypt, rewrite, sign and replace an installed app (its originals are kept)
//   encore-patch restore <bundle id>   put the App Store files back, and leave the app alone until it is patched by hand
//   encore-patch restore-all           the same for every patched app, without the second part (package removal)
//   encore-patch auto                  patch every app that needs it and is as the App Store delivered it
//
// For tests (tweak/tests):
//   encore-patch rewrite <app> <out> <data folder> <compat library> [--tbds <folder> --findings <tsv> --embed <libraries folder>]
//   encore-patch metallib <in> <out>
//   encore-patch probe <app>           findings for the app's binaries, as tab-separated lines
#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonDigest.h>
#include <TargetConditionals.h>
#include <mach-o/dyld.h>
#include <copyfile.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <sys/file.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#include <algorithm>
#include <cstdio>
#include <fstream>
#include <sstream>
#include <stdexcept>

#include "metallib.h"
#include "rewrite.h"

extern char **environ;
extern "C" int memorystatus_control(uint32_t command, int32_t pid, uint32_t flags, void *buffer, size_t size);
extern "C" int proc_listallpids(void *, int);
extern "C" int proc_pidpath(int, void *, uint32_t);

// RootHide keeps the jailbreak below a folder with a random name, /var/containers/Bundle/Application/.jbroot-XXXXXXXXXXXXXXXX, and
// this program sees the real file system. So every path of the package is found from where this program is. iOS's own /usr/lib
// is read-only, as on other rootless jailbreaks: the libraries an app needs are copied into the app.
static const bool kEmbeds = true;
static NSString *kState, *kData, *kHelper, *kSigner, *kLibraries, *kCompat, *kElleKit;      // set by findPaths()
static NSString *const kCompatName = @"/usr/lib/EncoreApps16.dylib";       // as the rewriter names it, wherever the file is
static NSString *const kGaps = @"EncoreGaps16.dylib";                      // EncoreApps16 passes its functions on: always next to it
static NSString *const kEmbedded = @"Frameworks/encore-lite";              // in an app; shims/mobile/CompatLibrary.h knows this name
static NSString *const kMarkers = @"encore27/show-jailbreak";              // next to EncoreApps16 (shims/mobile/JailbreakHiding.m)
static NSString *const kElleKitName = @"libellekit.dylib";                 // a link in an app, see embed()
static NSString *const kWork = @"/private/var/tmp";
static NSString *const kApps = @"/var/containers/Bundle/Application";
// RootHide adds changed files of an app to its trust cache only if this file is next to the .app; without it iOS kills the app at launch.
// (Dopamine-roothide 3.0.13-30: BaseBin/libjailbreak/src/signatures.c, fat_collect_untrusted_cdhashes.)
static NSString *const kTrustMarker = @"_TrollStoreLite";

[[noreturn]] static void fail(NSString *format, ...) {
    va_list args; va_start(args, format);
    NSString *s = [[NSString alloc] initWithFormat:format arguments:args]; va_end(args);
    throw std::runtime_error(s.UTF8String);
}
static void say(NSString *format, ...) {
    va_list args; va_start(args, format);
    NSString *s = [[NSString alloc] initWithFormat:format arguments:args]; va_end(args);
    printf("%s\n", s.UTF8String); fflush(stdout);
}

static void findPaths() {
    char raw[4096], real[PATH_MAX]; uint32_t size = sizeof raw;
    if (_NSGetExecutablePath(raw, &size) || !realpath(raw, real)) fail(@"cannot find this program");
    NSArray<NSString *> *parts = @(real).pathComponents; NSUInteger jb = NSNotFound;
    for (NSUInteger i = 0; i < parts.count; i++) if ([parts[i] hasPrefix:@".jbroot-"]) { jb = i; break; }
    if (jb == NSNotFound || parts.count < jb + 4) fail(@"this build is for the RootHide jailbreak");
    NSString *root = [NSString pathWithComponents:[parts subarrayWithRange:NSMakeRange(0, jb + 1)]];
    NSString *base = [NSString pathWithComponents:[parts subarrayWithRange:NSMakeRange(0, parts.count - 3)]];     // above usr/bin; the same as root once installed
    kState = [base stringByAppendingString:@"/var/lib/encore-lite"];       // on the volume of the apps, so that the kept files share their storage
    kData = [base stringByAppendingString:@"/usr/share/encore-lite"];      // catalog.tsv, forced.txt, split-overlays.txt
    kHelper = [base stringByAppendingString:@"/usr/libexec/encore-lite/decrypt"];
    kLibraries = [base stringByAppendingString:@"/usr/lib/encore-lite"];   // all of kProvided, side by side
    kCompat = [kLibraries stringByAppendingString:@"/EncoreApps16.dylib"];
    kSigner = [root stringByAppendingString:@"/usr/bin/ldid"];
    kElleKit = [root stringByAppendingString:@"/usr/lib/libellekit.dylib"];
}
// ldid is one of the jailbreak's own programs: for those, / is the jailbreak's folder and the real file system is below /rootfs.
static NSString *forJailbreak(NSString *path) { return [@"/rootfs" stringByAppendingString:path]; }

// ---------------------------------------------------------------------------------------------------- files

static Bytes readFile(NSString *path) {
    NSData *d = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!d) fail(@"cannot read %@", path);
    const uint8_t *p = (const uint8_t *)d.bytes;
    return Bytes(p, p + d.length);
}
static bool looksLikeMacho(NSString *path) {
    uint32_t magic = 0; int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) return false;
    bool yes = read(fd, &magic, 4) == 4 && magic == 0xFEEDFACF; close(fd); return yes;
}
// Writes next to the target and renames, so a reader sees the old file or the new one. Keeps owner and mode.
static void writeFile(NSString *path, const void *bytes, size_t size, const struct stat *like) {
    NSString *temporary = [path stringByAppendingString:@".encore-new"];
    int fd = open(temporary.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0755);
    if (fd < 0) fail(@"cannot write %@: %s", path, strerror(errno));
    bool ok = true;
    for (size_t done = 0; ok && done < size;) { ssize_t n = write(fd, (const char *)bytes + done, size - done); if (n <= 0) ok = false; else done += (size_t)n; }
    if (like) ok = ok && !fchmod(fd, like->st_mode & 07777) && (geteuid() || !fchown(fd, like->st_uid, like->st_gid));
    ok = !close(fd) && ok;
    if (!ok || rename(temporary.fileSystemRepresentation, path.fileSystemRepresentation)) { int e = errno; unlink(temporary.fileSystemRepresentation); fail(@"cannot write %@: %s", path, strerror(e)); }
}
// Every regular file of an app, as sorted relative paths. Links are not followed, and the Apple Watch app inside is not ours.
static NSArray<NSString *> *filesBelow(NSString *root) {
    NSMutableArray *out = [NSMutableArray array];
    NSDirectoryEnumerator *e = [NSFileManager.defaultManager enumeratorAtPath:root];
    for (NSString *rel in e) if ([rel isEqual:@"Watch"] || [rel isEqual:@"WatchKitSupport2"]) [e skipDescendants];
    else if ([e.fileAttributes.fileType isEqual:NSFileTypeRegular]) [out addObject:rel];
    return [out sortedArrayUsingSelector:@selector(compare:)];
}
static NSDictionary *infoOf(NSString *bundle) {
    return [NSDictionary dictionaryWithContentsOfFile:[bundle stringByAppendingPathComponent:@"Info.plist"]];
}
static NSString *text(id v) { return [v isKindOfClass:NSString.class] ? v : @""; }

static NSString *sha256(NSString *path) {
    Bytes b = readFile(path); unsigned char h[32]; CC_SHA256(b.data(), (CC_LONG)b.size(), h);
    NSMutableString *s = [NSMutableString string]; for (unsigned char c : h) [s appendFormat:@"%02x", c]; return s;
}

// launchd's jobs and their children are killed at a few megabytes.
static void raiseMemoryLimit(pid_t pid) {
#if !TARGET_OS_OSX
    memorystatus_control(6 /* set task limit */, pid, 1200, nullptr, 0);
#else
    (void)pid;
#endif
}

static int run(NSArray<NSString *> *args, NSString *stdoutPath = nil, NSString *stdinPath = nil) {
    std::vector<char *> argv; for (NSString *a in args) argv.push_back((char *)a.fileSystemRepresentation); argv.push_back(nullptr);
    posix_spawn_file_actions_t actions; posix_spawn_file_actions_init(&actions);
    if (stdoutPath) posix_spawn_file_actions_addopen(&actions, 1, stdoutPath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (stdinPath) posix_spawn_file_actions_addopen(&actions, 0, stdinPath.fileSystemRepresentation, O_RDONLY, 0);
    pid_t pid; int e = posix_spawn(&pid, argv[0], &actions, nullptr, argv.data(), environ), status = 0;
    posix_spawn_file_actions_destroy(&actions);
    if (e) return 127;
    raiseMemoryLimit(pid);
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}

// ------------------------------------------------------------------------------------------------- embedding

// The libraries of this package that take the place of system ones, by install name.
static const char *const kProvided[] = {
    "/usr/lib/EncoreApps16.dylib", "/usr/lib/swift/libswiftObservation.dylib", "/usr/lib/swift/libswiftSynchronization.dylib",
    "/usr/lib/swift/libswift_errno.dylib", "/usr/lib/swift/libswift_stdio.dylib", "/usr/lib/swift/libswift_signal.dylib",
    "/System/Library/Frameworks/ImagePlayground.framework/ImagePlayground",
    "/System/Library/Frameworks/ContactProvider.framework/ContactProvider",
};
static std::string fileName(const std::string &path) { return path.substr(path.rfind('/') + 1); }

// Install name -> path to load from the app's binary at `rel`.
static std::map<std::string, std::string> embeddedPaths(NSString *rel) {
    std::string up = "@loader_path/"; for (size_t i = 1; i < rel.pathComponents.count; i++) up += "../";
    std::map<std::string, std::string> out;
    for (const char *p : kProvided) out[p] = up + kEmbedded.UTF8String + "/" + fileName(p);
    return out;
}
// The file to open on this system for a library an app names.
static std::string openPath(const std::string &library) {
    if (kEmbeds) for (const char *p : kProvided) if (library == p) return std::string(kLibraries.UTF8String) + "/" + fileName(p);
    return library;
}
// The app's entries in the list of apps that see the phone as it is; an entry covers the identifiers below it.
static NSArray<NSString *> *markersOf(NSString *identifier) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *part = identifier; part.length;) {
        NSString *marker = [kMarkers stringByAppendingPathComponent:part];
        if (access([kLibraries stringByAppendingPathComponent:marker].fileSystemRepresentation, F_OK) == 0) [out addObject:marker];
        NSRange dot = [part rangeOfString:@"." options:NSBackwardsSearch];
        part = dot.location == NSNotFound ? nil : [part substringToIndex:dot.location];
    }
    return out;
}

// ------------------------------------------------------------------------------------------------ rewriting

static std::unordered_set<std::string> readLines(NSString *path, bool firstWord) {
    std::unordered_set<std::string> out; std::ifstream in(path.fileSystemRepresentation); std::string line;
    if (!in) fail(@"missing %@", path);
    while (std::getline(in, line)) {
        if (firstWord) { std::istringstream words(line); std::string w; if (words >> w) out.insert(w); }
        else if (!line.empty()) {
            size_t tab = line.find('\t');       // provider path -> leaf name
            out.insert(encore_library_leaf(line.substr(0, tab)) + line.substr(tab));
        }
    }
    return out;
}

static RewriteSettings settingsFrom(NSString *data, NSString *compatLibrary) {
    RewriteSettings s; s.compatPath = kCompatName.UTF8String;
    s.catalog = readLines([data stringByAppendingPathComponent:@"catalog.tsv"], false);
    s.forced = readLines([data stringByAppendingPathComponent:@"forced.txt"], true);
    s.splitOverlaySymbols = readLines([data stringByAppendingPathComponent:@"split-overlays.txt"], true);
    encore_read_library(readFile(compatLibrary), s.compatExports, s.reexportedLibraries);
    // What iOS 16 has too is there because ours has to be used: functions for variadic types (gaps/TypeNames.cpp), and all of a type.
    encore_read_library(readFile([compatLibrary.stringByDeletingLastPathComponent stringByAppendingPathComponent:kGaps]), s.own, s.reexportedLibraries);
    s.compatExports.insert(s.own.begin(), s.own.end()); s.forced.insert(s.own.begin(), s.own.end());
    if (s.compatExports.empty()) fail(@"%@ exports nothing", compatLibrary);
    return s;
}

static void addFindings(Findings &f, std::istream &in) {
    std::string line;
    while (std::getline(in, line)) {
        size_t a = line.find('\t'), b = line.find('\t', a + 1);
        if (a == std::string::npos || b == std::string::npos) continue;
        std::string kind = line.substr(0, a), leaf = line.substr(a + 1, b - a - 1), name = line.substr(b + 1);
        if (kind == "unresolved" || kind == "unavailable") f.missing[leaf].insert(name);
        if (kind == "unavailable") f.unavailable.insert(leaf);
        if (kind == "overlay") f.overlay[leaf].insert(name);
    }
}

// Asks this system about every symbol the app's binaries require from it. Loading libraries runs their initializers, so
// this happens in a process of its own.
static int probe(NSString *app) {
    auto exports = encore_cache_exports();
    struct Library { void *handle, *overlay; };
    std::map<std::string, Library> libraries;
    std::set<std::string> printed;
    auto line = [&](const char *kind, const std::string &leaf, const std::string &name) {
        std::string s = std::string(kind) + "\t" + leaf + "\t" + name;
        if (printed.insert(s).second) puts(s.c_str());
    };
    for (NSString *rel in filesBelow(app)) @autoreleasepool {
        NSString *path = [app stringByAppendingPathComponent:rel];
        if (!looksLikeMacho(path)) continue;
        ImportTable t;
        try { t = encore_parse_imports(readFile(path)); } catch (const std::runtime_error &) { continue; }
        for (auto &e : t.entries) {
            const std::string &lib = e.library;
            if (lib.compare(0, 16, "/System/Library/") && lib.compare(0, 9, "/usr/lib/")) continue;
            if (lib.find("EncoreApps16") != std::string::npos || !lib.compare(0, 15, "/usr/lib/encore")) continue;
            bool unlisted = !exports->listed(lib);
            if (e.weak && !unlisted) continue;
            auto it = libraries.find(lib);
            if (it == libraries.end()) {
                Library l = {dlopen(openPath(lib).c_str(), RTLD_LAZY | RTLD_LOCAL), nullptr};
                if (!lib.compare(0, 8, "/System/")) l.overlay = dlopen(("/usr/lib/swift/libswift" + lib.substr(lib.rfind('/') + 1) + ".dylib").c_str(), RTLD_LAZY | RTLD_LOCAL);
                it = libraries.emplace(lib, l).first;
            }
            const Library &l = it->second; const std::string leaf = encore_library_leaf(lib);
            const char *key = e.name.c_str() + (e.name[0] == '_');
            if (e.name == "dyld_stub_binder") continue;
            if (!l.handle) { line(e.weak ? "unresolved" : "unavailable", leaf, e.name); continue; }
            if (dlsym(l.handle, key)) continue;
            if (!e.weak && l.overlay && dlsym(l.overlay, key)) { line("overlay", leaf, e.name); if (!unlisted) continue; }
            line("unresolved", leaf, e.name);
        }
    }
    fflush(stdout);
    _exit(0);       // skip the frameworks' own teardown
}

static NSArray<NSString *> *widgetExtensions(NSString *app) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *rel in filesBelow(app)) {
        NSString *folder = rel.stringByDeletingLastPathComponent;
        if (![rel.lastPathComponent isEqual:@"Info.plist"] || ![folder.pathExtension isEqual:@"appex"]) continue;
        id extension = infoOf([app stringByAppendingPathComponent:folder])[@"NSExtension"];
        if ([extension isKindOfClass:NSDictionary.class] && [text(extension[@"NSExtensionPointIdentifier"]) isEqual:@"com.apple.widgetkit-extension"])
            [out addObject:[folder stringByAppendingString:@"/"]];
    }
    return out;
}

struct Signing { NSData *entitlements; NSString *identifier; };

// The original entitlements plus what a rewritten binary needs, and the original identifier.
static Signing signingFor(const Bytes &d) {
    NSMutableDictionary *merged = [NSMutableDictionary dictionary]; NSString *identifier = nil;
    auto u32 = [&](size_t at) -> uint32_t { if (at + 4 > d.size()) return 0; uint32_t v; memcpy(&v, d.data() + at, 4); return v; };
    size_t at = 32, signature = 0;
    for (uint32_t i = 0, n = u32(16); i < n && u32(at + 4) >= 8; i++, at += u32(at + 4)) if (u32(at) == 0x1d) signature = u32(at + 8);
    if (signature && ntohl(u32(signature)) == 0xfade0cc0) {
        for (uint32_t i = 0, n = ntohl(u32(signature + 8)); i < n && i < 64; i++) {
            size_t blob = signature + ntohl(u32(signature + 16 + i * 8)); uint32_t size = ntohl(u32(blob + 4));
            if (size < 44 || blob + size > d.size()) continue;
            if (ntohl(u32(blob)) == 0xfade0c02 && !identifier) {            // code directory
                uint32_t offset = ntohl(u32(blob + 20));
                if (offset < size) identifier = [[NSString alloc] initWithBytes:d.data() + blob + offset length:strnlen((const char *)d.data() + blob + offset, size - offset) encoding:NSUTF8StringEncoding];
            }
            if (ntohl(u32(blob)) != 0xfade7171) continue;                   // entitlements
            id plist = [NSPropertyListSerialization propertyListWithData:[NSData dataWithBytes:d.data() + blob + 8 length:size - 8] options:0 format:nil error:nil];
            if ([plist isKindOfClass:NSDictionary.class]) [merged addEntriesFromDictionary:plist];
        }
    }
    // Not no-container: it replaces the app sandbox with a profile in which web views cannot start.
    [merged removeObjectForKey:@"com.apple.private.security.no-container"];
    for (NSString *k in @[@"platform-application", @"get-task-allow", @"run-unsigned-code", @"com.apple.private.skip-library-validation"]) merged[k] = @YES;
    return {[NSPropertyListSerialization dataWithPropertyList:merged format:NSPropertyListXMLFormat_v1_0 options:0 error:nil], identifier};
}

struct Change { NSString *path; Bytes data; Signing signing; };

// The files of an app that change, by relative path. With `embedded`, the binaries load this package's libraries from the app, and
// it receives the install names of those that have to be there.
static std::vector<Change> rewriteApp(NSString *app, const RewriteSettings &settings, const Findings &found, ExportSource &exports, bool verbose,
                                      std::set<std::string> *embedded) {
    std::vector<Change> changes;
    NSArray *widgets = widgetExtensions(app);
    for (NSString *rel in filesBelow(app)) @autoreleasepool {
        NSString *path = [app stringByAppendingPathComponent:rel];
        if ([rel.pathExtension isEqual:@"metallib"]) {
            MetallibResult r = encore_retarget_metallib(readFile(path));
            if (verbose && (r.converted || r.failed)) say(@"  %@: %d shaders converted%@", rel, r.converted, r.failed ? [NSString stringWithFormat:@", %d left", r.failed] : @"");
            if (!r.data.empty()) changes.push_back({rel, std::move(r.data), {}});
            continue;
        }
        if (!looksLikeMacho(path)) continue;
        bool widget = false; for (NSString *w in widgets) widget |= [rel hasPrefix:w];
        Bytes original = readFile(path); RewriteReport report;
        try {
            Bytes out = encore_rewrite_macho(original, settings, found, exports, widget, report);
            const int variadic = encore_adapt_variadic(out);
            if (embedded) out = encore_move_libraries(out, embeddedPaths(rel), *embedded);
            if (verbose) say(@"  %@: %d redirected, %d weak, %d stand-ins%@", rel, report.redirected, report.weakened, report.standIns, variadic ? [NSString stringWithFormat:@", %d variadic", variadic] : @"");
            changes.push_back({rel, std::move(out), signingFor(original)});
        } catch (const std::runtime_error &e) {
            const bool encrypted = encore_is_encrypted(original);
            if (verbose) say(@"  %@: %s (%s)", rel, embedded && !encrypted ? "only signed again" : "left as it is", e.what());
            // A binary the rewriter never changes (no chained fixups: an Objective-C or prebuilt SDK framework) keeps its
            // original file. Encrypted is fine there: it was not re-signed, so iOS still decrypts it at runtime as the App
            // Store delivered it. Only a chained-fixup binary we must edit but cannot read (still encrypted) is fatal, and an
            // extension is skipped rather than blocking the whole app.
            if (encrypted && [rel rangeOfString:@".appex/"].location == NSNotFound
                    && (encore_needs_rewrite(original, settings, found, exports) || (embedded && encore_requires(original, embeddedPaths(rel)))))
                fail(@"%@ is still encrypted", rel);
            // RootHide runs the adapted program as a platform binary, which cannot load a file that still has the App Store's
            // signature. What such a file loads from this package is not at the system's path either.
            if (embedded && !encrypted) {
                std::set<std::string> moved; Bytes out = encore_move_libraries(original, embeddedPaths(rel), moved);
                embedded->insert(moved.begin(), moved.end()); changes.push_back({rel, std::move(out), signingFor(original)});
            }
        }
    }
    if (embedded && !embedded->empty()) { embedded->insert(kCompatName.UTF8String); embedded->insert(kGaps.UTF8String); }       // the others may need them
    return changes;
}

// ---------------------------------------------------------------------------------------------- installed apps

struct App { NSString *path, *identifier, *name, *version, *minimum, *executable; int major; };
enum Condition { Store, Patched, Foreign, Unreadable };

static std::vector<App> installedApps() {
    std::vector<App> out; NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *uuid in [fm contentsOfDirectoryAtPath:kApps error:nil]) {
        if ([uuid hasPrefix:@"."]) continue;                // the jailbreak's own folder
        NSString *folder = [kApps stringByAppendingPathComponent:uuid];
        if (access([folder stringByAppendingPathComponent:@"_TrollStore"].fileSystemRepresentation, F_OK) == 0) continue;       // TrollStore's
        for (NSString *n in [fm contentsOfDirectoryAtPath:folder error:nil]) {
            if (![n.pathExtension isEqual:@"app"]) continue;
            NSString *path = [folder stringByAppendingPathComponent:n]; NSDictionary *i = infoOf(path);
            App a = {path, text(i[@"CFBundleIdentifier"]), text(i[@"CFBundleDisplayName"] ?: i[@"CFBundleName"]), text(i[@"CFBundleVersion"]), text(i[@"MinimumOSVersion"]), text(i[@"CFBundleExecutable"]), 0};
            a.major = a.minimum.intValue;
            if (!a.name.length) a.name = n.stringByDeletingPathExtension;
            if (a.identifier.length && a.executable.length && ![a.identifier hasPrefix:@"com.apple."]) out.push_back(a);
        }
    }
    std::sort(out.begin(), out.end(), [](const App &a, const App &b) { return [a.name caseInsensitiveCompare:b.name] == NSOrderedAscending; });
    return out;
}
// Reads the load commands only: this runs for every newer app each time something is installed.
static Condition conditionOf(const App &a) {
    int fd = open([a.path stringByAppendingPathComponent:a.executable].fileSystemRepresentation, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) return Unreadable;
    uint32_t header[8] = {0}; Bytes d;
    bool ok = pread(fd, header, 32, 0) == 32 && header[0] == 0xFEEDFACF && header[5] < (16 << 20);
    if (ok) { d.resize(header[5]); ok = pread(fd, d.data(), d.size(), 32) == (ssize_t)d.size(); }
    close(fd);
    if (!ok) return Unreadable;
    bool patched = false;
    for (size_t at = 0, i = 0; i < header[4] && at + 24 <= d.size(); i++) {
        uint32_t c[6]; memcpy(c, d.data() + at, 24);
        if (c[1] < 8 || at + c[1] > d.size()) return Unreadable;
        if (c[0] == 0x2c && c[4]) return Store;             // LC_ENCRYPTION_INFO_64, cryptid
        if (c[0] == 0xc && c[2] < c[1]) {
            const char *name = (const char *)d.data() + at + c[2]; std::string library(name, strnlen(name, c[1] - c[2]));
            patched |= !library.compare(0, 15, "/usr/lib/Encore") || library.find("/encore-lite/EncoreApps16.dylib") != std::string::npos;
        }
        at += c[1];
    }
    return patched ? Patched : Foreign;                     // Foreign: decrypted by something else, or on another library
}
static App findApp(NSString *identifier) {
    for (auto &a : installedApps()) if ([a.identifier isEqual:identifier]) return a;
    fail(@"%@ is not installed", identifier);
}
static NSString *recordFolder(NSString *identifier) { return [[kState stringByAppendingPathComponent:@"apps"] stringByAppendingPathComponent:identifier]; }
static NSDictionary *recordOf(NSString *identifier) { return [NSDictionary dictionaryWithContentsOfFile:[recordFolder(identifier) stringByAppendingPathComponent:@"record.plist"]]; }

static void remove(NSString *path) { [NSFileManager.defaultManager removeItemAtPath:path error:nil]; }
static void makeFolder(NSString *path) {
    if (![NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil]) fail(@"cannot create %@", path);
}
// The app and its extensions.
static void stopApp(const App &a) {
    std::vector<int> pids(8192); int n = proc_listallpids(pids.data(), (int)(pids.size() * sizeof(int)));
    NSString *folder = [a.path.stringByResolvingSymlinksInPath stringByAppendingString:@"/"];
    for (int i = 0; i < n; i++) {
        char path[4096]; int length = proc_pidpath(pids[i], path, sizeof path);
        if (length > 0 && [@(path).stringByResolvingSymlinksInPath hasPrefix:folder]) kill(pids[i], SIGKILL);
    }
}

static void setTrusted(const App &a, bool trusted) {
    NSString *folder = a.path.stringByDeletingLastPathComponent, *marker = [folder stringByAppendingPathComponent:kTrustMarker]; struct stat st;
    if (!trusted) { unlink(marker.fileSystemRepresentation); return; }
    int fd = open(marker.fileSystemRepresentation, O_WRONLY | O_CREAT | O_NOFOLLOW, 0644);
    if (fd < 0 || stat(folder.fileSystemRepresentation, &st)) fail(@"cannot mark %@ for the jailbreak: %s", a.name, strerror(errno));
    (void)fchown(fd, st.st_uid, st.st_gid); close(fd);
}

// Copies the package's files an app needs into it: `names` is relative to kLibraries and to kEmbedded. ElleKit is a link to the
// jailbreak's own copy, so that a process never has two: EncoreApps16 opens @loader_path/libellekit.dylib (tools/build_deb.py).
static void embed(const App &a, NSArray<NSString *> *names) {
    struct stat like, folder;
    if (stat([a.path stringByAppendingPathComponent:a.executable].fileSystemRepresentation, &like) || stat(a.path.fileSystemRepresentation, &folder)) fail(@"%@ cannot be read", a.name);
    for (NSString *name in names) @autoreleasepool {
        NSString *rel = [kEmbedded stringByAppendingPathComponent:name], *at = a.path;
        for (NSString *part in rel.stringByDeletingLastPathComponent.pathComponents) {
            at = [at stringByAppendingPathComponent:part];
            if (!mkdir(at.fileSystemRepresentation, 0755)) (void)lchown(at.fileSystemRepresentation, folder.st_uid, folder.st_gid);
            else if (errno != EEXIST) fail(@"cannot create %@: %s", at, strerror(errno));
        }
        if ([name isEqual:kElleKitName]) {
            const char *link = [a.path stringByAppendingPathComponent:rel].fileSystemRepresentation;
            unlink(link);
            if (symlink(kElleKit.fileSystemRepresentation, link)) fail(@"cannot link ElleKit: %s", strerror(errno));
            (void)lchown(link, like.st_uid, like.st_gid);
            continue;
        }
        Bytes b = readFile([kLibraries stringByAppendingPathComponent:name]);
        writeFile([a.path stringByAppendingPathComponent:rel], b.data(), b.size(), &like);
    }
}
// Identifies the version of the embedded files.
static NSString *digestOf(NSArray<NSString *> *names) {
    NSMutableString *s = [NSMutableString string];
    for (NSString *n in names) [s appendFormat:@"%@ %@\n", [n isEqual:kElleKitName] ? kElleKit : sha256([kLibraries stringByAppendingPathComponent:n]), n];
    return s;
}

// Puts the kept files back. The main program goes last in both directions, so its state tells whether a swap finished.
static void putBack(const App &a, NSDictionary *record) {
    NSString *originals = [recordFolder(a.identifier) stringByAppendingPathComponent:@"originals"];
    for (NSString *rel in record[@"files"]) @autoreleasepool {
        NSString *from = [originals stringByAppendingPathComponent:rel]; struct stat st;
        if (stat(from.fileSystemRepresentation, &st)) fail(@"the kept copy of %@ is missing", rel);
        Bytes b = readFile(from);
        writeFile([a.path stringByAppendingPathComponent:rel], b.data(), b.size(), &st);
    }
    setTrusted(a, false);
    if (![record[@"embedded"] count]) return;
    remove([a.path stringByAppendingPathComponent:kEmbedded]);
    rmdir([a.path stringByAppendingPathComponent:kEmbedded.stringByDeletingLastPathComponent].fileSystemRepresentation);     // if nothing else is in it
}
static bool describes(NSDictionary *record, const App &a) { return [a.path isEqual:record[@"path"]] && [a.version isEqual:record[@"version"]]; }

static void patchApp(const App &a) {
    if (a.major < 17) fail(@"%@ supports iOS 16 already", a.name);
    if (a.major >= 26) fail(@"%@ needs iOS %@: iOS 16 cannot open its encryption", a.name, a.minimum);
    switch (conditionOf(a)) {
    case Patched: fail(@"%@ is patched already", a.name);
    case Unreadable: fail(@"%@ cannot be read", a.name);
    case Foreign:
#ifndef ENCORE_TEST                 // the app in test/ is not encrypted
        fail(@"%@ is not as the App Store delivered it", a.name);
#endif
    case Store: break;
    }
    say(@"%@ %@", a.name, a.version);
    // Its program is original but there is a record: an earlier swap was cut off, and some files are already replaced.
    if (NSDictionary *unfinished = recordOf(a.identifier); unfinished && describes(unfinished, a)) putBack(a, unfinished);
    NSString *work = [NSString stringWithFormat:@"%@/encore-patch-%d", kWork, getpid()], *copy = [work stringByAppendingPathComponent:a.path.lastPathComponent];
    remove(work); makeFolder(work); chmod(work.fileSystemRepresentation, 0700);
    try {
        unsigned long long size = 0;
        for (NSString *rel in filesBelow(a.path)) size += [NSFileManager.defaultManager attributesOfItemAtPath:[a.path stringByAppendingPathComponent:rel] error:nil].fileSize;
        struct statfs fs; if (!statfs("/private/var", &fs) && (unsigned long long)fs.f_bavail * fs.f_bsize < size + (300ULL << 20)) fail(@"not enough free space");

        say(@"  decrypting");
        stopApp(a);                         // a running copy would be reused instead of launched
#ifdef ENCORE_TEST
        int status = copyfile(a.path.fileSystemRepresentation, copy.fileSystemRepresentation, nullptr, COPYFILE_ALL | COPYFILE_RECURSIVE);
#else
        NSString *log = [work stringByAppendingPathComponent:@"decrypt.log"];
        int status = run(@[kHelper, @"decrypt", @"--out-dir", a.identifier, a.path, work], log);
#endif
        if (status || !looksLikeMacho([copy stringByAppendingPathComponent:a.executable])) fail(@"decryption failed (%d)", status);

        say(@"  checking what iOS 16 lacks");
        NSString *findings = [work stringByAppendingPathComponent:@"findings.tsv"];
        if (run(@[NSBundle.mainBundle.executablePath, @"probe", copy], findings)) fail(@"the check did not finish");
        Findings found; { std::ifstream in(findings.fileSystemRepresentation); addFindings(found, in); }

        RewriteSettings settings = settingsFrom(kData, kCompat);
        auto exports = encore_cache_exports();
        std::set<std::string> libraries;
        std::vector<Change> changes = rewriteApp(copy, settings, found, *exports, true, kEmbeds ? &libraries : nullptr);
        bool main = false; for (auto &c : changes) main |= [c.path isEqual:a.executable];
        if (!main) fail(@"its program could not be rewritten");

        say(@"  signing %zu files", changes.size());
        NSMutableArray *names = [NSMutableArray array];
        for (auto &c : changes) @autoreleasepool {
            NSString *path = [copy stringByAppendingPathComponent:c.path];
            writeFile(path, c.data.data(), c.data.size(), nullptr); Bytes().swap(c.data);
            if (![c.path isEqual:a.executable]) [names addObject:c.path];
            if (!c.signing.entitlements) continue;
            NSString *plist = [work stringByAppendingPathComponent:@"entitlements.plist"];
            [c.signing.entitlements writeToFile:plist atomically:NO];
            NSString *identifier = c.signing.identifier.length ? c.signing.identifier : c.path.lastPathComponent;
            if (run(@[kSigner, [@"-S" stringByAppendingString:forJailbreak(plist)], @"-Cadhoc", [@"-I" stringByAppendingString:identifier], forJailbreak(path)])) fail(@"cannot sign %@", c.path);
        }

        [names addObject:a.executable];

        // Keep the App Store files, then swap. The record is complete before the first file changes.
        NSString *record = recordFolder(a.identifier), *originals = [record stringByAppendingPathComponent:@"originals"];
        remove(record); makeFolder(originals); chmod(kState.fileSystemRepresentation, 0700);
        for (NSString *rel in names) {
            NSString *to = [originals stringByAppendingPathComponent:rel]; makeFolder(to.stringByDeletingLastPathComponent);
            if (copyfile([a.path stringByAppendingPathComponent:rel].fileSystemRepresentation, to.fileSystemRepresentation, nullptr, COPYFILE_ALL | COPYFILE_CLONE)) fail(@"cannot keep %@: %s", rel, strerror(errno));
        }
        NSMutableArray *embedded = [NSMutableArray array];
        for (auto &l : libraries) [embedded addObject:@(fileName(l).c_str())];
        if (embedded.count) [embedded addObject:kElleKitName];
        [embedded addObjectsFromArray:markersOf(a.identifier)];
        NSDictionary *entry = @{@"path": a.path, @"version": a.version, @"files": names, @"embedded": embedded,
                                @"library": kEmbeds ? digestOf(embedded) : sha256(kCompat), @"date": NSDate.date};
        if (![entry writeToFile:[record stringByAppendingPathComponent:@"record.plist"] atomically:YES]) fail(@"cannot write the record");
        stopApp(a);
        try {
            setTrusted(a, true);
            embed(a, embedded);
            for (NSString *rel in names) @autoreleasepool {
                NSString *to = [a.path stringByAppendingPathComponent:rel]; struct stat st;
                if (stat(to.fileSystemRepresentation, &st)) fail(@"%@ disappeared", rel);
                Bytes b = readFile([copy stringByAppendingPathComponent:rel]);
                writeFile(to, b.data(), b.size(), &st);
            }
        } catch (const std::exception &) { putBack(a, entry); throw; }
        say(@"  done");
    } catch (...) { remove(work); throw; }
    remove(work);
}

static void restoreApp(NSString *identifier) {
    NSDictionary *record = recordOf(identifier);
    if (!record) fail(@"no App Store files kept for %@", identifier);
    App a = findApp(identifier);
    if (!describes(record, a)) { remove(recordFolder(identifier)); fail(@"%@ was reinstalled or updated since; nothing to restore", a.name); }
    stopApp(a);
    putBack(a, record);
    remove(recordFolder(identifier));
    say(@"%@ is back to its App Store files", a.name);
}

static NSString *statePath(NSString *name) { return [kState stringByAppendingPathComponent:name]; }

// An update of the package reaches apps that carry its libraries only when they are copied again.
static void refreshEmbedded(const std::vector<App> &apps) {
    if (!kEmbeds) return;
    for (auto &a : apps) @autoreleasepool {
        NSDictionary *record = recordOf(a.identifier);
        if (![record[@"embedded"] count] || !describes(record, a) || conditionOf(a) != Patched) continue;
        try {
            NSArray *names = record[@"embedded"];
            if (![names containsObject:kGaps]) names = [names arrayByAddingObject:kGaps];       // adapted before 0.2.0-3
            NSString *now = digestOf(names);
            if ([now isEqual:record[@"library"]]) continue;
            embed(a, names);
            NSMutableDictionary *updated = [record mutableCopy]; updated[@"library"] = now; updated[@"embedded"] = names;
            if (![updated writeToFile:[recordFolder(a.identifier) stringByAppendingPathComponent:@"record.plist"] atomically:YES]) fail(@"cannot write the record");
            say(@"%@: libraries updated", a.name);
        } catch (const std::exception &e) { say(@"%@: libraries not updated: %s", a.name, e.what()); }
    }
}

// Patches what the App Store installed or updated since the last run. An app that fails is tried again on later runs
// (the phone may have been locked), three times for each version.
static int automaticPass() {
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:kWork error:nil])        // of a killed run
        if ([name hasPrefix:@"encore-patch-"]) remove([kWork stringByAppendingPathComponent:name]);
    sleep(4);                               // an app is registered shortly after its folder appears
    int patched = 0; auto apps = installedApps();
    refreshEmbedded(apps);
    NSArray *skipped = [NSArray arrayWithContentsOfFile:statePath(@"skip.plist")];
    NSMutableDictionary *failures = [NSMutableDictionary dictionaryWithContentsOfFile:statePath(@"failures.plist")] ?: [NSMutableDictionary dictionary];
    for (auto &a : apps) {
        if (a.major < 17 || a.major >= 26 || [skipped containsObject:a.identifier]) continue;
        NSString *build = [NSString stringWithFormat:@"%@ %@", a.path, a.version];
        NSDictionary *failure = failures[a.identifier]; int tries = [failure[@"build"] isEqual:build] ? [failure[@"tries"] intValue] : 0;
        if (tries >= 3 || conditionOf(a) != Store) continue;
        try { patchApp(a); patched++; [failures removeObjectForKey:a.identifier]; }
        catch (const std::exception &e) {
            say(@"%@: %s", a.name, e.what());
            failures[a.identifier] = @{@"build": build, @"tries": @(tries + 1), @"reason": @(e.what())};
        }
        [failures writeToFile:statePath(@"failures.plist") atomically:YES];
    }
    // Forget the files of apps that are gone.
    NSMutableSet *present = [NSMutableSet set]; for (auto &a : apps) [present addObject:a.identifier];
    if (present.count) for (NSString *identifier in [NSFileManager.defaultManager contentsOfDirectoryAtPath:statePath(@"apps") error:nil])
        if (![present containsObject:identifier]) remove(recordFolder(identifier));
    return patched;
}
// Another app may have arrived during the pass, which launchd does not report again.
static int automatic() { while (automaticPass()) {} return 0; }

static int restoreAll() {
    int failed = 0;
    for (NSString *identifier in [NSFileManager.defaultManager contentsOfDirectoryAtPath:statePath(@"apps") error:nil]) {
        try { restoreApp(identifier); } catch (const std::exception &e) { say(@"%@: %s", identifier, e.what()); failed = 1; }
    }
    return failed;
}

static void setSkipped(NSString *identifier, bool skipped) {
    NSString *path = statePath(@"skip.plist");
    NSMutableArray *list = [NSMutableArray arrayWithContentsOfFile:path] ?: [NSMutableArray array];
    [list removeObject:identifier]; if (skipped) [list addObject:identifier];
    makeFolder(kState); [list writeToFile:path atomically:YES];
}

static int lockState() {                    // one run at a time
    makeFolder(kState); chmod(kState.fileSystemRepresentation, 0700);
    int fd = open([kState stringByAppendingPathComponent:@"lock"].fileSystemRepresentation, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (fd < 0 || flock(fd, LOCK_EX)) fail(@"cannot lock %@ (run as root)", kState);
    return fd;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments; (void)argv;
        raiseMemoryLimit(getpid());
        NSString *command = argc > 1 ? args[1] : @"";
        try {
            findPaths();
            if ([command isEqual:@"list"]) {
                for (auto &a : installedApps()) {
                    if (a.major < 17) continue;
                    Condition c = conditionOf(a);
                    say(@"%-28s %-38s iOS %-6s %s", a.name.UTF8String, a.identifier.UTF8String, a.minimum.UTF8String,
                        a.major >= 26 ? "cannot run" : c == Store ? "not patched" : c == Patched ? (recordOf(a.identifier) ? "patched" : "patched elsewhere") : "changed by something else");
                }
                return 0;
            }
            if ([command isEqual:@"probe"] && argc == 3) return probe(args[2]);
            if ([command isEqual:@"patch"] && argc == 3) { int l = lockState(); setSkipped(args[2], false); patchApp(findApp(args[2])); close(l); return 0; }
            if ([command isEqual:@"restore"] && argc == 3) { int l = lockState(); restoreApp(args[2]); setSkipped(args[2], true); close(l); return 0; }
            if ([command isEqual:@"restore-all"] && argc == 2) { int l = lockState(), r = restoreAll(); close(l); return r; }
            if ([command isEqual:@"auto"] && argc == 2) { int l = lockState(), r = automatic(); close(l); return r; }
            if ([command isEqual:@"metallib"] && argc == 4) {
                MetallibResult r = encore_retarget_metallib(readFile(args[2]));
                say(@"%d converted, %d left", r.converted, r.failed); for (auto &w : r.reasons) say(@"  %s", w.c_str());
                if (!r.data.empty()) writeFile(args[3], r.data.data(), r.data.size(), nullptr);
                return 0;
            }
            if ([command isEqual:@"rewrite"] && argc >= 6) {
                RewriteSettings settings = settingsFrom(args[4], args[5]); Findings found; NSString *tbds = nil, *embed = nil;
                for (int i = 6; i + 1 < argc; i += 2) {
                    if ([args[i] isEqual:@"--tbds"]) tbds = args[i + 1];
                    if ([args[i] isEqual:@"--embed"]) embed = args[i + 1];
                    if ([args[i] isEqual:@"--findings"]) { std::ifstream in(args[i + 1].fileSystemRepresentation); if (!in) fail(@"missing %@", args[i + 1]); addFindings(found, in); }
                }
                auto exports = tbds ? encore_tbd_exports(tbds.fileSystemRepresentation) : encore_cache_exports();
                std::set<std::string> libraries;
                auto changes = rewriteApp(args[2], settings, found, *exports, true, embed ? &libraries : nullptr);
                for (auto &l : libraries) {
                    NSString *name = @(fileName(l).c_str()), *to = [[args[3] stringByAppendingPathComponent:kEmbedded] stringByAppendingPathComponent:name];
                    makeFolder(to.stringByDeletingLastPathComponent);
                    Bytes b = readFile([embed stringByAppendingPathComponent:name]); writeFile(to, b.data(), b.size(), nullptr);
                }
                for (auto &c : changes) {
                    NSString *to = [args[3] stringByAppendingPathComponent:c.path]; makeFolder(to.stringByDeletingLastPathComponent);
                    writeFile(to, c.data.data(), c.data.size(), nullptr);
                }
                return 0;
            }
        } catch (const std::exception &e) {
            fprintf(stderr, "encore-patch: %s\n", e.what());
            return 1;
        }
        fprintf(stderr, "usage: encore-patch list | patch <bundle id> | restore <bundle id> | auto\n");
        return 2;
    }
}
