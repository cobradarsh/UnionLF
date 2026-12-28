/*  MudraStore.m — the notification history: one SQLite file with a word index, a limit on entries and on days.

    Written by SpringBoard in batches (Tweak.m), read by the Smriti app. WAL mode, so reading never waits; the
    write-ahead file is folded in at 128 pages, and freed pages are given back, so the file does not grow for ever.   */

#import "Mudra.h"
#import <sqlite3.h>
#import <sys/stat.h>

@implementation SmritiEntry
@end

static NSString *SmritiFile(NSString *end) { return [KitDataFile(@"history.db") stringByAppendingString:end]; }

@implementation SmritiStore {
    sqlite3 *_db;
    BOOL _write, _damaged;                                     // _damaged: SQLite says so, it is not only busy or the disk full
}

- (void)failed:(int)code { if ((code & 0xff) == SQLITE_CORRUPT || (code & 0xff) == SQLITE_NOTADB) _damaged = YES; }

- (BOOL)run:(NSString *)sql {
    char *error = NULL;
    int rc = sqlite3_exec(_db, sql.UTF8String, NULL, NULL, &error);
    if (rc == SQLITE_OK) return YES;
    [self failed:rc];
    KitLog(@"history: %s", error ?: "?");
    sqlite3_free(error);
    return NO;
}

- (BOOL)openAt:(NSString *)path {
    int flags = (_write ? SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE : SQLITE_OPEN_READWRITE) | SQLITE_OPEN_NOMUTEX;
    int rc = sqlite3_open_v2(path.fileSystemRepresentation, &_db, flags, NULL);
    if (rc != SQLITE_OK) { [self failed:rc]; [self close]; return NO; }
    sqlite3_busy_timeout(_db, 2000);
    if (!_write) return [self number:@"SELECT count(*) FROM sqlite_master WHERE name = 'note'"] == 1;
    BOOL ok = [self run:@"PRAGMA auto_vacuum = INCREMENTAL; PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA wal_autocheckpoint = 128; PRAGMA journal_size_limit = 1048576;"]
        && [self run:@"CREATE TABLE IF NOT EXISTS note (id INTEGER PRIMARY KEY, at REAL NOT NULL, app TEXT NOT NULL, title TEXT NOT NULL, sub TEXT NOT NULL, body TEXT NOT NULL,"
                      " key INTEGER NOT NULL, sent REAL NOT NULL);"
                      "CREATE INDEX IF NOT EXISTS note_app ON note (app, id);"
                      "CREATE INDEX IF NOT EXISTS note_key ON note (key);"
                      "CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5 (title, sub, body, content = 'note', content_rowid = 'id', tokenize = \"unicode61 remove_diacritics 2\", prefix = '2 3');"
                      "CREATE TRIGGER IF NOT EXISTS note_in AFTER INSERT ON note BEGIN INSERT INTO words (rowid, title, sub, body) VALUES (new.id, new.title, new.sub, new.body); END;"
                      "CREATE TRIGGER IF NOT EXISTS note_out AFTER DELETE ON note BEGIN INSERT INTO words (words, rowid, title, sub, body) VALUES ('delete', old.id, old.title, old.sub, old.body); END;"];
    if (ok) for (NSString *end in @[ @"", @"-wal", @"-shm" ]) chmod([path stringByAppendingString:end].fileSystemRepresentation, 0600);
    return ok;
}

- (instancetype)initForWriting:(BOOL)write {
    if (!(self = [super init])) return nil;
    _write = write;
    if ([self openAt:SmritiFile(@"")]) return self;
    if (write && _damaged && [self beginAnew]) return self;
    [self close];
    return nil;
}

- (BOOL)beginAnew {
    KitLog(@"history: the file is damaged and is put aside");
    [self close];
    _damaged = NO;
    for (NSString *end in @[ @"-wal", @"-shm" ]) unlink(SmritiFile(end).fileSystemRepresentation);
    rename(SmritiFile(@"").fileSystemRepresentation, SmritiFile(@".broken").fileSystemRepresentation);
    return [self openAt:SmritiFile(@"")];
}

- (void)close {
    if (_db) sqlite3_close_v2(_db);
    _db = NULL;
}

- (void)dealloc { [self close]; }

// Runs one statement; `each` is called for every row it gives.
- (BOOL)ask:(NSString *)sql with:(NSArray *)values each:(void (^)(sqlite3_stmt *st))each {
    sqlite3_stmt *st = NULL;
    if (!_db || sqlite3_prepare_v2(_db, sql.UTF8String, -1, &st, NULL) != SQLITE_OK) {
        if (_db) [self failed:sqlite3_errcode(_db)];
        KitLog(@"history: %s", _db ? sqlite3_errmsg(_db) : "closed");
        return NO;
    }
    int at = 0;
    for (id v in values) {
        at++;
        if ([v isKindOfClass:NSString.class]) sqlite3_bind_text(st, at, KitWhole(v).UTF8String ?: "", -1, SQLITE_TRANSIENT);
        else if (CFNumberIsFloatType((__bridge CFNumberRef)v)) sqlite3_bind_double(st, at, [v doubleValue]);
        else sqlite3_bind_int64(st, at, [v longLongValue]);
    }
    int rc;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) if (each) each(st);
    if (rc != SQLITE_DONE) { [self failed:rc]; KitLog(@"history: %s", sqlite3_errmsg(_db)); }
    sqlite3_finalize(st);
    return rc == SQLITE_DONE;
}

- (long long)number:(NSString *)sql {
    __block long long n = -1;
    [self ask:sql with:@[] each:^(sqlite3_stmt *st) { n = sqlite3_column_int64(st, 0); }];
    return n;
}

- (NSInteger)count { return (NSInteger)MAX(0, [self number:@"SELECT count(*) FROM note"]); }

- (BOOL)add:(NSArray<SmritiEntry *> *)entries most:(NSInteger)most days:(NSInteger)days {
    if ([self addAll:entries most:most days:days]) return YES;
    return _damaged && _write && [self beginAnew] && [self addAll:entries most:most days:days];
}

// After a respring iOS hands out again what is still in Notification Centre, and late enough to be taken for new when the phone
// is busy. A number made of the app, iOS's name for the notification and its text (codes as dots) tells; the name is not saved.
static long long SmritiKey(SmritiEntry *e) {
    if (!e.ident) return 0;
    uint64_t h = 14695981039346656037ULL;                      // FNV-1a
    for (NSString *part in @[ e.app ?: @"", e.ident, e.title ?: @"", e.subtitle ?: @"", e.body ?: @"" ]) {
        for (const char *c = KitWhole(part).UTF8String ?: ""; *c; c++) h = (h ^ (uint8_t)*c) * 1099511628211ULL;
        h = (h ^ 0xff) * 1099511628211ULL;                     // between two parts: no letter has this byte
    }
    return (long long)(h >> 1) | 1;                            // 0 means: not known
}

- (BOOL)addAll:(NSArray<SmritiEntry *> *)entries most:(NSInteger)most days:(NSInteger)days {
    if (![self run:@"BEGIN IMMEDIATE"]) return NO;
    NSUInteger lost = 0;                                       // one that cannot be saved does not cost the others
    for (SmritiEntry *e in entries) {
        if ([self ask:@"INSERT INTO note (at, app, title, sub, body, key, sent) SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7"
                       " WHERE ?6 = 0 OR NOT EXISTS (SELECT 1 FROM note WHERE key = ?6 AND abs(sent - ?7) < 600)"
                 with:@[ @(e.when), e.app ?: @"", e.title ?: @"", e.subtitle ?: @"", e.body ?: @"", @(SmritiKey(e)), @(e.sent) ] each:nil]) continue;
        lost++;
        if (_damaged || sqlite3_get_autocommit(_db)) break;    // SQLite has given up the whole transaction
    }
    BOOL ok = !_damaged && !sqlite3_get_autocommit(_db) && (lost == 0 || lost < entries.count);
    if (lost) KitLog(@"history: %lu of %lu cannot be saved", (unsigned long)lost, (unsigned long)entries.count);
    ok = ok && [self ask:@"DELETE FROM note WHERE at < ?" with:@[ @(KitNow() - days * 86400.0) ] each:nil];
    ok = ok && [self ask:@"DELETE FROM note WHERE id <= (SELECT id FROM note ORDER BY id DESC LIMIT 1 OFFSET ?)" with:@[ @(MAX(1, most)) ] each:nil];
    if (!ok && sqlite3_get_autocommit(_db)) return NO;         // rolled back already
    if (![self run:ok ? @"COMMIT" : @"ROLLBACK"]) { if (ok && !sqlite3_get_autocommit(_db)) [self run:@"ROLLBACK"]; return NO; }
    if (ok && [self number:@"PRAGMA freelist_count"] > 64) [self run:@"PRAGMA incremental_vacuum(64)"];
    return ok;
}

static NSString *const kColumns = @"SELECT note.id, note.at, note.app, note.title, note.sub, note.body FROM note";

- (NSArray<SmritiEntry *> *)search:(NSString *)words app:(NSString *)app before:(long long)row limit:(NSInteger)limit {
    // every word as the start of a word: "lun 1150" -> "lun"* "1150"*
    NSMutableArray<NSString *> *asked = [NSMutableArray array];
    NSMutableCharacterSet *letters = [NSMutableCharacterSet alphanumericCharacterSet];
    [letters formUnionWithCharacterSet:NSCharacterSet.nonBaseCharacterSet];
    for (NSString *w in [words componentsSeparatedByCharactersInSet:letters.invertedSet]) if (w.length) [asked addObject:[NSString stringWithFormat:@"\"%@\"*", w]];
    NSMutableString *sql = [kColumns mutableCopy];
    NSMutableArray *values = [NSMutableArray array], *where = [NSMutableArray array];
    if (asked.count) {
        [sql appendString:@" JOIN words ON words.rowid = note.id"];
        [where addObject:@"words MATCH ?"];
        [values addObject:[asked componentsJoinedByString:@" "]];
    }
    if (app.length) { [where addObject:@"note.app = ?"]; [values addObject:app]; }
    for (NSString *h in _hidden) { [where addObject:@"note.app <> ?"]; [values addObject:h]; }
    if (row > 0) { [where addObject:@"note.id < ?"]; [values addObject:@(row)]; }
    if (where.count) [sql appendFormat:@" WHERE %@", [where componentsJoinedByString:@" AND "]];
    [sql appendFormat:@" ORDER BY note.id DESC LIMIT %ld", (long)MAX(1, limit)];
    NSMutableArray<SmritiEntry *> *out = [NSMutableArray array];
    [self ask:sql with:values each:^(sqlite3_stmt *st) {
        SmritiEntry *e = [SmritiEntry new];
        NSString *(^text)(int) = ^NSString *(int c) { const char *t = (const char *)sqlite3_column_text(st, c); return t ? @(t) ?: @"" : @""; };
        e.row = sqlite3_column_int64(st, 0);
        e.when = sqlite3_column_double(st, 1);
        e.app = text(2); e.title = text(3); e.subtitle = text(4); e.body = text(5);
        [out addObject:e];
    }];
    return out;
}

- (NSArray<NSArray *> *)apps {
    NSMutableArray *out = [NSMutableArray array];
    [self ask:@"SELECT app, count(*) AS n FROM note GROUP BY app ORDER BY n DESC, app" with:@[] each:^(sqlite3_stmt *st) {
        const char *t = (const char *)sqlite3_column_text(st, 0);
        NSString *app = t ? @(t) : nil;
        if (app && ![self->_hidden containsObject:app]) [out addObject:@[ app, @(sqlite3_column_int64(st, 1)) ]];
    }];
    return out;
}

- (BOOL)removeRows:(NSArray<NSNumber *> *)rows {
    BOOL ok = [self run:@"BEGIN IMMEDIATE"];
    for (NSNumber *n in rows) ok = ok && [self ask:@"DELETE FROM note WHERE id = ?" with:@[ n ] each:nil];
    return [self run:ok ? @"COMMIT" : @"ROLLBACK"] && ok;
}

- (BOOL)removeApp:(NSString *)app { return [self ask:@"DELETE FROM note WHERE app = ?" with:@[ app ] each:nil]; }

- (BOOL)removeAll {
    unlink(SmritiFile(@".broken").fileSystemRepresentation);
    // the word index keeps deleted words until it is rebuilt: rebuild it, and overwrite the pages
    return [self run:@"PRAGMA secure_delete = ON; DELETE FROM note; INSERT INTO words (words) VALUES ('rebuild'); PRAGMA secure_delete = OFF; PRAGMA wal_checkpoint(TRUNCATE); PRAGMA incremental_vacuum;"];
}

@end
