#!/usr/bin/env python3
"""Logic tests for Wingman. Each function mirrors the Objective-C code 1:1.

  1. settings merge  (WMSettings reload / setValue)   - "my choice keeps resetting"
  2. reply parsing   (WMAPIClient _parseReplies / _humanize)
  3. DeepSeek URLs   (WMSettings deepseekBaseURL)
  4. OCR ignore rules + banner block (WMOCR)
"""
import re, json, sys, os

FAIL = 0
def check(name, got, want):
    global FAIL
    ok = got == want
    FAIL += (not ok)
    print(f"  {'PASS' if ok else 'FAIL'}  {name}" + ("" if ok else f"\n        got  {got!r}\n        want {want!r}"))

# ───────────────────────── 1. settings ─────────────────────────
class Device:
    """global_store = what Settings / cfprefs holds.
    can_read / can_write = what the app sandbox allows for the global store."""
    def __init__(self, can_read, can_write, global_store=None):
        self.can_read, self.can_write = can_read, can_write
        self.global_store = dict(global_store or {})
        self.local = {}          # this app's own NSUserDefaults

    def read_global(self):
        return dict(self.global_store) if self.can_read else {}

    def reload(self):
        g = self.read_global()
        merged = dict(g)
        for k, entry in self.local.items():
            if isinstance(entry, dict) and "v" in entry:
                v, seen = entry["v"], entry.get("g")
            else:
                v, seen = entry, g.get(k)
            now = g.get(k)
            if (now is None and seen is None) or now == seen or now is None:
                merged[k] = v
        self.prefs, self.glob = merged, g

    def set_value(self, k, v):
        wrote = False
        if self.can_write:
            self.global_store[k] = v; wrote = True
        self.reload()
        back = self.glob.get(k)
        landed = wrote and back == v
        self.local[k] = {"v": v, "g": back} if back is not None else {"v": v}
        self.reload()
        return landed

    def settings_app_sets(self, k, v):      # you edit it in the Settings app
        self.global_store[k] = v

    def provider(self):
        self.reload()
        return "DeepSeek" if self.prefs.get("apiProvider", 0) == 1 else "Claude"

print("1. Remembering Claude vs DeepSeek")
for label, r, w in [("sandbox blocks read+write", False, False),
                    ("read allowed, write blocked", True, False),
                    ("read+write allowed", True, True)]:
    d = Device(r, w, {"apiProvider": 0})          # Settings says Claude
    d.set_value("apiProvider", 1)                 # you pick DeepSeek in Wingman
    check(f"[{label}] pick DeepSeek, reopen -> DeepSeek", d.provider(), "DeepSeek")
    d.set_value("apiProvider", 0)                 # pick Claude again
    check(f"[{label}] pick Claude, reopen -> Claude", d.provider(), "Claude")
    d.set_value("apiProvider", 1)
    for _ in range(3): d.reload()                 # app relaunches, sheet reopens
    check(f"[{label}] survives repeated reopen", d.provider(), "DeepSeek")

print("\n   Settings edits made AFTER a Wingman choice should win")
d = Device(True, False, {"apiProvider": 0})
d.set_value("apiProvider", 1)                     # Wingman: DeepSeek (app-only)
d.settings_app_sets("apiProvider", 0)             # unchanged value -> still DeepSeek
check("Settings re-saving the same old value doesn't steal it", d.provider(), "DeepSeek")
d = Device(True, False, {"claudeModel": "old-model"})
d.set_value("claudeModel", "picked-in-wingman")
d.reload(); check("model picked in Wingman wins", d.prefs["claudeModel"], "picked-in-wingman")
d.settings_app_sets("claudeModel", "typed-in-settings")
d.reload(); check("later Settings edit wins over it", d.prefs["claudeModel"], "typed-in-settings")

print("\n   Keys")
d = Device(False, False, {})
d.set_value("claudeAPIKey", "sk-ant-xyz")
d.reload(); check("key saved in Wingman is found when sandbox blocks Settings", d.prefs.get("claudeAPIKey"), "sk-ant-xyz")
d = Device(True, True, {})
check("set_value reports 'saved for all apps' when write lands", d.set_value("deepseekAPIKey", "sk-1"), True)
d = Device(True, False, {})
check("set_value reports 'this app only' when write blocked", d.set_value("deepseekAPIKey", "sk-1"), False)

print("\n   Legacy local format (1.5.0 stored plain values)")
d = Device(False, False, {}); d.local["claudeAPIKey"] = "sk-old"
d.reload(); check("old plain value still read", d.prefs.get("claudeAPIKey"), "sk-old")

# ───────────────────────── 2. reply parsing ─────────────────────────
def humanize(s):
    t = s.strip()
    t = t.replace(" — ", ", ").replace("—", ", ").replace(" – ", ", ").replace("–", "-")
    if len(t) >= 2 and t.startswith('"') and t.endswith('"'): t = t[1:-1]
    return t

def parse_replies(raw, n=3):
    if not raw: return []
    out, obj = [], None
    a, b = raw.find("{"), raw.rfind("}")
    if a != -1 and b > a:
        try:
            obj = json.loads(raw[a:b+1])
            if isinstance(obj, dict): obj = obj.get("replies")
        except Exception: obj = None
    if not isinstance(obj, list):
        a, b = raw.find("["), raw.rfind("]")
        if a != -1 and b > a:
            try: obj = json.loads(raw[a:b+1])
            except Exception: obj = None
    if isinstance(obj, list):
        out = [r for r in obj if isinstance(r, str)]
    else:
        for line in raw.splitlines():
            t = line.strip("0123456789.)-*\"' \t")
            if len(t) > 1: out.append(t)
    clean = []
    for r in out:
        t = humanize(r)
        if t: clean.append(t)
        if len(clean) == n: break
    return clean

print("\n2. Reading the AI's 3 replies")
check("plain JSON", parse_replies('{"replies":["a b","c d","e f"]}'), ["a b","c d","e f"])
check("JSON in a ```json fence", parse_replies('```json\n{"replies": ["x", "y", "z"]}\n```'), ["x","y","z"])
check("text before JSON (web search)", parse_replies('I searched.\n{"replies":["one","two","three"]}'), ["one","two","three"])
check("em dash removed", parse_replies('{"replies":["yeah — sure","b","c"]}')[0], "yeah, sure")
check("bare array", parse_replies('["p","q","r"]'), ["p","q","r"])
check("numbered list fallback", parse_replies('1. Hey there\n2. Sure thing\n3. Lol ok'), ["Hey there","Sure thing","Lol ok"])
check("more than 3 -> first 3", parse_replies('{"replies":["1a","2b","3c","4d"]}'), ["1a","2b","3c"])
check("Hinglish + emoji kept", parse_replies('{"replies":["Arre yaar 😂 chill kar"]}'), ["Arre yaar 😂 chill kar"])
check("empty -> none", parse_replies(""), [])

# ───────────────────────── 3. DeepSeek URLs ─────────────────────────
def ds_base(b):
    b = (b or "").strip() or "https://api.deepseek.com"
    if not b.startswith(("http://", "https://")): b = "https://" + b
    b = b.rstrip("/")
    if b.endswith("/chat/completions"): b = b[:-len("/chat/completions")]
    return b.rstrip("/")

print("\n3. DeepSeek address handling")
for typed, want in [("https://api.deepseek.com", "https://api.deepseek.com"),
                    ("api.deepseek.com", "https://api.deepseek.com"),
                    ("https://api.deepseek.com/", "https://api.deepseek.com"),
                    ("https://api.deepseek.com/chat/completions", "https://api.deepseek.com"),
                    ("https://api.deepseek.com/v1", "https://api.deepseek.com/v1"),
                    ("", "https://api.deepseek.com")]:
    check(f"{typed!r:44} -> {want}", ds_base(typed), want)

# ───────────────────────── 4. OCR rules ─────────────────────────
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "WMOCR.m")).read()
blk = src[src.index("phrases = @["):src.index("];", src.index("phrases = @["))]
phrases = re.findall(r'@"([^"]+)"', blk)
mon = "(jan|january|feb|february|mar|march|apr|april|may|jun|june|jul|july|aug|august|sep|sept|september|oct|october|nov|november|dec|december)"
date = re.compile(rf"^(today|yesterday|monday|tuesday|wednesday|thursday|friday|saturday|sunday|(mon|tue|wed|thu|fri|sat|sun)[a-z]*,? \d{{1,2}} {mon}( \d{{4}})?|\d{{1,2}} {mon}( \d{{4}})?|{mon} \d{{1,2}},?( \d{{4}})?|\d{{1,2}}/\d{{1,2}}/\d{{2,4}}|\d{{1,2}}:\d{{2}}( ?(am|pm))?)$")
def notice(l):
    l = l.lower().strip()
    return (not l) or any(p in l for p in phrases) or bool(date.match(l))

print("\n4. Chat reading: notices dropped, messages kept")
for t, want in [("🔒 Messages and calls are now end-to-end", True),
                ("encrypted. Only people in this chat can read, listen", True),
                ("to, or share them. Learn more.", True),
                ("Messages and calls are end-to-end encrypted. No one outside of this chat", True),
                ("Waiting for this message. This may take a while.", True),
                ("This message was deleted", True), ("Today", True), ("Sat, 17 Oct", True),
                ("1.32 I got deposited in my account from zerodha", False),
                ("That's why action is necessary against him", False),
                ("5 marks", False), ("may be later", False), ("10 minutes", False), ("Lmk", False)]:
    check(f"{'drop' if want else 'keep'}: {t[:52]}", notice(t), want)

# ───────────────────────── 5. lock screen / Notification Centre ─────────────────────────
class SheetUnderCover:
    """WPSheet's window while the lock screen, Notification Centre or Control Centre lies over the app:
    setCovered:, presentGlobally, _coverGone, _checkHostApp, _close, dismissForAppend, reshowAfterAppend."""
    def __init__(self, front):
        self.window = None            # None, "shown" or "hidden"
        self.covered = self.cover_hid = False
        self.front = front            # the app SpringBoard reports in front (it stays put under a cover)
        self.host = None; self.misses = 0
    def _show_after_cover(self):
        self.cover_hid = False
        if self.window is not None: self.window = "shown"
    def present(self):
        self.window = "hidden" if self.covered else "shown"
        self.cover_hid = self.covered
        self.host = self.front; self.misses = 0
    def set_covered(self, covered):
        if covered == self.covered: return
        self.covered = covered
        if self.window is None: self.cover_hid = False; return
        if covered:
            if self.window == "hidden": return
            self.window = "hidden"; self.cover_hid = True; return
        if not self.cover_hid: return
        if self.host and self.front != self.host: return      # _coverGone: the host check decides
        self._show_after_cover()
    def check_host(self):                                     # every 0.3 s
        if self.window is None or not self.host: return
        if self.front == self.host:
            self.misses = 0
            if self.cover_hid and not self.covered: self._show_after_cover()
            return
        self.misses += 1
        if self.misses >= 2: self.close()
    def close(self): self.window = None; self.cover_hid = False
    def dismiss_for_append(self): self.window = "hidden"; self.cover_hid = False
    def reshow_after_append(self):
        if self.covered: self.cover_hid = True
        else: self.window = "shown"

print("\n5. Reply sheet under the lock screen / Notification Centre")
s = SheetUnderCover("whatsapp"); s.present(); s.set_covered(True)
check("locked with the sheet open: hidden", s.window, "hidden")
s.check_host(); s.check_host(); s.check_host()
check("still there (hidden) while locked", s.window, "hidden")
s.set_covered(False)
check("unlocked back into the app: shown again", s.window, "shown")

s = SheetUnderCover("hinge"); s.set_covered(True); s.present()
check("capture ended by the lock screen: sheet opens hidden", s.window, "hidden")
s.set_covered(False)
check("... and appears when the cover has gone", s.window, "shown")

s = SheetUnderCover("hinge"); s.present(); s.dismiss_for_append(); s.set_covered(True); s.set_covered(False)
check("waiting for another screen: a cover coming and going doesn't bring it back", s.window, "hidden")
s.set_covered(True); s.reshow_after_append()
check("screen added while covered: stays hidden", s.window, "hidden")
s.set_covered(False)
check("... shown once the cover has gone", s.window, "shown")

s = SheetUnderCover("whatsapp"); s.present(); s.set_covered(True); s.front = "instagram"; s.set_covered(False)
check("cover lifts onto another app: not shown", s.window, "hidden")
s.check_host(); s.check_host()
check("... and closed by the host check", s.window, None)

s = SheetUnderCover("whatsapp"); s.present(); s.set_covered(True); s.front = None; s.set_covered(False)
check("one odd answer as the cover lifts: not shown yet", s.window, "hidden")
s.front = "whatsapp"; s.check_host()
check("... shown by the next host check", s.window, "shown")

s = SheetUnderCover("whatsapp"); s.present(); s.set_covered(True); s.close(); s.set_covered(False)
check("closed while covered: nothing comes back", (s.window, s.cover_hid), (None, False))

s = SheetUnderCover(None); s.present(); s.set_covered(True); s.set_covered(False)
check("opened over no app we can name: shown again straight away", s.window, "shown")

# ───────────────────────── 6. the stock app shows the same vibes as the tweak ─────────────────────────
print("\n6. Stock iPhone app: vibe list matches the tweak")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
def _read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f: return f.read()
_sheet, _vibes, _header = _read("WPSheet.m"), _read("stock/Shared/WAVibes.m"), _read("Wingman.h")
_a, _b = _sheet.index("static WMReplyMode const kWPDatingModes[]"), _sheet.index("static UIWindow *gWPWindow;")
_c, _d = _vibes.index("copied from WPSheet.m: begin"), _vibes.index("// ── copied from WPSheet.m: end")
_want = _sheet[_a:_b].strip()
_got = _vibes[_c:_d].split("\n", 1)[1].strip()
check("WAVibes.m carries WPSheet.m's lists unchanged (python stock/tools/gen_vibes.py . to refresh)", _got == _want, True)
def _modes(name):
    body = re.search(r"static WMReplyMode const " + name + r"\[\] = \{(.*?)\};", _want, re.S).group(1)
    return re.findall(r"WMReplyMode[A-Za-z]+", body)
_enum = re.search(r"typedef NS_ENUM\(NSInteger, WMReplyMode\) \{(.*?)\}", _header, re.S).group(1)
_all = [m for m in re.findall(r"WMReplyMode[A-Za-z]+", _enum) if m != "WMReplyModeCount"]
_listed = _modes("kWPDatingModes") + _modes("kWPGeneralModes")
check("every vibe in Wingman.h is on the keyboard exactly once", sorted(_listed), sorted(_all))
_pv = re.search(r'MARKETING_VERSION: "(.*?)"', _read("stock/project.yml")).group(1)
_hv = re.search(r'#define WA_VERSION @"(.*?)"', _read("stock/Shared/WAShared.h")).group(1)
check("stock app version is the same in project.yml and WAShared.h", _pv, _hv)

# ───────────────────────── 6b. stock screenshot validation ─────────────────────────
print("\n6b. Stock iPhone app: blank screenshots fail closed")
def blank_verdict(pixels, side=48):
    """The fixed-sample decision in +[WAShots validationProblemForImage:]."""
    buckets = [0] * 512
    total = total2 = edge_total = 0.0
    low, high, edge_count = 255.0, 0.0, 0
    for y in range(side):
        for x in range(side):
            r, g, b = pixels[y * side + x]
            lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            total += lum; total2 += lum * lum
            low, high = min(low, lum), max(high, lum)
            buckets[((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5)] += 1
            for q in ((y * side + x + 1) if x + 1 < side else None,
                      ((y + 1) * side + x) if y + 1 < side else None):
                if q is None: continue
                qr, qg, qb = pixels[q]
                edge_total += abs(lum - (0.2126 * qr + 0.7152 * qg + 0.0722 * qb)); edge_count += 1
    n = side * side
    mean = total / n
    variance = max(0, total2 / n - mean * mean)
    edge_mean = edge_total / edge_count if edge_count else 0
    return (high - low < 18 and variance < 40 and edge_mean < 1.5) or (max(buckets) / n > 0.985 and edge_mean < 1.0)

check("solid white is blank", blank_verdict([(255, 255, 255)] * (48 * 48)), True)
check("solid black is blank", blank_verdict([(0, 0, 0)] * (48 * 48)), True)
_almost_white = [(255, 255, 255)] * (48 * 48)
_almost_white[:8] = [(240, 240, 240)] * 8
check("a nearly solid protected capture is blank", blank_verdict(_almost_white), True)
check("a two-tone chat is not blank", blank_verdict([(255, 255, 255)] * (48 * 24) + [(35, 35, 40)] * (48 * 24)), False)
_gradient = [(x * 5, x * 5, x * 5) for y in range(48) for x in range(48)]
check("a shaded profile photo is not blank", blank_verdict(_gradient), False)
_shotsrc, _panel, _engine = _read("stock/Shared/WAShots.m"), _read("stock/Shared/WAPanel.m"), _read("stock/Shared/WAEngine.m")
check("Photos loads request the current original and ignore degraded results",
      ("PHImageRequestOptionsVersionCurrent" in _shotsrc, "PHImageResultIsDegradedKey" in _shotsrc), (True, True))
check("the cropped image is validated too",
      _panel.index("withoutBottom:share") < _panel.index("validationProblemForImage:img]"), True)
check("a blank newest screenshot never falls back to an older chat",
      "if (!frames.count || newest.loadProblem.length)" in _panel, True)
check("the engine rejects a blank frame before OCR or the API",
      _engine.index("validationProblemForImage:frame") < _engine.index("generateRepliesWithProvider"), True)

# ───────────────────────── 6c. stock build for the newest iPhones ─────────────────────────
print("\n6c. Stock iPhone app: the build for the phone")
_proj, _build, _flow = _read("stock/project.yml"), _read("stock/build.sh"), _read(".github/workflows/stock.yml")
check("the app and the keyboard both ask for 120 Hz on ProMotion screens",
      _proj.count("CADisableMinimumFrameDurationOnPhone: true"), 2)
check("the phone build is optimised for size with unused code removed",
      all(k in _proj for k in ("GCC_OPTIMIZATION_LEVEL: s", 'LLVM_LTO: "YES"', "DEAD_CODE_STRIPPING: YES")), True)
check("the binaries are stripped before they are signed, and the symbols are kept beside the build",
      _build.index("out/dsym") < _build.index("xcrun strip") < _build.index("codesign -f -s -"), True)
check("the Simulator self-test runs the Release build", "-configuration Debug" in _build, False)
check("still installs on iOS 16", 'iOS: "16.0"' in _proj, True)
check("the self-test's made-up chat stays out of the phone app",
      '"EXCLUDED_SOURCE_FILE_NAMES[sdk=iphoneos*]": sample-chat.png' in _proj, True)
_self = _read("stock/selftest.sh")
check("the self-test looks for a Pro Max before any other iPhone, and a folding one last",
      ("${WA_SIM_DEVICE:-Pro Max}" in _self, _self.index("want in n") < _self.index('"Duo" not in n')), (True, True))
check("the build machine has the iOS 27 SDK", "'xcode-27'" in _flow, True)
def panel_height(w, h):
    """+[WAPanel preferredHeight] for a screen of w x h points."""
    return 372 if (h >= 926 and h > w) else 324
check("the keyboard height rule is the one in WAPanel.m",
      "(s.height >= 926 && s.height > s.width) ? 372 : 324" in _panel, True)
check("Pro Max and Plus screens get the taller keyboard",
      [panel_height(440, 956), panel_height(430, 932), panel_height(428, 926)], [372, 372, 372])
check("smaller iPhones and a phone on its side keep 324",
      [panel_height(402, 874), panel_height(393, 852), panel_height(375, 667), panel_height(956, 440)], [324] * 4)
_home, _store = _read("stock/App/WAHomeVC.m"), _read("stock/Shared/WAStore.m")
check("the app says so when a signing tool removed its keyboard",
      ("This copy of Wingman has no keyboard inside" in _home, "_missingNote.hidden = inside" in _home,
       "com.apple.keyboard-service" in _store), (True, True, True))
check("the status text names the profile the app, the keyboard and the screen capture were signed with",
      _home.count("signingNoteForBundle:"), 3)
# stock 1.0.7: the keyboard's camera button, fed by a screen broadcast the user starts
_cap, _bc = _read("stock/Shared/WACapture.m"), _read("stock/Broadcast/WABroadcastHandler.m")
check("the broadcast keeps one frame in memory and writes one only when the keyboard asks",
      ("CFSTR(WA_CAPTURE_REQUEST)" in _bc, "CFSTR(WA_CAPTURE_REQUEST)" in _panel, _bc.count("writeToURL:"), 
       "WACaptureBeat(NO);" in _bc, "com.apple.broadcast-services-upload" in _read("stock/project.yml")),
      (True, True, 1, True, True))
check("a captured screen has the keyboard cut off, is checked for blank, and is used by Get replies",
      ("if (share > 0) img = [WAShots image:img withoutBottom:share];" in _panel,
       "if (_captured) { [self _runWithFrames:@[ _captured ] draft:draft]; return; }" in _panel,
       "removeItemAtURL:file" in _panel, "Back Tap" in _panel and "Back Tap" in _home), (True, True, True, True))
check("the build looks for Wingman in Settings' own list of keyboards, then opens the keyboard",
      ("xcodebuild test -project Wingman.xcodeproj -scheme WingmanUITests" in _self,
       "Add New Keyboard" in _read("stock/UITests/WASettingsUITests.m"),
       "iOS has the Wingman keyboard: %@" in _read("stock/App/WASelfTest.m")),
      (True, True, True))
check("the UI test is its own target and never part of the app",
      ("bundle.ui-testing" in _read("stock/project.yml"), "-target Wingman -configuration Release -sdk iphoneos" in _read("stock/build.sh")),
      (True, True))
check("a blank small picture keeps its warning across refreshes",
      "first.loadProblem.length || _thumbProblem.length" in _panel, True)

# ───────────────────────── 7. which message a reply answers ─────────────────────────
def standing_of(transcript):
    """+[WMPrompts _standingOf:] line for line: who spoke last, what is still open."""
    who, text, picked = [], [], None
    for raw in (transcript or "").split("\n"):
        line = raw.strip(" \t")
        if not line: continue
        if line.startswith("PICKED ("):            # the message I swiped to answer (WMOCR): no message of its own
            what = line.split("): ", 1)[1] if "): " in line else ""
            if what.startswith("ME: ") or what.startswith("THEM: "): picked = what
            continue
        w = -1
        if line.startswith("ME: ") or line.startswith("ME (replying to "): w = 1
        elif line.startswith("THEM: ") or line.startswith("THEM (replying to "): w = 0
        if w < 0:                                   # a wrapped line belongs to the message above it
            if text: text[-1] = text[-1] + " " + line
            continue
        who.append(w); text.append(line)
    if not who: return None
    n, last_me, last_them = len(who), -1, -1
    for i in range(n):
        if who[i] == 1: last_me = i
        else: last_them = i
    opened, mine, skipped = text[last_me + 1:], text[last_them + 1:], []
    if mine and last_them >= 0:
        pre, quotes, all_quoted = 'ME (replying to THEM\'s "', [], True
        for l in mine:
            end = l.find('"): ', len(pre)) if l.startswith(pre) else -1
            if end < 0: all_quoted = False; break
            q = l[len(pre):end]
            if q.endswith("…"): q = q[:-1]
            quotes.append(q.lower())
        if all_quoted:
            start = last_them
            while start > 0 and who[start - 1] == 0: start -= 1
            for i in range(start, last_them + 1):
                l = text[i]
                if l.startswith("THEM: "): body = l[len("THEM: "):]
                else:
                    cut = l.find('"): ')
                    body = l[cut + 4:] if cut >= 0 else l
                body = body.lower()
                if not any(min(len(q), 24) >= 4 and body.startswith(q[:min(len(q), 24)]) for q in quotes):
                    skipped.append(l)
    out = {"last": "me" if last_me == n - 1 else "them", "open": opened, "mine": mine, "skipped": skipped,
           "anyMine": last_me >= 0}
    if picked: out["picked"] = picked
    return out

_WH = {"what", "how", "where", "when", "why", "who", "which", "whats", "hows", "wheres", "whos"}
_AUX = {"is", "are", "am", "was", "were", "do", "does", "did", "can", "could", "would", "will", "should", "have", "has", "had"}
_SUBJ = {"you", "u", "i", "we", "they", "he", "she", "it", "there", "this", "that", "your", "ur"}
_LEAD = {"also", "so", "and", "but", "okay", "ok", "btw", "wait", "hey", "oh", "haha", "lol", "well", "anyway", "then"}

def built_as_question(body):
    """WMBuiltAsQuestion: a sentence built as a question, whatever it ends with (the fast reader takes many a
    question mark for a full stop)."""
    for sentence in re.split(r"[.!\n]", body.lower()):
        words = [w for w in re.split(r"[^a-z]+", sentence) if w]
        k = 0
        while k < 2 and k < len(words) and words[k] in _LEAD: k += 1
        if len(words) < k + 3: continue
        a, b = words[k], words[k + 1]
        if a in _WH and (b in _AUX or b in ("s", "about")): return True
        if a in _AUX and b in _SUBJ: return True
    return False

def asks_something(lines):
    """WMAsksSomething: a question mark in a message's own words, not in a quote it carries, or a sentence built as
    a question."""
    for l in lines:
        cut = l.find('"): ')
        body = l[cut + 4:] if cut >= 0 else l
        if body.startswith("ME: "): body = body[4:]
        elif body.startswith("THEM: "): body = body[6:]
        if "?" in body or built_as_question(body): return True
    return False

print("\n7. Which message a reply answers")
st = standing_of("ME: hi\nTHEM: all good. what are you up to this weekend?")
check("a question they asked me is pointed out", asks_something(st["open"]), True)
st = standing_of('ME: coffee or something stronger?\nTHEM: depends\nME: fair\n'
                 'THEM (replying to ME\'s "coffee or something stronger?"): Coffee first')
check("a question mark inside the quote of my own message does not count", (len(st["open"]), asks_something(st["open"])), (1, False))
st = standing_of("THEM: reached home\nME: good. call you tomorrow?")
check("my own question still waiting is told apart from a question to me",
      (st["last"], asks_something(st["mine"]), asks_something(st["open"])), ("me", True, False))
st = standing_of("THEM: first\nME: my answer\nTHEM: second one\nTHEM: third one")
check("they spoke last: their two new messages are the ones to answer",
      (st["last"], st["open"], st["skipped"]), ("them", ["THEM: second one", "THEM: third one"], []))
st = standing_of("THEM: a question\nME: my answer\nME: and one more thing")
check("I spoke last: nothing of theirs is waiting",
      (st["last"], st["open"], st["mine"], st["skipped"]), ("me", [], ["ME: my answer", "ME: and one more thing"], []))
st = standing_of('THEM: I make a mean biryani, just saying\nTHEM: Also, morning person or night owl?\n'
                 'ME (replying to THEM\'s "I make a mean biryani, just saying"): Bold claim')
check("my quoted reply answered one of two: the other is flagged as still open",
      (st["last"], st["skipped"]), ("me", ["THEM: Also, morning person or night owl?"]))
st = standing_of('THEM: one thing here\nTHEM: second thing here\nME (replying to THEM\'s "one thing here"): a\n'
                 'ME (replying to THEM\'s "second thing here"): b')
check("quoted replies to both: nothing flagged", st["skipped"], [])
_long = "this message of theirs is a long one that runs well past eighty characters so the quote is cut short"
st = standing_of('THEM: %s\nTHEM: and a second one\nME (replying to THEM\'s "%s…"): noted' % (_long, _long[:80]))
check("a quote that was cut short still matches its message", st["skipped"], ["THEM: and a second one"])
st = standing_of('THEM: one thing here\nTHEM: second thing here\nME (replying to THEM\'s "one thing here"): a\nME: and b')
check("a plain message of mine after theirs: nothing flagged (it may have answered the rest)", st["skipped"], [])
st = standing_of('ME: coffee or something stronger\nTHEM: depends\nME: fair\n'
                 'THEM (replying to ME\'s "coffee or something stronger"): Coffee first')
check("their reply that quotes me is the message to answer",
      (st["last"], st["open"]), ("them", ['THEM (replying to ME\'s "coffee or something stronger"): Coffee first']))
st = standing_of("THEM: hello there\nTHEM: anyone home")
check("none of my messages on screen", (st["anyMine"], len(st["open"])), (False, 2))
st = standing_of("THEM: first part\nand its second line\nME: ok")
check("a wrapped line stays with its message", (st["last"], st["mine"]), ("me", ["ME: ok"]))
check("text with no speakers gives nothing", (standing_of("just some words\nand more"), standing_of("")), (None, None))

_prompts = _read("WMPrompts.m")
_ia, _ib = _prompts.index("+ (NSString *)_instructionForMode"), _prompts.index("+ (NSString *)_craftForMode")
_la, _ea = _prompts.index("+ (NSString *)labelForMode"), _prompts.index("+ (NSString *)emojiForMode")
_eb = _prompts.index("+ (BOOL)isDatingMode")
def _missing(a, b): return [m for m in _all if ("case %s:" % m) not in _prompts[a:b]]
check("every vibe has a brief", _missing(_ia, _ib), [])
check("every vibe has a name", _missing(_la, _ea), [])
check("every vibe has an emoji", _missing(_ea, _eb), [])
_ua = _prompts.index("+ (NSString *)userPromptForMode")
_user = _prompts[_ua:_la]
check("the prompt says what the reply answers after the style and its craft, before the length",
      _user.index("STYLE: %@") < _user.index("_craftForMode:mode]") < _user.index("_targetForMode:mode transcript:transcript hasImages:hasImages]")
      < _user.index("LENGTH: SHORT"), True)
_first_dating = _all.index(re.search(r"WMReplyModeFirstDating = (WMReplyMode[A-Za-z]+);", _header).group(1))
check("the new dating vibes sit in the dating block and the general ones before it",
      ([_all.index(m) >= _first_dating for m in ("WMReplyModeHookSinker", "WMReplyModeCantTurnDown", "WMReplyModeFeelSpecial")],
       [_all.index(m) < _first_dating for m in ("WMReplyModeClapback", "WMReplyModeYoMama")]),
      ([True, True, True], [True, True]))
# 1.0.64: eleven more vibes
_new_dating = ("WMReplyModeJustMe", "WMReplyModeAfterTheDate", "WMReplyModeRealTalk", "WMReplyModeThinkingOfYou",
               "WMReplyModeGameOn", "WMReplyModeRainCheck", "WMReplyModeStoryReply")
_new_general = ("WMReplyModeGotYou", "WMReplyModeMyBad", "WMReplyModeKindNo", "WMReplyModeNudge")
check("there are 64 vibes", len(_all), 64)
check("seven of the eleven new vibes sit in the dating block, four general ones before it",
      ([_all.index(m) >= _first_dating for m in _new_dating], [_all.index(m) < _first_dating for m in _new_general]),
      ([True] * 7, [True] * 4))
def _brief(m):
    """The brief of one vibe as the app sends it: its string literals joined."""
    i = _prompts.index("case %s:" % m, _ia)
    j = min(x for x in (_prompts.find("        case ", i + 10), _prompts.find("        default:", i)) if x != -1)
    return "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts[i:j]))
_briefs = {m: _brief(m) for m in _new_dating + _new_general}
check("each new brief is a full one, with its emoji rule and three different takes",
      [m for m, b in _briefs.items() if len(b) < 900 or "Emoji:" not in b or "Make the three" not in b], [])
check("no new brief shows the model a dash of any kind", [m for m, b in _briefs.items() if re.search(r"[-–—]", b)], [])
check("every new brief says what to do without inventing (never invent / make up)",
      [m for m, b in _briefs.items() if not re.search(r"invent|made up|make up|make one up", b)], [])
_short = lambda m: len(re.findall(r'mode == %s\s*\?\s*@"LENGTH: SHORT\.' % m, _user))
_long = lambda m: len(re.findall(r'mode == %s\s*\?\s*@"LENGTH: LONG\.' % m, _user))
check("each new vibe but Just Me has its own short and long length",
      [(m, _short(m), _long(m)) for m in _new_dating + _new_general if (_short(m), _long(m)) != ((0, 0) if m == "WMReplyModeJustMe" else (1, 1))], [])
_ta, _tb = _prompts.index("+ (NSString *)_targetForMode"), _prompts.index("+ (BOOL)_answersOneMessage")
_target = _prompts[_ta:_tb]
check("After The Date and Thinking Of You start fresh, Nudge chases, Story Reply leaves the standing out",
      (len(re.findall(r"mode == WMReplyMode(?:AfterTheDate|ThinkingOfYou)\) \{\s*(?://[^\n]*\n\s*)*use = WMStandingUseFresh;", _target)),
       "if (mode == WMReplyModeNudge) use = WMStandingUseChase;" in _target,
       _target.index("mode == WMReplyModeStoryReply") < _target.index("return WMForCount(t, [self replyCountForMode:mode]);       // no standing")
       < _target.index("_standingForTranscript:transcript use:use plain:plain\n")),
      (2, True, True))
check("only the usual standing says 'never ask it again'; a chase comes back to my own message",
      (_prompts.count("if (WMAsksSomething(mine)) [s appendString:kWMMyQuestionOpen];"),
       _prompts.index("use == WMStandingUseChase") < _prompts.index("returns to it in new words")
       < _prompts.index("if (WMAsksSomething(mine)) [s appendString:kWMMyQuestionOpen];")), (1, True))
def part_of_day(hour):
    """+[WMPrompts partOfDayForHour:]"""
    if 5 <= hour < 12: return "morning"
    if 12 <= hour < 17: return "afternoon"
    if 17 <= hour < 21: return "evening"
    return "night"
check("the clock: morning from 5, afternoon from 12, evening from 17, night from 21",
      [part_of_day(h) for h in (4, 5, 11, 12, 16, 17, 20, 21, 23, 0)],
      ["night", "morning", "morning", "afternoon", "afternoon", "evening", "evening", "night", "night", "night"])
check("... and WMPrompts.m reads it with the same hours",
      re.findall(r'hour >= (\d+) && hour < (\d+)\) return @"(\w+)"', _prompts),
      [("5", "12", "morning"), ("12", "17", "afternoon"), ("17", "21", "evening")])
check("Thinking Of You, Rain Check and Greetings are the vibes told the time",
      "if (mode == WMReplyModeThinkingOfYou || mode == WMReplyModeRainCheck || mode == WMReplyModeGreetings)\n        [p appendFormat:@\"RIGHT NOW ON MY PHONE: %@" in _user, True)
check("the briefs that lean on the clock name it the way the prompt does",
      [m for m in ("WMReplyModeThinkingOfYou", "WMReplyModeRainCheck") if "RIGHT NOW ON MY PHONE above" not in _briefs[m]], [])
_ha = _sheet.index("static NSString *WPContextHint")
_hint = _sheet[_ha:_sheet.index("\n}\n", _ha)]
check("the sheet shows that hint for the vibe that is picked", "_contextHint.text = WPContextHint(_mode);" in _sheet, True)
check("the context box asks for what the typed-input vibes need, in a line that fits",
      ([h for h in re.findall(r'return @"(.*?)";', _hint) if len(h) > 40 and not h.startswith("Context (optional)")],
       _sheet.index("static UIWindow *gWPWindow;") < _sheet.index("static NSString *WPContextHint")), ([], True))
# 1.0.65: the user's rule (2026-12-12), a reply always carries an emoji, in the serious vibes too
_sober = ("WMReplyModeGotYou", "WMReplyModeMyBad", "WMReplyModeKindNo", "WMReplyModeNudge", "WMReplyModeRealTalk",
          "WMReplyModeJustMe")
_may_skip = ("none is fine", "none at all", "and none ", "one at most", "one soft one at most")
check("the serious new vibes always carry one emoji",
      [m for m in _sober if "one in every reply" not in _briefs[m] or any(x in _briefs[m] for x in _may_skip)], [])
check("no new vibe is allowed to leave the emoji out",
      [m for m, b in _briefs.items() if any(x in b for x in _may_skip)], [])
check("a heavy moment gets one gentle emoji, not none", ("or a heart, or none" in _prompts, "use only one, a gentle one" in _prompts),
      (False, True))
# 1.0.66: ATS (ask the same), the user's own vibe: her question handed back with a hint of charm
_ats = _brief("WMReplyModeAskTheSame")
check("ATS is a dating vibe with a full brief: emoji rule, three takes, no dash, never an invented answer",
      (_all.index("WMReplyModeAskTheSame") >= _first_dating, len(_ats) >= 900, "Emoji:" in _ats, "Make the three" in _ats,
       bool(re.search(r"[-–—]", _ats)), bool(re.search(r"never make one up", _ats)), any(x in _ats for x in _may_skip)),
      (True, True, True, True, False, True, False))
check("ATS has its own short and long length", (_short("WMReplyModeAskTheSame"), _long("WMReplyModeAskTheSame")), (1, 1))
check("ATS hands the question back: its own question line, and the 'real answer' line is swapped for it",
      ("handBack ? kWMQuestionHandedBack" in _prompts,
       len(re.findall(r'mode == WMReplyModeAskTheSame\s*\? @"A question they asked me is the very thing this style hands back', _target)),
       "handBack:(mode == WMReplyModeAskTheSame) seen:(hasImages && !WM_PARTS)]" in _target), (True, 1, True))
_craft = _prompts[_ib:_prompts.index("#pragma mark - which message the reply answers")]
check("ATS gets no craft block (its one move is fixed)",
      _craft.index("case WMReplyModeAskTheSame:") < _craft.index("return nil;"), True)
check("ATS is named ATS, sits beside Banter, Eloquence and Ostentatious, and its context box asks for my own answer",
      ('case WMReplyModeAskTheSame:    return @"ATS";' in _prompts,
       "WMReplyModeBanter, WMReplyModeEloquence, WMReplyModeOstentatious, WMReplyModeAskTheSame," in _sheet,
       'case WMReplyModeAskTheSame:    return @"My own answer (optional)…";' in _hint), (True, True, True))
_craft_all = _prompts[_ib:_prompts.index("#pragma mark - which message the reply answers")]
# 1.0.67: MatchME, the user's own vibe (2026-12-18): her whole profile read, one deep line on her beauty
_mm = _brief("WMReplyModeMatchMe")
check("MatchME is a dating vibe with a full brief: emoji rule, three takes, no dash, nothing invented",
      (_all.index("WMReplyModeMatchMe") >= _first_dating, len(_mm) >= 900, "Emoji:" in _mm, "Make the three" in _mm,
       bool(re.search(r"[-–—]", _mm)), bool(re.search(r"never invent", _mm)), any(x in _mm for x in _may_skip)),
      (True, True, True, True, False, True, False))
check("MatchME's brief names what the user asked for: every photo, every prompt, her bio, her beauty, knowing her, no fluff",
      [w for w in ("Every photo", "Every prompt", "Her bio", "her beauty", "love to know more about HER", "NO FLUFF",
                   "Short, and exceptional") if w not in _mm], [])
# 1.0.68, after the live test: every line joins a photo with her words, the admiration is said, no catalogue of pictures
check("MatchME: both halves in every reply, admiration said outright, an emoji in every reply, no pointing at pictures",
      [w for w in ("Each reply also carries one thing she wrote", "a reply with her words alone forgets that she is beautiful",
                   "the admiration is said outright", "one in every reply, two at most",
                   "never point at a picture like an item on a list", "never explain the link",
                   "A question alone is not enough") if w.lower() not in _mm.lower()], [])
# 1.0.69, the user: "more creative, highlight her beauty and her features too"
check("MatchME: her beauty is the heart, at least two features said precisely, turned into one fresh image; never her figure",
      [w for w in ("HER BEAUTY IS THE HEART OF THE MESSAGE", "names at least two things about how she looks",
                   "be CREATIVE with them", "one fresh image, comparison or small scene", "Bold and romantic, never timid",
                   "nothing about her figure", "never invent a feature") if w not in _mm], [])
check("MatchME's lengths leave room for that: 20 to 30 words short, 30 to 42 long",
      ("LENGTH: SHORT. Two sentences, about 20 to 30 words" in _user, "LENGTH: LONG. Two or three sentences, about 30 to 42 words" in _user),
      (True, True))
# 1.0.70, after the second live test: the lines read like photo captions and shared one shape
check("MatchME: she comes first, one open word of admiration, each reply built its own way, the limit beats the brief",
      [w for w in ("SHE comes first", "What she wears is never the subject by itself", "do not describe, TRANSFORM",
                   "every reply holds one word of open admiration", "never a caption that only lists what a picture holds",
                   "The FIRST says what one feature of hers DOES", "The SECOND is the one comparison", "The THIRD puts her",
                   "No feature of hers is used in two replies", "the natural home for her words is the close",
                   "it never hands her own prompt back as a question", "Never a compliment with a sting in it",
                   "The character limit below beats everything in this brief") if w not in _mm], [])
check("MatchME's brief holds no phrase taken from a real profile",
      [w for w in ("slow mornings", "makes people stay", "makes you stay") if w in _mm], [])
check("genlive (a live test, only on the owner's word) runs in a dating app only and keeps its screens in memory",
      ("if ([WMApps kindForBundleID:front] != WMAppKindDating || cover) {" in _read("WPSelfTest.m"),
       "static NSArray<NSData *> *gLiveFrames;" in _read("WPSelfTest.m"),
       "if (gWMTestBrief && gWMTestBriefMode == (NSInteger)mode) return gWMTestBrief;" in _prompts), (True, True, True))
# 1.0.71: ShespissedOFF, the user's vibe for when she is upset with me (nothing planned for the same day)
_spo = _brief("WMReplyModeShesPissedOff")
check("ShespissedOFF is a dating vibe with a full brief: an emoji in every reply, three takes, no dash, nothing invented",
      (_all.index("WMReplyModeShesPissedOff") >= _first_dating, len(_spo) >= 900, "exactly one in every reply" in _spo,
       "Make the three" in _spo, bool(re.search(r"[-–—]", _spo)), "never invent" in _spo,
       any(x in _spo for x in _may_skip)), (True, True, True, True, False, True, False))
check("ShespissedOFF plans nothing for the same day, makes her feel special and says the attention is coming soon",
      [w for w in ("NOTHING IS PLANNED FOR TODAY", "Never suggest meeting, dinner, a call or anything else for today or tonight",
                   "never ask again for something she has just said no to", "and then never today", "make her feel special",
                   "all of my attention", "soon is the promise", "no promise too big to keep",
                   "do not interrogate her and do not guess a reason") if w not in _spo], [])
check("ShespissedOFF has its own short and long length, the serious craft, and a question to me gets a plain answer",
      (_short("WMReplyModeShesPissedOff"), _long("WMReplyModeShesPissedOff"),
       len(re.findall(r'case WMReplyModeRealTalk: case WMReplyModeRainCheck:\n\s*case WMReplyModeShesPissedOff:\n\s*return @"CRAFT', _craft_all)),
       len(re.findall(r"case WMReplyModeRainCheck:\n\s*case WMReplyModeShesPissedOff:\n\s*plain = YES; break;", _target))),
      (1, 1, 1, 1))
check("ShespissedOFF is named as the user wrote it, sits beside MakeHerFeelSpecial, and its box asks what upset her",
      ('case WMReplyModeShesPissedOff: return @"ShespissedOFF";' in _prompts,
       "WMReplyModeFeelSpecial, WMReplyModeShesPissedOff, WMReplyModeRealTalk," in _sheet,
       'case WMReplyModeShesPissedOff: return @"What upset her, what I can promise…";' in _hint,
       "WMReplyModeRealTalk, WMReplyModeJustMe, WMReplyModeShesPissedOff };" in _prompts), (True, True, True, True))
check("gen (made-up chats) can try the Longer length and a brief from test/brief.txt without a build",
      ("length:longer ? WMReplyLengthLong : WMReplyLengthShort" in _read("WPSelfTest.m"),
       _read("WPSelfTest.m").count("[WMPrompts setTestBrief:testBrief forMode:mode];")), (True, 2))
# 1.0.72: Greetings, the user's vibe: a small greeting that goes by the time of day
_gr = _brief("WMReplyModeGreetings")
check("Greetings is a dating vibe with a full brief: emoji rule, three takes, no dash, nothing invented, goes by the clock",
      (_all.index("WMReplyModeGreetings") >= _first_dating, len(_gr) >= 900, "Emoji:" in _gr, "Make the three" in _gr,
       bool(re.search(r"[-–—]", _gr)), "never invent" in _gr, any(x in _gr for x in _may_skip),
       "RIGHT NOW ON MY PHONE above" in _gr), (True, True, True, True, False, True, False, True))
check("Greetings: what the user asked each greeting to carry, and small",
      [w for w in ("MORNING: a good morning text", "that I miss her, shown and never said", "I enjoy our conversations",
                   "that she is a good human being", "the wish that her day is bright and happy",
                   "a real question about how her day is going, with a question mark", "that she is on my mind",
                   "EVENING: a good evening text", "NIGHT: a good night text", "she is a special person",
                   "the wish that she rests and sleeps well", "KEEP IT SMALL",
                   "Never wish her a good morning at night or a good night in the morning") if w not in _gr], [])
# 1.0.73, after the paid test on made-up chats
check("Greetings: every one of the three carries each part for its hour, and it is written the way a man texts",
      [w for w in ("every one of the three carries each thing listed for it", "the words good night",
                   "no question at all, so she can put the phone down", "but never by leaving a part out",
                   "written the way a man texts, with contractions") if w not in _gr], [])
# 1.0.89, after a paid test on a made-up morning chat (all ten replies in the brief's own words); the hooks each
# reply hangs on moved into each part of the day's own line (1.0.91 for the morning, 1.0.92 for the rest)
check("1.0.89: Greetings: every reply in words of its own (the set that says it all the same way named as wrong), "
      "short ones at most 100 characters",
      [w for w in ("no two open with the same words or share a phrase", "reads as one text sent over and over, and is wrong",
                   "hung on the day itself", "Only what the chat or MY CONTEXT shows: never invent") if w not in _gr]
      + [w for w in ("may name it", "a genuinely good human being", "what the morning lacks without her",
                     "what I woke up thinking of") if w in _gr]
      + ([] if re.search(r'mode == WMReplyModeGreetings\s*\?\s*@"LENGTH: SHORT\. One or two short sentences, at most 100 '
                         r'characters counting the emoji', _user) else ["the short length"]), [])
# 1.0.90, the user's choice ('Two each'): a morning text says two of the four things, all four across the replies
check("1.0.90: Greetings: a morning reply says two of the four (the first three a pair each, covering all four; a later "
      "reply a pair none of them said); afternoon, evening and night say all of theirs; the wrong set names no words",
      ([w for w in ("each reply says two of them, never all four", "(a) that I miss her, shown and never said",
                    "(b) that I enjoy our conversations", "(c) that she is a good human being",
                    "(d) the wish that her day is bright and happy",
                    "The FIRST says (a) and (d)", "The SECOND says (b) and (c)", "The THIRD says (c) and (d)",
                    "reply after the third says a pair none of the first three said, so that together they say all four",
                    "In the afternoon, the evening and at night, every one of the three carries each thing listed for it",
                    "but never by leaving a part out that its hour asks of every reply") if w not in _gr],
       _gr.count("genuinely"), "bright, happy day" in _gr),
      ([], 1, False))                     # the one 'genuinely' is the 1.0.91 rule against it
check("1.0.91: Greetings: each morning pair carries its own hook (the FIRST the day; the SECOND a real thing from the "
      "chat, never our chats in general; the THIRD opens with what she has on today), and never the word genuinely",
      [w for w in ("The FIRST says (a) and (d), hung on the day itself (the weekday or the hour)",
                   "The SECOND says (b) and (c), built on one real thing from our chat other than her plans",
                   "named so she knows which: a line about our chats in general is not one",
                   "The THIRD says (c) and (d), and where the chat or MY CONTEXT shows something she has on today or "
                   "had today, it opens with that, in a few words",
                   "(c) that she is a good human being, said without the word genuinely") if w not in _gr], [])
# 1.0.92: told their hooks only at the end, the afternoon, evening and night texts of 1.0.91 named her early start
# in 0 of 15 and her own words in 1 of 15; each part of the day now hands its three their hooks
_gparts = {"AFTERNOON": _gr.split("AFTERNOON:")[1].split("EVENING:")[0],
           "EVENING": _gr.split("EVENING:")[1].split("NIGHT:")[0],
           "NIGHT": _gr.split("NIGHT:")[1].split("Never wish her a good morning at night")[0]}
check("1.0.92: Greetings: the afternoon, evening and night lines each hand the FIRST, the SECOND and the THIRD a hook of "
      "their own; the night limits the word special; the brief's phrases that came back word for word are gone; the "
      "closing paragraph hands out no second set of jobs; the chat is read for what we talked about",
      ([h for h, t in _gparts.items() if not all(w in t for w in (
            "The FIRST is hung on the day itself (the weekday or the hour)",
            "The SECOND is built on one real thing from our chat other than her plans", "named so she knows which",
            "The THIRD", "where the chat or MY CONTEXT shows"))],
       "The word special and the words 'rest well' are each in one of them at most: the others say them in words of "
       "their own" in _gparts["NIGHT"],
       "It may add a wish for the rest of her evening" in _gparts["EVENING"],
       "the wish that she rests and sleeps well" in _gparts["NIGHT"],
       [w for w in ("real rest", "a kind one", "The FIRST is simplest", "The FIRST is the simplest and warmest",
                    "gives the most room to our conversations", "it is the one that names it") if w in _gr],
       bool(re.search(r'what she has on and what we (?:"\s*")?talked about\. On a profile', _prompts))),
      ([], True, True, True, [], True))
# 1.0.93: on 1.0.92 every hook landed, but the lists' words came back in most of a set ('on my mind' in all five
# evening texts) and two night texts dropped that she is special; each such word, and her name, in one reply at most
check("1.0.93: Greetings: the lists' words (bright, on my mind, special, rest well) and her name each in one reply at "
      "most; every night text, whatever it is hung on, carries all three night things",
      ([w for w in ("The word bright is in one of them at most: the others wish it in words of their own",
                    "If her name is on the screen, it may open one of the replies, and no other reply has it")
        if w not in _gr],
       [h for h in ("AFTERNOON", "EVENING") if "The words 'on my mind' are in one of them at most: the others say it "
                                               "in words of their own" not in _gparts[h]],
       [w for w in ("Whatever a reply is hung on, it still carries all three: the SECOND and the THIRD too have the "
                    "words good night, never night alone, and say in words of their own that she is a special person",
                    "The word special and the words 'rest well' are each in one of them at most")
        if w not in _gparts["NIGHT"]],
       "once and no more" in _gr),
      ([], [], [], False))
check("ShespissedOFF is written the way a man texts and hands the model no phrase about my pride",
      ("Write it the way a man texts, with contractions" in _spo, "pride" in _spo), (True, False))
check("Greetings has its own small lengths, no craft block, a fresh start and no single message to answer",
      (_short("WMReplyModeGreetings"), _long("WMReplyModeGreetings"),
       _craft_all.index("case WMReplyModeGreetings:") < _craft_all.index("return nil;"),
       len(re.findall(r"mode == WMReplyModeGreetings\) \{\s*use = WMStandingUseFresh;", _target)),
       "case WMReplyModeThinkingOfYou: case WMReplyModeStoryReply: case WMReplyModeGreetings:\n" in _prompts),
      (1, 1, True, 1, True))
check("Greetings is named, sits after ThinkingOfYou on the sheet, and the self-test can set the hour it is told",
      ('case WMReplyModeGreetings:     return @"Greetings";' in _prompts,
       "WMReplyModeThinkingOfYou, WMReplyModeMissU, WMReplyModeGreetings," in _sheet,
       'case WMReplyModeGreetings:     return @"Something about her day (optional)…";' in _hint,
       "if (gWMTestHour >= 0)" in _prompts, "[WMPrompts setTestHour:hour];" in _read("WPSelfTest.m"),
       "[WMPrompts setTestHour:-1];" in _read("WPSelfTest.m")), (True, True, True, True, True, True))
check("MatchME has its own short and long length", (_short("WMReplyModeMatchMe"), _long("WMReplyModeMatchMe")), (1, 1))
check("MatchME is read as a profile (with Icebreaker and Photo Opener) except in an app that only shows chats, gets no "
      "craft block, and no chat standing on a profile",
      ("BOOL profileVibe = (mode == WMReplyModeIcebreaker || mode == WMReplyModePhotoOpener || mode == WMReplyModeMatchMe)\n"
       "                    && ![WMApps currentIsMessaging];" in _user, "    if (profileVibe) {" in _user,
       _craft_all.index("case WMReplyModeMatchMe:") < _craft_all.index("return nil;"),
       len(re.findall(r"case WMReplyModeIcebreaker: case WMReplyModePhotoOpener:[^\n]*\n\s*case WMReplyModeMatchMe:\s*"
                      r"if \(!\[WMApps currentIsMessaging\]\) return nil;\s*break;", _target))),
      (True, True, True, 1))
check("MatchME keeps to the dating character limit whatever app is in front",
      "if (!notes && (kind == WMAppKindDating || mode == WMReplyModeMatchMe)) {" in _user, True)
check("MatchME is named MatchME, sits after Photo Opener on the sheet, and Claude gets room to think for it",
      ('case WMReplyModeMatchMe:       return @"MatchME";' in _prompts,
       "WMReplyModeIcebreaker, WMReplyModePhotoOpener, WMReplyModeMatchMe, WMReplyModeStoryReply," in _sheet,
       'case WMReplyModeMatchMe:       return @"Something about me (optional)…";' in _hint,
       "if (mode == WMReplyModeMatchMe) return WMRoomFor((length == WMReplyLengthShort) ? 6000 : 8000, mode);" in _read("WMAPIClient.m")),
      (True, True, True, True))
# 1.0.66: what every vibe is told about the end of the chat
check("a model that gets the screenshots is told to check the last bubble there; a text-only one is not",
      ("find the lowest bubble" in _prompts, _prompts.count("if (seen)\n            [s appendString:@\"- Look under those lines of mine in the screenshot")), (True, 1))
check("Undead and Reviver use the quiet wording, not 'that is what my reply answers'",
      len(re.findall(r"mode == WMReplyModeUndead \|\| mode == WMReplyModeReviver\) \{\s*use = WMStandingUseQuiet;", _target)), 1)
check("Phone Convo and Hilarify are told whose words are whose, without being given a message to answer",
      (len(re.findall(r'case WMReplyModePhoneConvo: case WMReplyModeHilarify:\s*(?://[^\n]*\n\s*)*return @"WHO SAID WHAT', _target)),
       "case WMReplyModePhoneConvo: case WMReplyModeHilarify:\n            return NO;" in _prompts), (1, True))

# 1.0.66: the keyboard, the words suggested above it and the box I type in are never chat (WMOCR.m)
# Mirrors of WMTenRuns / WMTenThings / the three cases of the box, on rows as the 430 pixel wide picture has them.
def _ten_runs(mask):
    w, runs, start, gap = len(mask), [], -1, 0
    for x in range(w):
        if mask[x]:
            if start < 0: start = x
            gap = 0
        elif start >= 0:
            gap += 1
            if gap > 2:
                runs.append((start, x - gap + 1)); start, gap = -1, 0
    if start >= 0: runs.append((start, w - gap))
    if len(runs) != 10 or runs[0][0] > 0.03 * w or runs[-1][1] < 0.97 * w: return None
    for i, (a, b) in enumerate(runs):
        if not (0.062 * w <= b - a <= 0.108 * w): return None
        if i and not (0.085 * w <= a - runs[i - 1][0] <= 0.115 * w): return None
    return runs

def _ten_things(mask, gaps):
    w = len(mask)
    for g in gaps:
        if g < 13 or g + 13 > w: return False
        if mask[g - 1] or mask[g] or mask[g + 1]: return False
        if not any(mask[g - 12:g - 1]) or not any(mask[g + 2:g + 13]): return False
    return any(mask[0:13]) and any(mask[w - 13:w])

def _row(cells, fill, w=430):
    """A row of keys: cells are (start, end); fill 'solid' draws the key, 'outline' only its two edges."""
    m = [False] * w
    for a, b in cells:
        for x in range(a, b):
            if fill == "solid" or x in (a, a + 1, b - 2, b - 1): m[x] = True
    return m

_keys10 = [(3 + i * 43, 3 + i * 43 + 37) for i in range(10)]          # the top row: ten keys, 37 wide, 6 apart
_keys9 = [(24 + i * 43, 24 + i * 43 + 37) for i in range(9)]          # the second row has nine
_runs = _ten_runs(_row(_keys10, "solid"))
_gaps = [(_runs[i][1] + _runs[i + 1][0]) // 2 for i in range(9)] if _runs else []
_text = [(x * 7) % 11 < 6 for x in range(430)]                        # a line of writing: on and off all the way
check("ten equal keys are a keyboard's top row; nine keys, a line of writing and an empty row are not",
      (_runs is not None, _ten_runs(_row(_keys9, "solid")), _ten_runs(_text), _ten_runs([False] * 430)),
      (True, None, None, None))
check("the rows under it count for filled keys and for outlined keys (a themed keyboard), not for writing or nothing",
      (_ten_things(_row(_keys10, "solid"), _gaps), _ten_things(_row(_keys10, "outline"), _gaps),
       _ten_things(_text, _gaps), _ten_things([False] * 430, _gaps), _ten_things(_row(_keys9, "solid"), _gaps)),
      (True, True, False, False, False))
check("an outlined key is only a run on its top line, so the looser test is what carries a themed keyboard",
      _ten_runs(_row(_keys10, "outline")), None)

def _box(said, key_row, h=932):
    """What WMOCR does with SpringBoard's word: (rows above the edge taken as the box, only hint text dropped)."""
    if not (0.35 <= said < 0.97) or (key_row >= 0 and key_row < said * h - 4): return None      # not used
    return (46 if (key_row >= 0 and key_row - said * h < 60) else 0, key_row < 0)
check("keys right under the edge SpringBoard names: the box I type in is above it (with and without suggested words)",
      (_box(586 / 932, 639), _box(631 / 932, 639)), ((46, False), (46, False)))
check("keys far under the edge: the app made the box part of its keyboard, nothing above the edge is cut",
      _box(530 / 932, 639), (0, False))
check("no keys to be seen (emoji keyboard): only the box's own hint text is dropped above the edge",
      _box(586 / 932, -1), (0, True))
check("SpringBoard's word is not used when the picture shows keys above the place it names, or no keyboard",
      (_box(700 / 932, 639), _box(1.0, -1)), (None, None))
_ocr = _read("WMOCR.m")
_cap = _read("WPCapture.m")
check("the reader mirrors above are the code's numbers",
      ("if (width < 0.062 * w || width > 0.108 * w) return NO;" in _ocr, "if (step < 0.085 * w || step > 0.115 * w) return NO;" in _ocr,
       "if (count < 20) continue;" in _ocr, "static const int kWMBoxRows = 46;" in _ocr,
       "kb.box = (r0 >= 0 && r0 - said * h < 60) ? kWMBoxRows : 0;" in _ocr, "kb.boxUnplaced = r0 < 0;" in _ocr,
       "if (said >= 0.35 && said < 0.97 && !(r0 >= 0 && r0 < said * h - 4)) {" in _ocr),
      (True,) * 7)
check("every capture carries where SpringBoard says the keyboard is, and the reader asks the frame for it",
      (_cap.count("[WMOCR noteKeyboardTop:keyboard forFrame:shot];"), "visiblePeripheralFrame" in _cap,
       "known:objc_getAssociatedObject(img, &kWMKeyboardKey)]" in _ocr), (2, True, True))
check("what the box says when empty is only dropped just above a keyboard, never anywhere else",
      (_ocr.count("_isTypingHint:"), "if (kb.found && kb.boxUnplaced) {" in _ocr), (2, True))
check("a bubble without words becomes a message of its own and is kept out of the repeat check",
      ("noWords[@(i)] = @(x1 > 0.86 ? WMSpeakerMe : WMSpeakerThem);" in _ocr,
       '@"[a bubble my phone could not read: a photo, a sticker, a voice note or emoji]"' in _ocr,
       "if (xb || yb) { if (xb && yb) same++; continue; }" in _ocr), (True, True, True))

# 1.0.66: a capture of several screens is read in chat order, whichever way it was taken (WMOCR readFrames)
def _n(m): return "" if m[1] is None else re.sub(r"[^a-z0-9]", "", m[1].lower())      # WMBoiled; text None = no words
def _same_text(a, b):                                   # WMSameText
    if a == b: return len(a) > 0
    la, lb = len(a), len(b); lo, hi = min(la, lb), max(la, lb)
    if lo < 8 or hi - lo > 3: return False
    p = 0
    while p < lo and a[p] == b[p]: p += 1
    q = 0
    while q < lo - p and a[la - 1 - q] == b[lb - 1 - q]: q += 1
    return (p + q) * 100 >= hi * 88
def _overlap(above, below):                             # WMOverlap: messages are (who, text); gives (count, letters)
    best = best_letters = 0
    for k in range(1, min(len(above), len(below), 16) + 1):
        same = chars = 0
        sides = True
        for j in range(k):
            x, y = above[len(above) - k + j], below[j]
            if x[0] != y[0]: sides = False; break
            if x[1] is None or y[1] is None:
                same += x[1] is None and y[1] is None
                continue
            xn, yn = _n(x), _n(y)
            if (_same_text(xn, yn) or (j == 0 and len(yn) >= 4 and len(xn) > len(yn) and xn.endswith(yn))
                    or (j == k - 1 and len(xn) >= 4 and len(yn) > len(xn) and yn.startswith(xn))):
                same += 1
                chars += min(len(xn), len(yn))
        if not sides or same == 0: continue
        off = k - same
        if off > (2 if k >= 8 else 1 if k >= 4 else 0) or (off > 0 and chars < 12): continue
        if best == 0 or chars >= best_letters: best, best_letters = k, chars
    return best, best_letters
def _read_frames(frames):                               # the order, then the merge, as readFrames does them
    down = up = 0
    for a, b in zip(frames, frames[1:]):
        f, fl = _overlap(a, b); back, bl = _overlap(b, a)
        f, back = f > 0 and fl >= 12, back > 0 and bl >= 12
        if f and not back: down += 1
        elif back and not f: up += 1
    turned = up > 0 and down == 0
    if turned: frames = frames[::-1]
    out = []
    for msgs in frames:
        shared = _overlap(out, msgs)[0] if out else 0
        if shared and msgs[shared - 1][1] is not None and out[-1][1] is not None and len(_n(msgs[shared - 1])) > len(_n(out[-1])):
            out[-1] = msgs[shared - 1]
        out += msgs[shared:]
    return turned, out
_chat = [("T", "So how did the big presentation go?"), ("M", "Better than expected, nobody fell asleep"), ("T", "High praise"),
         ("M", "I even got a question that was not about the wifi"), ("T", "Look at you, a professional"),
         ("M", "Celebrating with biryani tonight"), ("T", "From where? This matters"), ("M", "Meghana, obviously"),
         ("T", "Now we are talking"), ("T", "What goes in this excellent pasta then?")]
_new, _old, _top = _chat[4:], _chat[1:7], _chat[:3]
check("screens taken newest first (going up a chat) are turned round; the transcript ends on the newest message",
      _read_frames([_new, _old]), (True, _chat[1:]))
check("screens taken oldest first stay as they are, and give the same transcript",
      _read_frames([_old, _new]), (False, _chat[1:]))
check("three screens taken going up are turned round as one", _read_frames([_new, _old, _top]), (True, _chat))
check("screens that share nothing stay in the order they were taken (nothing to go by), and lose nothing",
      _read_frames([_new, _top]), (False, _new + _top))
_again = [("T", "Are you coming tonight?"), ("M", "Still stuck at work, will know by seven"), ("T", "Are you coming tonight?")]
check("the same words sent twice on one screen are two messages (the second used to be dropped as a repeat)",
      _read_frames([_again]), (False, _again))
check("...and still two when the screen follows another one that it shares a bubble with",
      _read_frames([[("M", "Long day"), ("T", "Are you coming tonight?")], _again[:]])[1],
      [("M", "Long day")] + _again)
_haha = [("T", "Haha"), ("M", "What"), ("T", "Haha")]
check("a second 'Haha' is kept as well, short as it is", _read_frames([_haha])[1], _haha)
check("a repeated sentence does not make two screens that share nothing look like they overlap",
      _read_frames([[("M", "Hey"), ("T", "Are you coming tonight?"), ("M", "Maybe")],
                    [("T", "Are you coming tonight?"), ("M", "Yes!"), ("T", "Finally")]])[1][-3:],
      [("T", "Are you coming tonight?"), ("M", "Yes!"), ("T", "Finally")])
_cut_top = [("M", "fell asleep")] + _chat[2:6]                               # the lower screen's first bubble, cut by the bar
check("a bubble the top of the lower screen cuts into is not a second message",
      _read_frames([_chat[:4], _cut_top]), (False, _chat[:6]))
_cut_bottom = _chat[:3] + [("M", "I even got a question")]                   # the upper screen's last bubble, cut short
check("a bubble the bottom of the upper screen cuts into is replaced by the whole one from the next screen",
      _read_frames([_cut_bottom, _chat[3:6]]), (False, _chat[:6]))
check("...and both cuts are told apart from the other direction: taken going up, the screens are turned round",
      (_read_frames([_cut_top, _chat[:4]]), _read_frames([_chat[3:6], _cut_bottom])), ((True, _chat[:6]), (True, _chat[:6])))
_photo = [("T", "Look at this view"), ("T", None), ("M", "Where is that? It looks unreal")]
check("a bubble without words is matched by its place: shared by two screens it is listed once, a new one is kept",
      (_read_frames([_chat[:2] + _photo, _photo + [("T", None), ("T", "Coorg, last weekend")]])[1],
       _read_frames([_chat[:2] + [("T", None)], [("T", None), ("M", "Nice")]])[1]),
      (_chat[:2] + _photo + [("T", None), ("T", "Coorg, last weekend")], _chat[:2] + [("T", None), ("M", "Nice")]))
_noisy = [("T", "Look at you, a professional"), ("M", "Celebratinq with biryani tonight"), ("T", "From where? Thls matters"),
          ("M", "Meghana obviously")]
check("a letter the fast reader gets wrong in one of two readings does not make two messages",
      (_same_text("levengotaquestionthatwasnotaboutthewifi", "ievengotaquestionthatwasnotaboutthewifi"),
       _same_text("meghanaobviously", "meghnaobviouslynot"), _same_text("ok", "ok"), _same_text("okay", "okey"),
       _read_frames([_chat[:8], _noisy + _chat[8:]])[1]), (True, False, True, False, _chat))
check("from four shared bubbles on, one that reads quite differently is still the same bubble; with fewer it is not",
      (_overlap(_chat[:8], [_chat[4], ("M", "biryani"), _chat[6], _chat[7], _chat[8]])[0],
       _overlap(_chat[:8], [("M", "biryani"), _chat[6], _chat[7], _chat[8]])[0]), (4, 0))
_eng = _read("stock/Shared/WAEngine.m")
check("the screen-order mirrors above are the code's numbers, and the model gets the screens in that order too",
      ("if (lo < 8 || hi - lo > 3) return NO;" in _ocr, "return (p + q) * 100 >= hi * 88;" in _ocr,
       "if (off > (NSUInteger)(k >= 8 ? 2 : k >= 4 ? 1 : 0) || (off > 0 && chars < 12)) continue;" in _ocr,
       "|| (j == 0 && yn.length >= 4 && xn.length > yn.length && [xn hasSuffix:yn])" in _ocr,
       "|| (j == k - 1 && xn.length >= 4 && yn.length > xn.length && [yn hasPrefix:xn])) {" in _ocr,
       "> 0 && fl >= 12;" in _ocr and "> 0 && bl >= 12;" in _ocr, "if (up > 0 && down == 0) {" in _ocr,
       "NSUInteger shared = all.count ? WMOverlap(all, allN, msgs, msgsN, NULL) : 0;" in _ocr,
       "frames:ordered ?: frames" in _sheet, "frames:inOrder ?: @[]" in _eng and "inOrder = ordered;" in _eng),
      (True,) * 10)
check("a question I asked and they have not answered: the wrong reply is shown, in the standing, the system prompt and the profile vibes",
      ("nobody has asked ME anything" in _prompts and "A reply that opens like an answer ('Not yet', 'Yes', 'No', 'I have', \"" in _prompts,
       "A question I asked that they have not answered yet is still theirs to answer" in _prompts,
       "and a question I asked her is hers to \"" in _prompts), (True, True, True))
# 1.0.66: one word on a line is a message when it sits in a bubble, a label only where labels sit
check("the name above a quote is one only at the top of a bubble with the quoted words right under it",
      ("if ([titles containsObject:word] && !continues)" in _ocr, "else if (heads)" in _ocr,
       "else if ([titles containsObject:word])" in _ocr,
       "heads = dy > 0.3 * lineH && fabs([lines[(NSUInteger)j][@\"minX\"] doubleValue] - minX) < 0.06" in _ocr),
      (True, True, False, True))
check("a day, a date or a banner phrase is a notice only in the middle of the screen; a bubble's next line is the bubble's",
      ("if (notice && !fixed && (continues || (fabs(c - 0.5) >= 0.08 && ![self _isBubbleNotice:t]))) notice = NO;" in _ocr,
       "BOOL fixed = t.length == 0 || [self _isTimeOnly:raw] || [self _isTimeOnly:t]" in _ocr,
       _ocr.count("[self isSystemNotice:"), "symmetric[i] && !continues && (" in _ocr), (True, True, 3, True))
                                     # (the third: 1.0.103's _isPieceOfWords:, a notice beside words stays apart)
def _bubble_notice(line):                               # WMOCR _isBubbleNotice:
    l = line.lower().strip()
    return any(p in l for p in ("waiting for this message", "this may take a while", "check your phone", "learn more.",
                                "this message was deleted", "you deleted this message", "message was deleted",
                                "view once", "tap to view"))
check("what an app prints inside a bubble stays a notice on either side; a day or '40 unread messages' does not",
      ([_bubble_notice(x) for x in ("This message was deleted", "Waiting for this message. This may take a while.",
                                    "Saturday", "Today", "sorry, 40 unread messages", "what is the security code?")],
       all(('@"%s"' % p) in _ocr.split("+ (BOOL)_isBubbleNotice:")[1].split("+ (NSString *)_clean:")[0]
           for p in ("waiting for this message", "this may take a while", "check your phone", "learn more.",
                     "this message was deleted", "you deleted this message", "message was deleted", "view once", "tap to view"))),
      ([True, True, False, False, False, False], True))
check("ATS with my own answer typed in: every one of the three carries it",
      ("in that case every one of the three carries my answer" in _prompts,
       "every one of the three says it first, in a few words, and asks after it" in _prompts), (True, True))
check("the prompt no longer takes the order of several screenshots on trust",
      "Should they plainly run the other \"\n         \"way" in _prompts, True)
# ───────────────────────── 1.0.74: five replies, a tap writes, rows that fill the width, order, glass ─────────────────────────
print("\n1.0.74 to 1.0.76: five replies, a tap on a vibe writes, rows that fill the width, the order of the vibes, glass, "
      "favourites, a moment to cancel, Refine, the sheet staying open, an icon-theme palette")
_api, _style, _plus, _self = _read("WMAPIClient.m"), _read("WPStyle.m"), _read("WPlus.h"), _read("WPSelfTest.m")
check("how many replies is asked for per call, three unless set; Phone Convo's cards stay three",
      ("+ (void)setReplyCount:(NSInteger)count" in _prompts,
       "return gWMReplyCount > 0 ? gWMReplyCount : kWMRepliesPerCall;" in _prompts,
       _prompts.count("return [self isTalkingPointsMode:mode] ? kWMRepliesPerCall : [self replyCount];"),
       "kWMRepliesPerCall = 3" in _header), (True, True, 1, True))
check("the request names the count, and holds replies past the third to the same brief",
      ('@"Write exactly %ld different %@' in _prompts, "Replies 4 to %ld keep every rule above in full" in _prompts,
       "Output EXACTLY as many replies as the end of my message asks for" in _prompts), (True, True, True))
check("the answer is cut at the count asked for, and more replies get more room (up to 16000 tokens)",
      ("NSInteger want = [WMPrompts replyCountForMode:mode];" in _api,
       "if ((NSInteger)replies.count > want) replies = [replies subarrayWithRange:NSMakeRange(0, (NSUInteger)want)];" in _api,
       _api.count("completion:cut];"), "[WMPrompts replyCount]" in _api,
       "MIN(16000, MAX(tokens, tokens * n / kWMRepliesPerCall))" in _api), (True, True, 3, False, True))
check("the paid self-test's count option reaches the prompt (the reader's own count no longer hides it)",
      ("completion:^(NSString *t, NSInteger linesRead) {" in _self,
       len(re.findall(r"NSInteger count\)", _self.split("+ (void)_gen:(NSString *)request {")[1].split("\n}\n")[0]))), (True, 0))
check("a second round gives each new reply a numbered job and, for Shorter, a length worked out from the picked reply",
      ("NSInteger was = (NSInteger)gWMRefine.length, most = MAX((NSInteger)40, was * 2 / 3 / 5 * 5);" in _prompts,
       [max(40, n * 2 // 3 // 5 * 5) for n in (39, 90, 163, 245)],
       all(w in _prompts for w in ("I want that reply SHORTER.", "I want that reply BOLDER.", "I want MORE LIKE that one.",
                                   "are switched off for", "this round, and the jobs just given take their place."))),
      (True, [40, 60, 105, 160], True))
def room_for(tokens, n, base=3): return min(16000, max(tokens, tokens * n // base)) if n > base else tokens
check("room: three replies as before, five get five thirds, never past 16000",
      (room_for(4000, 3), room_for(3000, 5), room_for(8000, 5), room_for(12000, 5)), (4000, 5000, 13333, 16000))
check("the tweak asks for five by default (3 or 5), set inside the reading's completion, right before the call",
      ('gReplies = (v && v.integerValue == 3) ? 3 : 5;' in _style,
       len(re.findall(r"\[WMSettings shared\]\.photoStyleExtra = extra;\s*\[WMPrompts setReplyCount:\[WPStyle replyCount\]\];\s*"
                      r"\[WMPrompts setRefine:picked how:how\];\s*\[WMPrompts setShown:[^\n]*\n\s*"
                      r"\[\[WMAPIClient shared\] generateRepliesWithProvider", _sheet))), (True, 1))

_chip_tap = _sheet.split("- (void)_chip:(UIButton *)b {")[1].split("\n}")[0]
_gen = _sheet.split("- (void)_writeHeld:(BOOL)held refine:(NSString *)picked how:(WMRefine)how {")[1].split("- (void)_showReplies:")[0]
_write = "[self _writeHeld:YES refine:nil how:WMRefineNone];"
check("a tap on a vibe writes (held back for a moment) unless switched off; Photo Opener waits for its style; the Write "
      "button is not held back",
      ("if (![WPStyle tapWrites]) return;" in _chip_tap, _write in _chip_tap,
       _chip_tap.index("WMReplyModePhotoOpener") < _chip_tap.index(_write),
       ("if ([WPStyle tapWrites]) " + _write) in _sheet.split("- (void)_photoChip:(UIButton *)b {")[1].split("\n}")[0],
       "- (void)_generate { [self _writeHeld:NO refine:nil how:WMRefineNone]; }" in _sheet),
      (True, True, True, True, True))
check("the same thing asked twice is written once; the Write button only shows when a tap does not write",
      ("if ([_inFlight containsObject:ticket])" in _gen, "[_inFlight addObject:ticket];" in _gen,
       "[self->_inFlight removeObject:ticket];" in _gen, "if (!tapWrites) {" in _sheet), (True, True, True, True))
_send = _gen.split("void (^send)(NSString *, NSArray<UIImage *> *) = ^")[1].split("void (^afterHold)")[0]
check("a use is counted for the order of the vibes when the batch is really sent, never for a self-test or a cancelled tap",
      ("if (!self->_demo) [WPStyle noteUsed:mode];" in _send, _gen.count("noteUsed"),
       _send.index("if (self->_heldToken != token) return;") < _send.index("noteUsed")), (True, 1, True))
check("the self-test's sheet never reaches a model: made-up replies before any call, no reading, no clipboard, and only it is a demo",
      (_send.index("if (self->_demo) {") < _send.index("generateRepliesWithProvider"),
       "            return;\n        }\n        @try {" in _send,
       _gen.index("if (_demo) { afterHold(@\"\", nil); return; }") < _gen.index("[WMOCR readFrames"),
       "if (!_demo) [WPHost copyToClipboard:txt.text];" in _sheet, _sheet.count("copyToClipboard:"),
       _sheet.count("sheet.demo = YES;"), _sheet.count(".demo = YES") + _sheet.count("_demo = YES"),
       "if (!s.demo) return @\"the sheet that is up is a real one" in _sheet), (True, True, True, True, 1, 1, 1, True))

# 1.0.76: the moment to take a slip back
check("after a tap on a vibe nothing is sent for 1.2 s; Cancel, another vibe or closing the sheet takes the batch back",
      ("static NSTimeInterval const kWPHoldSeconds = 1.2;" in _sheet,
       "NSTimeInterval left = held ? kWPHoldSeconds - (CFAbsoluteTimeGetCurrent() - tapped) : 0;" in _gen,
       "- (void)_cancelHeld { [self _dropHeld:@\"Cancelled. Nothing was sent.\"]; }" in _sheet,
       _chip_tap.strip().startswith("[self _dropHeld:nil];"), "[self _dropHeld:nil];" in _gen.split("NSDictionary *from")[0],
       len(re.findall(r"- \(void\)_close \{\s*\[self _dropHeld:nil\];", _sheet)),
       _send.strip().split("\n")[1].strip().startswith("if (held) {")), (True, True, True, True, True, 1, True))
def held_run(events, hold=1.2):
    """events: (time, what) with what a vibe name, 'cancel' or 'close'; returns the vibes sent, in order."""
    sent, held = [], None
    for at, what in sorted(events, key=lambda e: e[0]) + [(1e9, None)]:
        if held and at - held[0] >= hold: sent.append(held[1]); held = None      # its moment passed: sent
        if what in ("cancel", "close", None): held = None
        else: held = (at, what)                                                  # a new tap drops the one held back
    return sent
check("held back: one tap is sent; a second vibe inside the moment replaces the first; Cancel and closing send nothing",
      (held_run([(0, "Rizz")]), held_run([(0, "Rizz"), (0.5, "Banter")]), held_run([(0, "Rizz"), (1.5, "Banter")]),
       held_run([(0, "Rizz"), (0.8, "cancel")]), held_run([(0, "Rizz"), (1.0, "close")]), held_run([(0, "Rizz"), (2.0, "cancel")])),
      (["Rizz"], ["Banter"], ["Rizz", "Banter"], [], [], ["Rizz"]))

# 1.0.76: a second round on one reply
check("Refine: three ways under a card, in the vibe and length that reply was written in, never for call cards, not held back",
      ('NSArray<NSString *> *ways = @[ @"More like this", @"Shorter", @"Bolder" ];' in _sheet,
       "b.tag = index * 10 + (k + 1);" in _sheet, "WMRefine how = (WMRefine)(b.tag % 10);" in _sheet,
       "[self _writeHeld:NO refine:picked how:how];" in _sheet,
       'WMReplyMode mode = from ? (WMReplyMode)[from[@"mode"] integerValue] : _mode;' in _gen,
       'WMReplyLength length = from ? (WMReplyLength)[from[@"length"] integerValue] : _length;' in _gen,
       "BOOL open = !note && [_refineOpen isEqualToString:r];" in _sheet,
       re.findall(r"typedef NS_ENUM\(NSInteger, WMRefine\) \{ (.*?) \};", _header)),
      (True, True, True, True, True, True, True, ["WMRefineNone = 0, WMRefineLike, WMRefineShorter, WMRefineBolder"]))
check("the second round is put into the prompt only for the one call it belongs to",
      (len(re.findall(r"completion:finish\];\s*\} @catch \(id e\) \{.*?\}\s*\[WMPrompts setRefine:nil how:WMRefineNone\];", _send, re.S)),
       "if (gWMRefine.length && !notes) {" in _prompts, "<<<\\n%@\\n>>>" in _prompts,
       _self.index("[WMPrompts setRefine:refineText how:refineHow];") < _self.index("[WMPrompts setRefine:nil how:WMRefineNone];")),
      (1, True, True, True))
check("MatchME and Rizz hand the fourth and the fifth reply a job, outside their briefs (which still read right for three)",
      ("The FOURTH is built on a contrast" in _prompts, "The FIFTH lets one true note through" in _prompts,
       "if (count < 5) return nil;" in _prompts, "FOURTH" in _brief("WMReplyModeMatchMe"), "FOURTH" in _brief("WMReplyModeRizz"),
       "NSString *own = (gWMRefine.length && !notes) ? nil\n                      : [self _extraRepliesForMode:mode count:count swiped:(swiped ? picked : nil)];" in _prompts),
      (True, True, True, False, False, True))
_extra_fn = _prompts.split("+ (NSString *)_extraRepliesForMode:")[1].split("\n}\n")[0]
_extra_plain = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _extra_fn.split("default:")[1]))     # its literals joined
check("1.0.79: every other vibe gives the fourth and the fifth plain jobs (shortest; most direct, a question to me answered "
      "first), no move of the first three again; left out of a second round",
      ("The FOURTH is the shortest of them all: one line, still in this style." in _extra_plain,
       "The FIFTH is the most direct: no setup and no detour." in _extra_plain,
       "Neither of the two makes a move one of the first three made" in _extra_plain,
       _prompts.split("+ (NSString *)_extraRepliesForMode:")[1].split("\n}\n")[0].count("return nil;"),
       "NSString *own = (gWMRefine.length && !notes) ? nil\n                      : [self _extraRepliesForMode:mode count:count swiped:(swiped ? picked : nil)];" in _prompts),
      (True, True, True, 1, True))
_taste = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts.split("static NSString *const kWMTasteAnswers =")[1].split(";\n")[0]))
_rizz_own = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _extra_fn.split("case WMReplyModeRizz:")[1].split("default:")[0]))
check("1.0.80: Rizz's fourth keeps a new premise from my side of what happened; on a taste question the fourth and the "
      "fifth give answers and openings of their own (Rizz and the plain jobs, not MatchME, whose profile asks nothing)",
      ("never from swapping who did what" in _rizz_own, "of at most ten words" in _rizz_own,
       _extra_fn.count("stringByAppendingString:taste]"),
       "no answer is given twice: the fourth names a pick none of the first three named, the fifth one none of the "
       "first four named" in _taste and "is wrong." in _taste,
       "each opens with words of its own" in _taste, "a matter of taste" in _taste,
       bool(re.search(r"[-\u2013\u2014%]|and none ", _taste + _rizz_own))), (True, True, 2, True, True, True, False))
_playful = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts.split("static NSString *const kWMUnknownPlayful =")[1].split(";\n")[0]))
check("1.0.81: playful vibes too give a different believable answer to a question of taste; anything else as before",
      ("a matter of taste or opinion" in _playful, "every reply gives a different believable answer" in _playful,
       "so that I can send the one that is true for me" in _playful,
       "gets no answer that could pass for true: no real job, place or story, not even as a boring answer or a hint." in _playful
       and "but it still responds to the question." in _playful and "but answer." not in _playful,
       bool(re.search(r"[-\u2013\u2014%]|and none ", _playful))), (True, True, True, True, False))
# 1.0.88: an emoji in every reply (the user's rule since 1.0.65); Poetic never hands her what she credits me with
_emoji_x = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts.split("static NSString *const kWMExtraEmoji =")[1].split(";\n")[0]))
_all_briefs = {m: _brief(m) for m in _all}
check("1.0.88: no brief lets a reply go without an emoji (Formal still sends none), and the fourth and the fifth keep "
      "theirs in every vibe but Formal",
      ([m for m, b in _all_briefs.items() if "Emoji: up to" in b or "Emoji: none" in b],
       "no emojis" in _all_briefs["WMReplyModeFormal"],
       "the fourth and the fifth each carry an emoji" in _emoji_x and "is wrong." in _emoji_x,
       bool(re.search(r"[-\u2013\u2014%]|and none ", _emoji_x)),
       _extra_fn.count("kWMExtraEmoji"), 'mode == WMReplyModeFormal ? @"" : kWMExtraEmoji' in _extra_fn,
       len([m for m, b in _all_briefs.items() if "Emoji: one to three" in b or "Emoji: one in every reply" in b])),
      ([], True, True, False, 3, True, 15 + 2 + 2))  # the fifteen that said 'up to three', JustMe and MatchME, and
                                                     # Miss U and Ostentatious (1.0.101)
_poetic = _all_briefs["WMReplyModePoetic"]
check("1.0.88: Poetic's image praises what is hers, never what she credits me with (the two lines it wrote are named)",
      ("never something she credits me with, which stays mine" in _poetic, "'being right suits you'" in _poetic,
       "'fine, you were right'" in _poetic, "Emoji: one to three soft ones in every reply" in _poetic),
      (True, True, True, True))
# 1.0.82: Banter and Eloquence open with my answer; a vibe asked for again takes along what the sheet shows already
_banter_b, _eloq_b = _brief("WMReplyModeBanter"), _brief("WMReplyModeEloquence")
check("1.0.82: Banter and Eloquence open with my answer to her question, a different pick in every reply on a question "
      "of taste, never invented hard facts, and her credit for me stays mine",
      [("opens with my answer" in b or "open with my answer" in b, "a different one in every reply" in b,
        "never invented hard facts about me, such as my work or my past" in b, "stays mine when I react to it" in b,
        "never made-up facts about me" in b) for b in (_banter_b, _eloq_b)], [(True, True, True, True, False)] * 2)
def set_shown(replies, most=10):                          # +[WMPrompts setShown:]
    keep = []
    for r in replies:
        if len(keep) == most: break
        t = r.strip()
        if t and t not in keep: keep.append(t)
    return keep
def shown_for(all_replies, meta, mode, notes=()):         # -[WPSheet _shownForMode:]
    return [r for r in all_replies if r in meta and meta[r] == mode and r not in notes]
_twelve = ["Made-up reply number %d" % i for i in range(1, 13)]
_twelve.insert(1, "  Made-up reply number 1  ")
check("1.0.82: the replies already shown are told once each, at most ten, newest first",
      set_shown(_twelve), ["Made-up reply number %d" % i for i in range(1, 11)])
_all = ["b2", "b1", "r5", "r4", "n1"]                    # newest first, as _allReplies keeps them
check("1.0.82: a new batch of a vibe takes along that vibe's replies on the sheet only, never call cards",
      (shown_for(_all, {"b2": 1, "b1": 1, "r5": 2, "r4": 2, "n1": 2}, 2, notes=("n1",)),
       shown_for(_all, {"b2": 1, "b1": 1, "r5": 2, "r4": 2, "n1": 2}, 7)), (["r5", "r4"], []))
_new_set = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts.split("if (gWMShown.count && !gWMRefine.length && !notes) {")[1].split("list];")[0]))
check("1.0.82: the prompt names the replies already shown and asks for other openings, jokes, questions and picks; "
      "a fact about me stays; never with a second round or call cards; the sheet and the gen hook set it and clear it",
      ("A NEW SET. I asked for this style again for the same screen" in _new_set,
       "no new reply opens with the words one of them opens with" in _new_set,
       "the new replies pick other things, each new reply its own: no pick is given twice, neither one of theirs nor one "
       "within the new set. A fact about me stays as it was." in _new_set,
       bool(re.search(r"[\u2013\u2014%]|and none ", _new_set.replace("%@", ""))),
       "+ (void)setShown:(NSArray<NSString *> *)replies;" in _header, "static NSInteger const kWMShownMost = 10;" in _header,
       "[WMPrompts setShown:(how == WMRefineNone && !notes) ? [self _shownForMode:mode] : nil];" in _sheet,
       _sheet.count("[WMPrompts setShown:nil];"), _self.count("[WMPrompts setShown:shown];"),
       _self.count("[WMPrompts setShown:nil];"), "BOOL again = [opts containsObject:@\"again\"];" in _self),
      (True, True, True, False, True, True, True, 1, 1, 1, True))
# 1.0.84: messages of theirs in a row read as one thought; Rizz's fifth likes what is hers
_in_a_row = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts.split("static NSString *const kWMInARow =")[1].split(";\n")[0]))
check("1.0.84/1.0.85: several open messages of theirs are read as one thought (an announcing one is told by the next; "
      "asking for it is named as wrong), in both "
      "places a standing lists their open messages; Rizz's fifth likes something she said or did, never a thing of mine",
      ("a message that only announces something" in _in_a_row,
       "A reply that asks them to share, spill or explain what they noticed, realised or meant, when a later message of "
       "theirs already says it, is wrong" in _in_a_row,
       _prompts.count("if (open.count > 1) [s appendString:kWMInARow];"),
       bool(re.search(r"[\u2013\u2014%]|and none ", _in_a_row)) or "-" in _in_a_row[2:],
       "never a thing of mine (my trip, my plan, my pick)" in "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _extra_fn.split("case WMReplyModeRizz:")[1].split("default:")[0]))),
      (True, True, 2, False, True))
check("1.0.87: the self-check finds the playful line by itself (a phrase of it went stale in 1.0.86), and no check "
      "looks for a phrase the prompts no longer have",
      ("[charm containsString:kWMUnknownPlayful]" in _prompts, "![comfort containsString:kWMUnknownPlayful]" in _prompts,
       'containsString:@"answer playfully"' in _prompts), (True, True, False))
_who = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts.split("static NSString *const kWMWhoDidWhat =")[1].split(";\n")[0]))
check("1.0.79: every chat's standing ends on who did what: her 'you' is me, my part is never handed back to her",
      ("Keep straight who did what." in _who, "'you' means ME and 'I' means THEM" in _who,
       "A reply that hands my part back to them" in _who
       and "So is one that turns something I did without them into something we did together" in _who,
       _prompts.count("[s appendString:kWMWhoDidWhat];\n    return [s copy];"),
       _who.startswith("- "), bool(re.search(r"[-\u2013\u2014%]", _who[2:] + _extra_plain))),
      (True, True, True, 1, True, False))      # the "- " that starts it is the list mark every standing line has

# 1.0.76: keep the sheet open after a copy
check("after a copy the sheet closes, or stays open when that is set (the card is then marked as copied)",
      ("if ([WPStyle stayOpen]) {" in _sheet, 'gStayOpen = v ? v.boolValue : NO;' in _style,
       '[_copiedReply isEqualToString:r] ? @"Copied ✓" : @"Tap to copy"' in _sheet), (True, True, True))
check("the new self-test commands run with Settings in front only",
      [('if (![self _settingsInFront:@"%s"]) return;' % c) in _self for c in ("sheet", "sheetdo", "sheetshot", "set")], [True] * 4)
check("'set' only takes the sheet's look settings",
      re.search(r'NSArray<NSString \*> \*known = @\[(.*?)\];', _self, re.S).group(1).replace("\n", " ").split() ==
      ['@"plusPalette",', '@"plusGlass",', '@"plusGlassBlur",', '@"plusGlassClear",', '@"plusGlassSystem",', '@"plusTapWrites",',
       '@"plusReplyCount",', '@"plusVibeOrder",', '@"plusGlassAuto",', '@"plusStayOpen",', '@"plusFavourites"'], True)

# rows that fill the width: a mirror of -[WPSheet _fillRows:at:width:rowHeight:counted:]
def row_end(widths, i, avail, gap=8.0, squeeze=8.0):       # -[WPSheet _rowEnd:from:avail:used:]
    j, used, n = i, 0.0, len(widths)
    while j < n:
        total = used + (gap if j > i else 0) + min(widths[j], avail)
        if j > i and total - squeeze * (j - i + 1) > avail: break
        used, j = total, j + 1
    return j, used
def fill_rows(widths, W=430.0, m=20.0, gap=8.0, last_fill=0.7):
    avail, rows, i, n = W - 2 * m, [], 0, len(widths)
    while i < n:
        j, used = row_end(widths, i, avail)
        extra = avail - used
        last = (j == n)
        if extra > 0 and last and used < avail * last_fill: extra = 0
        each, x, row = extra / (j - i), m, []
        for k in range(i, j):
            w = min(widths[k], avail) + each
            right = m + avail if (k == j - 1 and extra != 0) else x + w
            row.append((round(x), round(right) - round(x), widths[k]))
            x = right + gap
        rows.append((row, extra))
        i = j
    return rows
_seed = 74
def _rnd():
    global _seed
    _seed = (_seed * 1103515245 + 12345) % (1 << 31)
    return _seed / float(1 << 31)
_bad, _rows_seen, _full = [], 0, 0
for _trial in range(300):
    _W = (320.0, 375.0, 390.0, 393.0, 430.0)[_trial % 5]
    _widths = [float(int(58 + 150 * _rnd())) for _ in range(5 + int(60 * _rnd()))]
    _out = fill_rows(_widths, W=_W)
    _flat = [c for row, _ in _out for c in row]
    if [c[2] for c in _flat] != _widths: _bad.append("order")
    for _i, (row, extra) in enumerate(_out):
        _rows_seen += 1
        _lastrow = _i == len(_out) - 1
        if row[0][0] != 20: _bad.append("left edge")
        if row[-1][0] + row[-1][1] > _W - 20 + 0.5: _bad.append("past the right edge")
        if extra != 0:
            _full += 1
            if row[-1][0] + row[-1][1] != round(_W - 20): _bad.append("row does not end at the right edge")
        elif not _lastrow and abs(row[-1][0] + row[-1][1] - (_W - 20)) > 0.5: _bad.append("a row before the last was left ragged")
        for _k, c in enumerate(row):
            if c[1] < min(c[2], _W - 40) - 8.5: _bad.append("squeezed by more than 8")
            if _k and abs(c[0] - (row[_k - 1][0] + row[_k - 1][1]) - 8) > 1: _bad.append("gap is not 8")
check("rows of chips: order kept, every row but a short last one ends at the right edge, gaps of 8, no chip loses more than 8",
      (sorted(set(_bad)), _full > _rows_seen * 0.8), ([], True))
_fill = _sheet.split("- (CGFloat)_fillRows:")[1].split("\n}")[0]
_rowend = _sheet.split("- (NSUInteger)_rowEnd:")[1].split("\n}")[0]
check("the sheet lays its vibe, favourite and photo-style chips out that way",
      ("if (j > i && total - squeeze * (CGFloat)(j - i + 1) > avail) break;" in _rowend,
       "NSUInteger j = [self _rowEnd:all from:i avail:avail used:&used];" in _fill,
       "if (extra > 0 && lastRow && used < avail * lastFill) extra = 0;" in _fill,
       "CGFloat right = (k == j - 1 && extra != 0) ? m + avail : x + w;" in _fill,
       _sheet.count("[self _fillRows:"), _sheet.count("lastFill:0.7]"), _sheet.count("lastFill:0.5]")), (True, True, True, True, 3, 2, 1))

# 1.0.76: favourites on top, the rest folded away
def favourites(ranked, widths, W=430.0, most=14, rows=3):        # -[WPSheet _favouriteStrip:width:into:]
    cand, end = ranked[:most], 0
    w = [widths[v] for v in cand]
    for _ in range(rows):
        if end >= len(w): break
        end, _used = row_end(w, end, W - 40)
    return cand[:end]
_fw = {"v%d" % i: float(70 + (i * 37) % 120) for i in range(62)}
_fav = favourites(list(_fw), _fw)
_frows = fill_rows([_fw[v] for v in _fav], last_fill=0.5)
check("favourites: the first of the ranking, as many as fill three rows, every row ending at the right edge",
      (_fav == list(_fw)[:len(_fav)], len(_frows), 6 <= len(_fav) <= 14, [e != 0 for _r, e in _frows]), (True, 3, True, [True] * 3))
check("with few vibes there are fewer rows and never more chips than vibes",
      (favourites(["a", "b"], {"a": 80.0, "b": 90.0}), len(favourites(list(_fw), _fw, W=320.0)) <= 14), (["a", "b"], True))
check("which vibes are favourites: my order or the last used when that is the order picked, otherwise the most used",
      ("if (order != WPVibeOrderCustom && order != WPVibeOrderRecent) order = WPVibeOrderMostUsed;" in _style,
       "if (!_favRanked) _favRanked = [WPStyle favouritesFrom:WPAllModes()];" in _sheet,
       "if (made.count == 14) break;" in _sheet, "for (NSInteger row = 0; row < 3 && end < made.count; row++)" in _sheet,
       "if (!folded || _allOpen) {" in _sheet, 'gFavourites = v ? v.boolValue : YES;' in _style,
       _sheet.count("_favRanked = nil;") + _sheet.count("s.favRanked = nil;")), (True, True, True, True, True, True, 2))

# 1.0.76: the glass sets its own see-through; a palette from the icon theme
def tint(behind, light=False, auto=True, clear=0.35):           # +[WPStyle tintOnLight:clear:]
    if not auto: return max(0.06, min(0.96, 1 - clear))
    seen, need = 0.72 * (0.6 if behind < 0 else behind), 0.0
    if light:
        if seen < 0.74: need = (0.74 - seen) / (1 - seen)
    elif seen > 0.30: need = (seen - 0.30) / (seen - 0.08)
    return max(0.34, min(0.90, need + 0.04))
def under_text(behind, light=False):                            # what lies under the words, 0 black to 1 white
    a = tint(behind, light)
    return (1 - a) * 0.72 * behind + a * (1.0 if light else 0.08)
check("the glass by itself: clear over a dark screen, more solid over a bright one, and never brighter than a mid grey "
      "under light text (never darker than a light grey under dark text)",
      (round(tint(0.05), 2), round(tint(1.0), 2), tint(0.3) < tint(0.7) < tint(1.0),
       all(under_text(b / 20.0) <= 0.31 for b in range(21)), all(under_text(b / 20.0, True) >= 0.70 for b in range(21)),
       round(tint(0.5, auto=False), 2)), (0.34, 0.7, True, True, True, 0.65))
check("WPStyle works the tint out that way, from the newest captured screen",
      ("CGFloat seen = 0.72 * (gBehind < 0 ? 0.6 : gBehind), need = 0;" in _style,
       "else       { if (seen > 0.30) need = (seen - 0.30) / (seen - 0.08); }" in _style,
       "return MAX(0.34, MIN(0.90, need + 0.04));" in _style,
       "- (void)_measureBehind { [WPStyle setBehind:[self _behind]]; }\n- (CGFloat)_behind {\n    UIImage *last = _frames.lastObject;" in _sheet
       and "return _openedOver >= 0 ? _openedOver : WPBrightness(last, 0.12);" in _sheet,
       'gGlassAuto = v ? v.boolValue : YES;' in _style), (True, True, True, True, True))
def _lum(h):
    def f(c): c /= 255.0; return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
    return 0.2126 * f(int(h[0:2], 16)) + 0.7152 * f(int(h[2:4], 16)) + 0.0722 * f(int(h[4:6], 16))
def _contrast(a, b):
    x, y = sorted((_lum(a), _lum(b)), reverse=True)
    return (x + 0.05) / (y + 0.05)
def _hex(v): return "%06X" % v
def _blend(a, b, t):
    return sum(int(round(((a >> s) & 255) + (((b >> s) & 255) - ((a >> s) & 255)) * t)) << s for s in (16, 8, 0))
def theme_palette(key):                                         # WPThemePaletteFrom
    for _ in range(12):
        if _lum(_hex(key)) >= 0.22: break
        key = _blend(key, 0xFFFFFF, 0.12)
    bg, card, text = _blend(0, key, 0.055), _blend(0, key, 0.15), _blend(0xFFFFFF, key, 0.10)
    sub, link = _blend(key, 0xD8D8D8, 0.45), key
    for _ in range(12):
        if _contrast(_hex(link), _hex(bg)) >= 5.0: break
        link = _blend(link, 0xFFFFFF, 0.12)
    on = bg if _contrast("000000", _hex(key)) >= _contrast("FFFFFF", _hex(key)) else 0xFFFFFF
    return bg, card, sub, text, key, on, link
_bad_keys = []
for _key in (0xD4AF37, 0xC9A227, 0x7C5CFF, 0x202020, 0xFFFFFF, 0x0A84FF, 0xE4572E, 0x3D4337, 0x00FF88, 0x101060):
    bg, card, sub, text, acc, on, link = [_hex(c) for c in theme_palette(_key)]
    if (_contrast(text, bg) < 7 or _contrast(text, card) < 6 or _contrast(on, acc) < 3.9 or _contrast(link, bg) < 4.5
            or _contrast(sub, bg) < 4.5 or _lum(bg) > 0.02): _bad_keys.append(_hex(_key))
check("a palette worked out from an icon theme's colour reads, whatever that colour is (gold, purple, near black, white…)",
      _bad_keys, [])
check("the icon-theme palette comes after the fixed ones, is offered only while a theme is switched on, and Classic stands in otherwise",
      ("kWPThemeIndex = kWPFixedCount," in _style, "if (gPalette == kWPThemeIndex && !gThemeOK) gPalette = 0;" in _style,
       "if (index == kWPThemeIndex) return gThemeOK ? &gThemePalette : NULL;" in _style,
       "if ([WPStyle paletteName:i].length == 0) continue;" in _sheet,
       "gFound = YES; gThemed = wanted;" in _read("WPLook.m")), (True, True, True, True, True))


# the order of the vibes: a mirror of +[WPStyle arrange:order:]
def arrange(modes, order, stats=None, saved=None):
    stats = stats or {}
    if order == "custom":
        out = [m for m in dict.fromkeys(saved or []) if m in modes]
        return out + [m for m in modes if m not in out]
    if order in ("most", "recent"):
        which = 0 if order == "most" else 1
        return sorted(modes, key=lambda m: -stats.get(m, (0, 0))[which])
    return list(modes)
_m = ["Rizz", "Banter", "Poetic", "Nudge", "Greetings"]
_st = {"Poetic": (4, 100), "Nudge": (9, 50), "Greetings": (4, 300)}
check("most used first; never used keep the built-in order; equal use keeps it too",
      arrange(_m, "most", _st), ["Nudge", "Poetic", "Greetings", "Rizz", "Banter"])
check("last used first", arrange(_m, "recent", _st), ["Greetings", "Poetic", "Nudge", "Rizz", "Banter"])
check("my order: as saved, a vibe added later goes to the end, one that is gone or saved twice is dropped",
      arrange(_m, "custom", saved=["Nudge", "Gone", "Rizz", "Nudge"]), ["Nudge", "Rizz", "Banter", "Poetic", "Greetings"])
check("WPStyle sorts that way (stable, biggest first) and keeps the five orders",
      (_style.count("sortedArrayWithOptions:NSSortStable"), "return x > y ? NSOrderedAscending : (x < y ? NSOrderedDescending : NSOrderedSame);" in _style,
       "for (NSNumber *m in modes) if (![out containsObject:m]) [out addObject:m];" in _style,
       re.findall(r"WPVibeOrder[A-Za-z]+", re.search(r"typedef NS_ENUM\(NSInteger, WPVibeOrder\) \{(.*?)\};", _plus, re.S).group(1))),
      (2, True, True, ["WPVibeOrderDefault", "WPVibeOrderMostUsed", "WPVibeOrderRecent", "WPVibeOrderAZ", "WPVibeOrderCustom", "WPVibeOrderCount"]))
check("the sheet shows two sections in the built-in and A to Z orders, one list otherwise, worked out once per showing",
      ("if (_vibeSections) return _vibeSections;" in _sheet, "if (order == WPVibeOrderDefault || order == WPVibeOrderAZ) {" in _sheet,
       _sheet.count("_vibeSections = nil;") + _sheet.count("s.vibeSections = nil;")), (True, True, 2))

# the palettes the owner picked, colour for colour, after Classic
_pal = re.findall(r'\{ "([A-Za-z ]+)",\s*\{ ((?:0x[0-9A-F]{6},? ?){6})\}', _style)
check("Classic and the eight palettes, each with its six colours as given",
      [(n, c.replace("0x", "").replace(",", "").split()) for n, c in _pal],
      [("Classic",      ["17171F", "242432", "3A3A4C", "A3A3B5", "F2F2F7", "7C5CFF"]),
       ("Royal Gold",   ["1A1A1F", "2D2B55", "6A5ACD", "A678B9", "F0D9B5", "F4A62A"]),
       ("Neon Rose",    ["121212", "1F2937", "334155", "64748B", "F1F5F9", "EC4899"]),
       ("Ocean Ember",  ["0B132B", "1C2541", "3A506B", "5BC0DE", "F4D6B0", "D97706"]),
       ("Forest",       ["0F1F17", "1E3A2E", "3E5A3F", "6B7F67", "C7CBB8", "3D4337"]),
       ("Plum Coral",   ["1A0F2E", "3B1B4F", "7A2E6F", "D6598F", "F4D7D4", "FF6B6B"]),
       ("Mocha",        ["1A120E", "3A2418", "6B4A2E", "A88462", "D5C4AE", "4A4A46"]),
       ("Teal Rust",    ["0A0F14", "0F3D3E", "2E6F73", "7FB3B8", "EADCC8", "C6601F"]),
       ("Emerald Gold", ["0B0F0D", "1F2A1F", "3E5A3F", "8CA98C", "D9C7A3", "B08D57"])])
_roles = re.findall(r'\{ "[A-Za-z ]+",\s*\{ (0x[0-9A-F]{6}), (0x[0-9A-F]{6}),[^}]*, (0x[0-9A-F]{6}), 0x[0-9A-F]{6} \}, '
                    r'(0x[0-9A-F]{6}), (0x[0-9A-F]{6}), (0x[0-9A-F]{6}), (0x[0-9A-F]{6}) \}', _style)
check("every palette reads: text on the sheet and on a chip, the word on a picked chip, the accent as text "
      "(Classic keeps the purple it always had, a little under that mark as text)",
      (len(_roles), [i for i, (bg, card, text, sub, acc, on, link) in enumerate(_roles)
                     if _contrast(text[2:], bg[2:]) < 7 or _contrast(text[2:], card[2:]) < 6 or _contrast(on[2:], acc[2:]) < 3.9
                     or _contrast(link[2:], bg[2:]) < (4.0 if i == 0 else 4.5) or _contrast(sub[2:], bg[2:]) < 4.5]), (9, []))
check("the sheet takes every colour from the palette (no colour of its own left in the macros)",
      (all(("#define WP_%s" % k) in _sheet for k in ("ACCENT    [WPStyle accent]", "ON_ACCENT [WPStyle onAccent]", "LINK      [WPStyle link]",
                                                      "SHEET     [WPStyle sheet]", "CARD      [WPStyle card]", "TEXT      [WPStyle text]")),
       "WPDyn(" in _sheet), (True, False))
check("glass: our own backdrop blur with the system's material as the fallback, sliders live, saved on finger lift",
      ('NSClassFromString(@"CABackdropLayer") ?: [CALayer class]' in _style, 'WPFilter(@"gaussianBlur")' in _style,
       "UIBlurEffectStyleSystemUltraThinMaterial" in _style, "CGFloat radius = 2 + 38 * MAX(0.0, MIN(1.0, blur));" in _style,
       "[_glass applyGlass:[WPStyle glass] blur:(CGFloat)_blur.value clear:(CGFloat)_clear.value];" in _sheet,
       "UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel" in _sheet),
      (True, True, True, True, True, True))
check("the look page is reached from Settings and from the sheet; the order page from the look page and the vibes' heading",
      (_sheet.count("pushViewController:[WPLookVC new]"), _sheet.count("pushViewController:[WPVibeOrderVC new]")), (2, 2))
check("back to the top: shown once scrolled, only for the sheet's own scrolling, and it scrolls to the very top",
      ("if (sv != _scroll) return;" in _sheet, "BOOL show = sv.contentOffset.y > 90;" in _sheet,
       "- (void)_toTop { [_scroll setContentOffset:CGPointZero animated:YES]; }" in _sheet,
       "[_topBtn addTarget:self action:@selector(_toTop) forControlEvents:UIControlEventTouchUpInside];" in _sheet),
      (True, True, True, True))
check("1.0.75: the pages' Back and Reset take the palette's colour; a paid test can ask for five and puts three back after",
      ("nav.navigationBar.tintColor = WP_LINK;" in _sheet, "[WMPrompts setReplyCount:count];" in _self,
       _self.index("[WMPrompts setReplyCount:count];") < _self.index("[WMPrompts setReplyCount:0];")), (True, True, True))
check("the new file is built", "WPStyle.m" in re.search(r"WingmanPlus_FILES\s*=\s*(.*)", _read("Makefile")).group(1), True)

# ───────────────────────── 1.0.95: who said what on WhatsApp ─────────────────────────
print("\n1.0.95: who said what on WhatsApp")
_wselftest = _read("WPSelfTest.m")
_apps = _read("WMApps.m")
check("the reader takes WhatsApp's reply bar (what I swiped to answer) off the chat, and says what it shows on a line "
      "of its own that is no message",
      ("WMSpeakerQuoteName, WMSpeakerBar, WMSpeakerQuote };" in _ocr, "|| [lc hasPrefix:@\"replying to \"]) { barAt = i; break; }" in _ocr,
       "if ([self _isTimeOnly:ln[@\"t\"]] || noWords[@(j)] != nil) { isBar = NO; break; }" in _ocr,
       "|| fabs([ln[@\"minX\"] doubleValue] - x) > 0.008) { isBar = NO; break; }" in _ocr,
       "if (bar) [msgs addObject:bar];" in _ocr,
       _ocr.index("perFrame[i] = [msgs subarrayWithRange:NSMakeRange(0, msgs.count - 1)];") < _ocr.index("[boiled addObject:WMBoiled(msgs)];"),
       '@"\\nPICKED (shown over the box I type in, not a new message): %@: %@"' in _ocr),
      (True, True, True, True, True, True, True))
st = standing_of('THEM: okay so I finally tried that ramen place\nME: and?\nTHEM: you were right\n'
                 'THEM: what do you usually order there?\n'
                 'PICKED (shown over the box I type in, not a new message): THEM: okay so I finally tried that ramen place')
check("the PICKED line is no message: they spoke last with two, and the picked one is known",
      (st["last"], len(st["open"]), st.get("picked")), ("them", 2, "THEM: okay so I finally tried that ramen place"))
st = standing_of('THEM: mountains\nME: ever done a sunrise trek?\n'
                 'PICKED (shown over the box I type in, not a new message): ME: ever done a sunrise trek?')
check("my own message picked: I still spoke last", (st["last"], st["mine"], st.get("picked")),
      ("me", ["ME: ever done a sunrise trek?"], "ME: ever done a sunrise trek?"))
check("the standing answers the picked message of theirs, keeps a picked message of mine mine, and leaves a picked "
      "message out of what else is open",
      ('if (pickedTheirs) {' in _prompts, "I swiped to reply to one message of theirs" in _prompts,
       "I swiped to reply to a message of MY OWN" in _prompts,
       _prompts.count("[s appendString:pickedTheirs ? pickedOver : fresh ? kWMStandingFresh : quiet ? kWMStandingQuiet"),
       "if (!pickedTheirs && WMAsksSomething(open)) [s appendString:question];" in _prompts),
      (True, True, True, 3, True))
check("a question the reader took the mark off is still a question; an exclamation or a statement is not",
      [asks_something([l]) for l in ("THEM: What is your idea of a perfect Sunday.", "THEM: How was the trip.",
                                     "THEM: Also are you free on Saturday.", "THEM: so what are you up to",
                                     "THEM: What a day.", "THEM: How lovely.", "THEM: The spicy miso was unreal",
                                     "THEM: good. somewhere quiet this time", "THEM: I am more of a mountains person")],
      [True, True, True, True, False, False, False, False, False])
check("the self-check's made-up chat has no question, as its checks expect",
      ('NSString *chat = @"THEM: are you free on friday\\nME: I think so\\nTHEM: good. somewhere quiet this time";' in _prompts,
       asks_something(["THEM: good. somewhere quiet this time"])), (True, False))
check("in WhatsApp and the like (apps that only show chats) the profile vibes read a chat; the self-check reads every "
      "prompt as if Settings were in front and a paid test can say the chat is in WhatsApp",
      ("+ (BOOL)currentIsMessaging {" in _apps, '@"whatsapp", @"telegra"' in _apps,
       "return [self kindForBundleID:[self _frontID]];" in _apps,
       '[WMApps setTestFrontApp:@"com.apple.Preferences"];   // as if Settings were in front' in _prompts,
       "[WMApps setTestFrontApp:appID];" in _wselftest, "[WMApps setTestFrontApp:nil];" in _wselftest),
      (True, True, True, True, True, True))
check("Greetings answers a live message of hers first, then greets; a closing line from earlier is still left alone",
      ("a greeting that walks past a live message of theirs is wrong" in _prompts,
       "WHAT THE REPLY ANSWERS: nothing." in _prompts, "A good night, a goodbye or a closing line from earlier is finished" in _prompts),
      (True, False, True))
check("never ask her for what her messages already tell; ATS builds on it; a fresh text never answers my own lines; "
      "she never gets to be smug about my being right",
      ("static NSString *const kWMAlreadyTold =" in _prompts, _prompts.count("[s appendString:kWMAlreadyTold];"),
       "it builds on that" in _prompts, "Lines of mine on the screen are my own words: never answer them" in _prompts,
       "telling them they get to be smug about it" in _prompts), (True, 1, True, True, True))
check("1.0.96: the message I swiped is what every reply answers, a later one only beside it; After The Date answers a "
      "live question of theirs the date has not overtaken",
      ("a reply that answers only a later \"\n                         \"message and leaves the picked one out is wrong" in _prompts,
       "Where this style keeps to one thing, the \"\n                         \"picked message is that thing." in _prompts,
       "never in \"\n                            \"place of the picked message above." in _prompts,
       "it answers nothing and starts from the date itself" in _prompts,
       "it answers only a real question of theirs that the date has not overtaken" in _prompts.replace('"\n          "', "")),
      (True, True, True, False, True))
_waapps = _read("stock/Shared/WAApps.m")
check("the stock app's own WMApps has every method Wingman.h declares for it (the prompts call them)",
      [m for m in re.findall(r"^\+ \([^)]*\)\s*(\w+)", re.search(r"@interface WMApps[^\n]*\n(.*?)@end", _read("Wingman.h"), re.S).group(1), re.M)
       if not re.search(r"^\+ \([^)]*\)\s*" + m + r"\b", _waapps, re.M)], [])
_swiped_x = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts.split("static NSString *const kWMSwipedExtra =")[1].split(";\n")[0]))
_beside = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts.split("static NSString *const kWMTasteBeside =")[1].split(";\n")[0]))
check("1.0.97: with a message of theirs swiped, the fourth and the fifth answer it too; the taste rule then only keeps "
      "picks apart (unless the swiped message is the question); the closing line names the swiped message",
      ("the fourth and the fifth answer THAT message, as the first three do" in _swiped_x,
       "the shortest is the shortest answer to it" in _swiped_x,
       "is answered only beside it, never in its place." in _swiped_x,
       "no pick is named twice across the replies." in _beside,
       "NSString *swiped = [picked hasPrefix:@\"THEM: \"] ? kWMSwipedExtra : @\"\";" in _extra_fn,
       "NSString *taste = (swiped.length && !WMAsksSomething(@[picked])) ? kWMTasteBeside : kWMTasteAnswers;" in _extra_fn,
       _extra_fn.count("[swiped stringByAppendingString:"),
       'BOOL swiped = [picked hasPrefix:@"THEM: "] && [target containsString:@"I swiped to reply to one message of theirs"];' in _prompts,
       '@" All %@ answer the message I swiped to reply to: %@ different ways of answering it, never "' in _prompts,
       bool(re.search(r"[-\u2013\u2014%]|and none ", _swiped_x + _beside))),
      (True, True, True, True, True, True, 2, True, True, False))
check("the test drawer draws WhatsApp's extras around the bubbles, none of them a message",
      all(w in _read("tools/make_test_chats.py") for w in ('"reply_bar"', '"edited"', '"unread"', '"badge"', '"react"',
                                                            "def whatsapp_set():")), True)

# ───────────────────────── 1.0.98: a quote inside a bubble is the quoted side's words ─────────────────────────
print("\n1.0.98: a quote inside a bubble")
def _objc_rx(src, marker):                              # a pattern as WMOCR.m writes it, for Python's re
    s = src.split(marker, 1)[1]
    return re.compile(re.search(r'@"((?:[^"\\]|\\.)*)"', s).group(1).replace("\\\\", "\\"), re.I)
_time_only = _objc_rx(_ocr, "+ (BOOL)_isTimeOnly:")
_trail = _objc_rx(_ocr, "trailTime = [NSRegularExpression regularExpressionWithPattern:")
check("a time read with two marks between hours and minutes is a time, ticks and all; words never are",
      [bool(_time_only.search(s)) for s in ("9.'41PM", "3.'27 PM J/", "11:44 AM", "9:22 PM", "It's an old one",
                                            "3.50 for two", "Ok")],
      [True, True, True, True, False, False, False])
check("...and comes off the end of a line of words it was read with",
      [_trail.sub("", s) for s in ("Will take one 9.'21 PM", "Just a thriller 3.'27 PM J/", "it was 3.50")],
      ["Will take one", "Just a thriller", "it was 3.50"])
_p2d = _ocr.split("// ── pass 2d: a quote inside a bubble")[1].split("if (gWMDebug) {")[0]
check("the reader takes the words under a quote's name, at its x, for the quote, when the bubble's own words (further "
      "out) or only its time follow; they become the named side's words",
      ("|| fabs([ln[@\"minX\"] doubleValue] - x) > 0.007) break;" in _p2d,
       "&& dy > 1.2 * lineH && dy < 4 * lineH && ox < x - 0.006 && ox > x - 0.045;" in _p2d,
       "BOOL wordless = stamp && dy > 2.2 * lineH && dy < 4 * lineH;" in _p2d,
       "NSNumber *whose = @([name isEqualToString:@\"you\"] ? WMSpeakerMe : WMSpeakerThem);" in _p2d,
       "who[k.unsignedIntegerValue] = @(WMSpeakerQuote); }" in _p2d,
       _ocr.index("// ── pass 2c: the message I swiped to answer") < _ocr.index("// ── pass 2d: a quote inside a bubble")),
      (True,) * 6)
check("the next bubble carries the quote, and the transcript writes it as the quoted side's, on screen or not",
      ('if (quote) cur[@"quote"] = WMQuoteBox(quote);' in _ocr,
       'if (quote) m[@"quote"] = WMQuoteBox(quote);' in _ocr,
       "if (box) pending = [self _quoted:box among:kept];" in _ocr,
       "for (NSUInteger drop = 0; drop <= 2 && !quoted && !blank && !box; drop++) {" in _ocr,
       "rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 80)" in _ocr, "substringToIndex:80]" in _ocr),
      (True, True, True, True, True, False))
_sys = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts.split("+ (NSString *)systemPromptWithSoundLikeMe:")[1].split("IN A CHAT, WHERE")[0]))
_whodid = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts.split("static NSString *const kWMWhoDidWhat =")[1].split(";\n")[0]))
check("the prompt says whose words a quote holds, and that my day stays mine",
      ("the quoted words in it belong to the side it names" in _sys, "the quoted words are MINE" in _sys,
       "never about them." in _sys, "quoted in one of theirs or not, stays mine too" in _whodid,
       bool(re.search(r"[\u2013\u2014%]", _whodid))),
      (True, True, True, True, False))
_maker = _read("tools/make_test_chats.py")
check("the test drawer draws quotes of messages no longer on the screen, and the checker checks every quote's side",
      ('("wa_quote_lost%s" % tag, QUOTE_LOST' in _maker, '("wa_quote_emoji%s" % tag, QUOTE_EMOJI' in _maker,
       "def quote_problem(want, got):" in _read("tools/check_test_chats.py")), (True, True, True))

# ───────────────────────── 1.0.99: a bare acknowledgement as their newest ─────────────────────────
print("\n1.0.99: a bare acknowledgement as their newest")
_ack_fn = _prompts.split("static BOOL WMIsAck(NSString *line) {")[1].split("\nstatic BOOL WMAllAcks")[0]
_ACKS = set(re.findall(r'@"([^"]*)"', _ack_fn.split("acks = [NSSet setWithArray:@[")[1].split("]];")[0]))
_PHRASES = re.findall(r'@"([^"]*)"', _ack_fn.split("phrases = @[")[1].split("];")[0])
def is_ack(line):                                       # WMIsAck, its word lists read from WMPrompts.m
    cut = line.find('"): ')
    body = line[cut + 4:] if cut >= 0 else line
    for pre in ("ME: ", "THEM: "):
        if body.startswith(pre): body = body[len(pre):]; break
    body = body.lower()
    if not body or len(body.encode("utf-16-le")) // 2 > 30 or "?" in body: return False
    words, w, prev = [], "", None
    for c in body + " ":
        if c.isalnum():
            if c != prev: w += c
            prev = c
        else:
            if w: words.append(w); w = ""
            prev = None
    if not words or len(words) > 3: return False
    padded = " %s " % " ".join(words)
    for p in _PHRASES: padded = padded.replace(p, " ok ")
    for word in padded.split(" "):
        if not word or word in _ACKS: continue
        if not (len(word) >= 3 and "h" in word and set(word) <= set("hae")): return False
    return True
_yes = ["THEM: Ok", "THEM: okkk sure \U0001F44D", "THEM: hmm", "THEM: lol true", 'THEM (replying to ME\'s "x"): Ok',
        "THEM: Hahaha", "THEM: Thank you!", "THEM: theek hai", "THEM: Ok \U0001F60A", "THEM: K.", "THEM: alright then",
        "THEM: Cool cool", "THEM: Achha", "THEM: Got it", "THEM: Sounds good"]
_no = ["THEM: ok wait, which one", "THEM: good night", "THEM: Ok?", "THEM: no", "THEM: hi", "THEM: ok bye",
       "THEM: The spicy miso was unreal", "THEM: idk", "THEM: what", "THEM: ok so I tried it",
       "THEM: [a bubble my phone could not read: a photo, a sticker, a voice note or emoji]"]
check("a bare acknowledgement is one ('Ok', 'okkk sure', 'lol true', 'Thank you!', 'theek hai'); a goodbye, a question, "
      "a no, a hi or anything with more in it is not",
      ([l for l in _yes if not is_ack(l)], [l for l in _no if is_ack(l)]), ([], []))
_bare = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts.split("static NSString *const kWMBareAck =")[1].split(";\n")[0]))
check("the standing names a bare acknowledgement when every open message of theirs is one and none of theirs is "
      "swiped: a yes to what I asked or proposed, otherwise the turn handed back, never my own last message answered",
      ("if (!pickedTheirs && WMAllAcks(open)) [s appendString:kWMBareAck];" in _prompts,
       "it is their yes to that: my reply goes on from that yes and never asks it again" in _bare,
       "hands the turn back to me: my reply carries the chat on from MY side" in _bare,
       "it is never an answer to my own last message, as if they had sent it" in _bare,
       "never takes the acknowledgement as a yes to a plan nobody made" in _bare,
       bool(re.search(r"[\u2013\u2014%]", _bare)), "WMIsAck(@\"THEM: Hahaha\")" in _prompts),
      (True, True, True, True, True, False, True))

# ───────────────────────── 1.0.100: who is doing what right now ─────────────────────────
print("\n1.0.100: who is doing what right now")
_step = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', _prompts.split("+ (NSString *)systemPromptWithSoundLikeMe:")[1].split("ALWAYS IGNORE")[0]))
_step = _step[_step.index("- Sort out who is doing what right now"):].split("\\n")[0]
check("the chat checklist sorts out who is doing what right now, before the replies are written, and the self-check looks",
      ("say I am doing, having or waiting for, and what THEIR messages say of them" in _step,
       "never hands a doing of mine to them as theirs" in _step,
       "never asks them about something only I am doing as if they were doing it too" in _step,
       _prompts.index("Note who spoke ") < _prompts.index("- Sort out who is doing what right now") < _prompts.index("ALWAYS IGNORE"),
       bool(re.search(r"[\u2013\u2014%]", _step)), "containsString:@\"Sort out who is doing what right now\"]" in _prompts),
      (True, True, True, True, False, True))

# ───────────────────────── 1.0.101: Hinge, my long messages and the quote over my bubble ─────────────────────────
print("\n1.0.101: Hinge, my long messages and the quote over my bubble")
def _sides(lines, new=True, lineH=0.017):
    """WMOCR passes 1, 1b and 1c on (minX, maxX, top) lines, top down: ME or THEM for each line."""
    who = ["ME" if (1 - x1) < x0 else "THEM" for x0, x1, _ in lines]
    lead, bubble = list(range(len(lines))), []
    def settle():
        if len(bubble) > 1:
            widest = max(bubble, key=lambda k: lines[k][1] - lines[k][0])
            for k in bubble: who[k], lead[k] = who[widest], widest
        bubble.clear()
    for i, (x0, x1, top) in enumerate(lines):
        if bubble and not (abs(x0 - lines[bubble[-1]][0]) < 0.025 and top - lines[bubble[-1]][2] < 1.9 * lineH): settle()
        bubble.append(i)
    settle()
    lefts = sorted(x0 for (x0, x1, _), w in zip(lines, who) if w == "THEM" and (1 - x1) - x0 > 0.05)
    if len(lefts) >= 2:
        column = lefts[len(lefts) // 2]
        near = sum(abs(x - column) < 0.02 for x in lefts)
        if near >= 2 and near * 2 > len(lefts):
            for i, (x0, x1, _) in enumerate(lines):
                side = "THEM" if x0 <= column + 0.04 else "ME"
                if new and x0 > column + 0.012 and side == "THEM":
                    k = lead[i]
                    if (1 - lines[k][1]) + 0.03 < lines[k][0]: side = "ME"
                who[i] = side
    return who
# Where the lines of a real Hinge screen stand (measured, no words): my long bubble cut by the bar, her bubble, the
# quote over my last bubble, my last bubble. (Three lines of the long bubble lay under Wingman's button in the
# screenshot, which the capture leaves out: their right ends are estimates.)
_hinge = ([(0.189, 0.833, 0.158)] + [(0.199, r, 0.184 + 0.0257 * k) for k, r in enumerate((0.87, 0.88, 0.90))]
          + [(0.201, r, 0.261 + 0.0257 * k) for k, r in enumerate((0.843, 0.896, 0.841, 0.888, 0.856, 0.790, 0.799))]
          + [(0.163 + 0.002 * (k % 2), r, 0.484 + 0.0254 * k) for k, r in enumerate((0.708, 0.803, 0.716, 0.771, 0.706, 0.803, 0.339))]
          + [(0.248, 0.915, 0.690), (0.248, 0.922, 0.713), (0.250, 0.767, 0.730)]
          + [(0.191, 0.905, 0.775), (0.191, 0.890, 0.798), (0.193, 0.428, 0.827)])
_want = ["ME"] * 11 + ["THEM"] * 7 + ["ME"] * 6
check("on a real Hinge screen, 1.0.54's column rule gave her my long bubble and my last one", _sides(_hinge, new=False) == _want, False)
check("...and now each bubble is the side it hugs (the quote too: pass 2e takes it from there)", _sides(_hinge), _want)
check("WhatsApp: a long one-line message of mine whose time was not read is still mine, hers still hers",
      _sides([(0.049, 0.80, 0.30), (0.049, 0.62, 0.325), (0.049, 0.55, 0.40), (0.22, 0.70, 0.50), (0.049, 0.70, 0.60)]),
      ["THEM", "THEM", "THEM", "ME", "THEM"])
check("Hinge: a line of hers read a little right of her column, as wide as hers get, is still hers",
      _sides([(0.164, 0.70, 0.30), (0.164, 0.80, 0.40), (0.164, 0.62, 0.50), (0.192, 0.81, 0.60)]), ["THEM"] * 4)
_p1c = _ocr.split("// ── pass 1c: their bubbles all start at the same x")[1].split("// ── pass 2: a banner")[0]
check("WMOCR.m does what the model above does",
      ("if (x > column + 0.012 && side == WMSpeakerThem) {" in _p1c,
       "if ((1.0 - reachOf[k]) + 0.03 < [lines[(NSUInteger)k][@\"minX\"] doubleValue]) side = WMSpeakerMe;" in _p1c,
       "lead[k.integerValue] = widest;" in _ocr, "reachOf[i] = reach;" in _ocr), (True,) * 4)
_p2e = _ocr.split("// ── pass 2e: what a reply answers, above the reply (Hinge)")[1].split("if (gWMDebug) {")[0]
check("words on the page at my side right above a bubble of mine are taken for a quote of hers, a guess the "
      "message itself can overrule",
      ("if (under > 0.1) continue;" in _p2e and "if (on < 0.25) break;" in _p2e, "quoteOf[k] = @(WMSpeakerThem);" in _p2e,
       "[guessed addObject:k];" in _p2e,
       "if ([who[(NSUInteger)i] integerValue] != WMSpeakerMe || noWords[@(i)]) continue;" in _p2e,
       "if (!mine || tall / mine < 0.75 * lineH || letters < 5) continue;" in _p2e,
       "if ((!guess && ![e[@\"who\"] isEqual:box[@\"who\"]]) || en.length < 6) continue;" in _ocr,
       "if ([guessed containsObject:@(i)]) quote[@\"guess\"] = @YES;" in _ocr,
       _ocr.index("// ── pass 2d: a quote inside a bubble") < _ocr.index("// ── pass 2e: what a reply answers")),
      (True,) * 8)
# 1.0.102: on the phone (1.0.101) the made-up quotes came out cut: their two lines start some 0.03 apart (the bar
# beside a quote read as a letter, or a letter lost with it), so the upper line stood in a block of its own and
# stayed a message of mine; and the bar read as "l" kept the quote from matching her message on the screen.
def _skel(s):
    n = re.sub(r"[^a-z0-9]", "", s.lower())
    return re.sub(r"[li1]", "", n)
def _loose(q, e):
    """_quoted:among: for a guessed quote: the skeletons share their start, the message maybe one letter longer."""
    qs, es = _skel(q), _skel(e)
    for lost in (0, 1):
        ev = es[lost:]
        cp = 0
        while cp < min(len(qs), len(ev)) and qs[cp] == ev[cp]:
            cp += 1
        if len(ev) > 6 and cp * 100 >= min(len(qs), len(ev)) * 85:
            return True
    return False
check("1.0.102: a quote's upper lines join it, and a guessed quote finds its message though the bar came out as a "
      "letter or the first letter was lost (made-up words)",
      ("[q insertObject:@(k) atIndex:0];" in _p2e, "k >= 0 && q.count < 4; k--" in _p2e,
       "if (on < 0.25) break;" in _p2e, "for (NSNumber *k in q) {" in _p2e,
       "if (ch != 'l' && ch != 'i' && ch != '1') [o appendFormat:@\"%C\", ch];" in _ocr,
       "for (NSUInteger lost = 0; lost <= 1 && es.length > lost + 6; lost++) {" in _ocr,
       _loose("Random question, what is the first thing l you do on a Sunday morning? Be honest",
              "Random question, what is the first thing you do on a Sunday morning. Be honest"),
       _loose("orning! The coffee machine broke so l am running on pure willpower today",
              "Morning! The coffee machine broke so I am running on pure willpower today"),
       _loose("Random question, what is the first thing l you do on a Sunday morning? Be honest",
              "Ooh nice. Where to?"),
       _loose("Pretty good, went on a long drive", "Nandi hills, left at five to catch the sunrise")),
      (True, True, True, True, True, True, True, True, False, False))
# 1.0.103: the user's real Hinge screenshots, read on the phone with 1.0.102 (only where the lines stand is kept here,
# never their words). A line with emoji came back from Vision in two pieces on one row, so the left piece of my last
# line looked like a short line of hers (the end of my reply became her newest message), and the right piece of a
# line of hers looked like mine. The quote over my reply had a last line read as a notice (it sits near the middle)
# and a line of nothing but emoji that was not read at all, and "Sent" and "Chat" were read as "Seni" and "Ch8t".
def _merge(rows, lineH=0.019):
    """WMOCR's 'one line read in pieces': (minX, maxX, top, bottom, words?) rows sorted by top."""
    rows, i = [list(r) for r in rows], 0
    while i < len(rows):
        j = i + 1
        while j < len(rows):
            a, b = rows[i], rows[j]
            if b[2] - a[2] >= 0.6 * lineH:
                break
            l, r = (a, b) if a[0] <= b[0] else (b, a)
            if (abs((a[2] + a[3]) - (b[2] + b[3])) / 2 >= 0.35 * lineH or r[0] - l[1] > 0.10 or r[1] <= l[1]
                    or not (a[4] and b[4])):
                j += 1
                continue
            rows[i] = [l[0], r[1], min(a[2], b[2]), max(a[3], b[3]), True]
            del rows[j]
            j = i + 1
        i += 1
    return [(x0, x1, top) for x0, x1, top, _, _ in rows]
_row = lambda x0, x1, top, words=True: (x0, x1, top, top + 0.018, words)
_her2 = [_row(x0, x1, t) for x0, x1, t in ((0.165, 0.710, 0.483), (0.163, 0.805, 0.506), (0.163, 0.718, 0.535),
                                             (0.165, 0.775, 0.562), (0.163, 0.708, 0.587), (0.165, 0.805, 0.611),
                                             (0.165, 0.341, 0.639))]
_reply = [_row(0.191, 0.907, 0.775), _row(0.587, 0.892, 0.798), _row(0.191, 0.610, 0.802), _row(0.191, 0.430, 0.827)]
_her3 = [_row(x0, x1, t) for x0, x1, t in ((0.165, 0.710, 0.685), (0.163, 0.805, 0.707), (0.163, 0.718, 0.736),
                                             (0.163, 0.775, 0.762), (0.163, 0.708, 0.788), (0.165, 0.394, 0.813),
                                             (0.458, 0.805, 0.813), (0.165, 0.343, 0.839))]
check("1.0.103: a line Vision read in two pieces is one line again, so my last reply stays mine and her line hers "
      "(where the lines of the user's real screens stand)",
      (_sides([(x0, x1, t) for x0, x1, t, _, _ in _her2 + _reply])[-2:], _sides(_merge(_her2 + _reply))[-3:],
       _sides([(x0, x1, t) for x0, x1, t, _, _ in _her3])[6], _sides(_merge(_her3)),
       len(_merge([_row(0.229, 0.307, 0.130), _row(0.678, 0.790, 0.130)])),                  # Hinge's two tabs
       len(_merge([_row(0.30, 0.70, 0.50), _row(0.72, 0.80, 0.50, words=False)]))),          # words and a time
      (["THEM", "THEM"], ["ME"] * 3, "ME", ["THEM"] * 7, 2, 2))
def _one_off(a, b):
    if abs(len(a) - len(b)) > 1:
        return False
    i = j = diff = 0
    while i < len(a) and j < len(b):
        if a[i] == b[j]:
            i, j = i + 1, j + 1
            continue
        diff += 1
        if diff > 1:
            return False
        if len(a) > len(b): i += 1
        elif len(b) > len(a): j += 1
        else: i, j = i + 1, j + 1
    return diff + (len(a) - i) + (len(b) - j) <= 1
check("1.0.103: 'Seni' in small print under my bubble is the Sent label, 'Ch8t' at the top Hinge's Chat tab; a "
      "message 'What' or 'Send' is not",
      (_one_off("seni", "sent"), _one_off("ch8t", "chat") and any(c.isdigit() for c in "ch8t"),
       _one_off("what", "chat") and any(c.isdigit() for c in "what"), _one_off("send", "sent"),
       "|| ([ln[@\"bottom\"] doubleValue] - [ln[@\"top\"] doubleValue] < 0.8 * lineH" in _ocr,
       "&& (WMOneOff(word, @\"chat\") || WMOneOff(word, @\"profile\")))))" in _ocr),
      (True, True, False, True, True, True))      # ('send' is one off 'sent': it takes small print too, see the rule)
check("1.0.103: WMOCR.m joins the pieces and gathers a quote upwards across an unread emoji line and a notice",
      ("if (bt - at >= 0.6 * lineH) break;" in _ocr, "- [l[@\"maxX\"] doubleValue] > 0.10" in _ocr,
       "|| ![self _isPieceOfWords:a[@\"t\"]] || ![self _isPieceOfWords:b[@\"t\"]]) continue;" in _ocr,
       "n = (NSInteger)lines.count;" in _ocr,
       "if (below - top >= (q.count == 0 ? 4.0 : gap ? 3.6 : 2.8) * lineH) break;" in _p2e,
       "if (stray(k)) { gap = YES; continue; }" in _p2e,
       "if ((w != WMSpeakerMe && w != WMSpeakerNotice) || noWords[@(k)]) break;" in _p2e,
       "while (q.count && [who[q[0].unsignedIntegerValue] integerValue] == WMSpeakerNotice) [q removeObjectAtIndex:0];" in _p2e,
       "if ((up != WMSpeakerMe && up != WMSpeakerNotice) || noWords[@(j)] || step > 4.0 * lineH) continue;" in _p2e),
      (True,) * 9)
check("the made-up Hinge chats look like Hinge now: her bubbles 69% wide, mine 80%, the quote over my bubble",
      ("maxw=0.69, me_maxw=0.805" in _maker, "quote_above=True" in _maker,
       '("hinge_long_mine_cut", "hinge", HINGE_CUT, None, "", False, dict(cut_top=True))' in _maker,
       '("hinge_quote_shown", "hinge", HINGE_QUOTE, None, "", False, {})' in _maker), (True,) * 4)

_miss, _show = _brief("WMReplyModeMissU"), _brief("WMReplyModeOstentatious")
_modes_now = [m for m in re.findall(r"WMReplyMode[A-Za-z]+", re.search(r"typedef NS_ENUM\(NSInteger, WMReplyMode\) \{(.*?)\}",
              _header, re.S).group(1)) if m != "WMReplyModeCount"]      # (_all is reused for other things further up)
check("Miss U and Ostentatious are dating vibes with full briefs: emoji rule, three takes, no dash, nothing invented",
      [(m, len(b) >= 900, "Emoji: one to three" in b, "Make the three" in b, bool(re.search(r"[-\u2013\u2014]", b)),
        bool(re.search(r"invent|made up", b)), _modes_now.index(m) >= _first_dating)
       for m, b in (("WMReplyModeMissU", _miss), ("WMReplyModeOstentatious", _show))],
      [(m, True, True, True, False, True, True) for m in ("WMReplyModeMissU", "WMReplyModeOstentatious")])
check("Miss U: I miss her and why (the mushy part), classy, never needy, answers her open message first",
      [w for w in ("the mushy part is WHY I miss her", "Never needy or desperate", "no begging, no guilt",
                   "no asking whether she misses me too", "no counting the days or the hours", "a little poetic",
                   "In a chat it first answers her message that is still open", "if I spoke last",
                   "On her profile", "with no pressure",
                   # 1.0.104, after the paid test: two made-up traits ('how hard you fight to win every argument',
                   # 'how you dare me into things') and my being right handed to her
                   "never a trait or habit of hers it does not show", "What she credits me with stays mine",
                   "how she makes being right sound smug, hands it back to her and is wrong") if w not in _miss], [])
check("Ostentatious: at least one uncommon word in every reply, used right, a different one in each, and the user's "
      "example word kept out of the brief",
      ([w for w in ("Every reply carries at least one uncommon word", "used correctly in its exact sense",
                    "a different one in each of the three", "never a word whose rare sense is crude",
                    "If MY CONTEXT is a single word", "the way Banter does",
                    # 1.0.104: 'You were right, unequivocally' handed my being right back to her
                    "What she credits me with stays mine", "('you were right', even dressed in a rare word) hands it "
                    "back to her and is wrong") if w not in _show], "satiated" in _show),
      ([], False))
check("both have their own lengths, the dating craft block, a name, a chip beside their kin and a context hint",
      (_short("WMReplyModeMissU"), _long("WMReplyModeMissU"), _short("WMReplyModeOstentatious"),
       _long("WMReplyModeOstentatious"),
       "case WMReplyModeMissU:" in _craft_all.split("return nil;")[0], "case WMReplyModeOstentatious:" in _craft_all,
       'case WMReplyModeMissU:         return @"Miss U";' in _prompts,
       'case WMReplyModeOstentatious:  return @"Ostentatious";' in _prompts,
       "WMReplyModeEloquence, WMReplyModeOstentatious," in _sheet, "WMReplyModeThinkingOfYou, WMReplyModeMissU," in _sheet,
       'case WMReplyModeMissU:         return @"What I miss about her (optional)…";' in _hint,
       'case WMReplyModeOstentatious:  return @"A word to show off (optional)…";' in _hint),
      (1, 1, 1, 1, False, False, True, True, True, True, True, True))

# ───────────────────────── stock 1.0.15: the Wingman keyboard types ─────────────────────────
print("\nstock 1.0.15: the Wingman keyboard types, swipes, and captures the screen for the vibes")
_wl = _read("stock/Keyboard/wa_words_en.txt")
_wl_rows = [l.split("\t") for l in _wl.split("\n") if l and not l.startswith("#")]
check("the word list says where it comes from and under which licence",
      ("Android Open Source Project" in _wl.split("\n")[1], "Apache License 2.0" in _wl.split("\n")[1]), (True, True))
check("it holds tens of thousands of words, each once, with a frequency of 0 to 255",
      (len(_wl_rows) >= 50000, all(len(r) == 2 and r[1].isdigit() and 0 <= int(r[1]) <= 255 for r in _wl_rows),
       len({r[0] for r in _wl_rows}) == len(_wl_rows)), (True, True, True))
_wl_words = {r[0] for r in _wl_rows}
check("chat words, Hinglish and the apostrophe words are in; rare surnames are not",
      (all(w in _wl_words for w in ("lol", "yaar", "nahi", "biryani", "don't", "I'm", "can't")),
       any(w in _wl_words for w in ("O'Toole", "McGrath", "DuPont"))), (True, False))
_lexc, _keys, _kbd, _words = (_read("stock/Shared/wa_lex.c"), _read("stock/Shared/WAKeys.m"),
                              _read("stock/Shared/WAKeyboard.m"), _read("stock/Shared/WAWords.m"))
_kbvc, _tryvc = _read("stock/Keyboard/KeyboardViewController.m"), _read("stock/App/WATryVC.m")
check("the word engine is plain C (the same file is tested on any computer by stock/tools/lex_test.c)",
      ("#import" in _lexc, "UIKit" in _lexc, os.path.exists(os.path.join(ROOT, "stock/tools/lex_test.c"))), (False, False, True))
check("words the list marks offensive are known (typed, left alone) but never offered by a swipe, completion or fix",
      ("if (!lex->freq[id]) continue;                  // known, never offered" in _lexc,
       "if (lex->freq[id]) wa_best_put(&best, id, -(float)lex->freq[id]);" in _lexc,
       "if (!f->lex->freq[id]) continue;                // known, never offered" in _lexc,
       any(r[1] == "0" for r in _wl_rows), 'blocked.add(w)' in _read("stock/tools/make_words.py")),
      (True, True, True, True, True))
def _const(name):
    return float(re.search(r"\b" + name + r" = ([0-9.]+)", _keys).group(1))
_kb_h = _const("kBarH") + 6 + 4 * _const("kKeyH") + 3 * _const("kGapY") + _const("kBottom")
_kw = (440 - 2 * _const("kSide") - 9 * _const("kGapX")) / 10
check("on the iPhone 18 Pro Max (440 points) the letters are 273 points tall, keys 38 wide and 45 tall",
      (_kb_h, _kw, _const("kKeyH")), (273.0, 38.0, 45.0))
check("the keys wear the OLED Keyboard tweak's gold and glow",
      ("#define WA_GOLD    WAHex(0xF2CE85)" in _read("stock/Shared/WAShared.h"),
       "CGContextSetShadowWithColor(c, CGSizeZero, 3.0 * scale, [gold colorWithAlphaComponent:0.9].CGColor);" in _keys,
       "CGContextSetShadowWithColor(c, CGSizeZero, 4.0 * scale, [gold colorWithAlphaComponent:0.95].CGColor);" in _keys,
       "[gold colorWithAlphaComponent:0.45] setStroke]" in _keys), (True, True, True, True))
check("the extension hosts the whole keyboard, opens on the letters and plays the key click",
      ("[[WAKeyboard alloc] initWithHost:self]" in _kbvc, "UIInputViewAudioFeedback" in _kbvc,
       "[_kb keyboardWillAppear]" in _kbvc, "// every time it opens: the letters first" in _kbd), (True, True, True, True))
check("the button at the top right takes the screen with the letters' height cut off, then opens the vibes",
      ("captureScreenWithKeyboardHeight:_keys.bounds.size.height" in _kbd, "[me showVibes]" in _kbd,
       "CGFloat share = [WAStore isExtension] ? [me _shareForHeight:height] : 0;" in _panel,
       "[self _say:@\"Capturing the screen…\"" in _panel), (True, True, True, True))
check("a screenshot is cut by the height the keyboard had when it was taken",
      ("[spans addObject:@[ @(gOnFrom), @(now), @(gOnHeight) ]];" in _panel,
       "CGFloat share = [self _shareForHeight:[self _heightAt:shot.date]];" in _panel,
       "[WAPanel noteKeyboardHeight:self.wantedHeight]" in _kbd), (True, True, True))
check("names and Text Replacements stay in memory: nothing about them is written down or logged",
      ("[WAStore log:" in _kbvc, "log:" in _words, "setObject:" in _words.split("- (void)addNames:")[1]), (False, False, False))
check("the list is read from the keyboard's own folder, also when the app's self-test reads it",
      ("[[NSBundle mainBundle] pathForResource:@\"wa_words_en\" ofType:@\"txt\"]" in _words,
       "[[WAStore keyboardBundle] pathForResource:@\"wa_words_en\" ofType:@\"txt\"]" in _words,
       os.path.exists(os.path.join(ROOT, "stock/App/wa_words_en.txt"))), (True, True, False))
check("autocorrect leaves typed words alone in email and web addresses, and when the text box turns it off",
      ("UITextAutocorrectionTypeNo) return NO;" in _keys, "_type == UIKeyboardTypeEmailAddress || _type == UIKeyboardTypeURL" in _keys),
      (True, True))
check("the Simulator self-test types, swipes and photographs the letters",
      ("10. the typing keyboard" in _read("stock/App/WASelfTest.m"), "shot 6-typing-dark dark -wa-screen typing" in _read("stock/selftest.sh"),
       "t.demoTyping = [screen isEqualToString:@\"typing\"];" in _read("stock/App/main.m"),
       "[_kb.keys selfTestShowTrail:@\"tonight\"]" in _tryvc), (True, True, True, True))
def match_case(typed, word):
    """WAMatchCase: the case the word was typed in."""
    if not typed or not word: return word
    if len(typed) > 1 and any(c.isupper() for c in typed) and not any(c.islower() for c in typed): return word.upper()
    if typed[0].isupper(): return word[0].upper() + word[1:]
    return word
check("a fix keeps the case it was typed in", [match_case("Helo", "hello"), match_case("HELO", "hello"),
      match_case("helo", "hello"), match_case("im", "I'm"), match_case("Dont", "don't")],
      ["Hello", "HELLO", "hello", "I'm", "Don't"])

# ───────────────────────── 1.0.105 and stock 1.0.20: nothing old is sent, nothing paid for is lost ─────────────────────────
print("\n1.0.105 and stock 1.0.20: old screenshots, lost replies, the wrong key, the retired model")
import glob
def _tail(src):                                                 # the last line that says something
    return [l for l in src.split("\n") if l.strip()][-1].strip()
_ends = {os.path.relpath(f, ROOT): _tail(_read(os.path.relpath(f, ROOT)))
         for pat in ("*.m", "*.h", "stock/*/*.m", "stock/*/*.h") for f in glob.glob(os.path.join(ROOT, pat))}
check("no source file ends in a stray line",
      [f for f, l in sorted(_ends.items()) if l not in ("@end", "}", "#endif") and not re.search(r";(\s*//.*)?$", l)], [])

_wms, _was = _read("WMSettings.m"), _read("stock/Shared/WASettings.m")
check("the built-in Claude model is Haiku 5.5 in both products, and the retired one is only named to be passed over",
      [(src.count('NSString *def = @"claude-haiku-5-5";'), src.count("claude-sonnet-4-5-20250929"),
        "(p == WMAPIProviderClaude && [m isEqualToString:" in src, src.count("[self _chosenModelForProvider:p]")) for src in (_wms, _was)]
      + ["claude-sonnet-4-5" in _read("tools/make_prefs.py")], [(1, 1, True, 2), (1, 1, True, 2), False])
def model_for(saved, provider="claude", default="claude-haiku-5-5"):                # -modelForProvider:
    m = (saved or "").strip()
    if provider == "claude" and m == "claude-sonnet-4-5-20250929": m = ""
    return m or default
check("none saved, the retired one saved, another one saved",
      [model_for(None), model_for("claude-sonnet-4-5-20250929"), model_for("claude-opus-5-6")],
      ["claude-haiku-5-5", "claude-haiku-5-5", "claude-opus-5-6"])
check("checking a key keeps the built-in model when the key has it, not simply the first in the list",
      ("NSString *want = [s modelForProvider:p], *pick = models.firstObject[@\"id\"];" in _sheet,
       "for (NSDictionary *m in models) if ([m[@\"id\"] isEqual:want]) { pick = want; break; }" in _sheet), (True, True))

_home = _read("stock/App/WAHomeVC.m")
_change = _home.split("- (void)_providerChanged {")[1].split("\n}\n")[0]
check("a key is saved for the provider its field was opened for; the new pick is read first and saved last",
      ("if (f == _keyField) _keyProvider = [self _pickedProvider];" in _home,
       "[self _saveKey:f.text forProvider:_keyProvider];" in _home,
       _change.index("picked = [self _pickedProvider]") < _change.index("endEditing:YES") < _change.index("saveProvider:picked"),
       _home.count("[[WMSettings shared] saveKey:")), (True, True, True, 1))
class KeyPage:
    """The app's key field and provider switch: typing, then a tap on another provider without pressing return."""
    def __init__(self, saved): self.keys, self.switch, self.stored, self.field, self.owner = dict(saved), "Claude", "Claude", None, None
    def type(self, key): self.owner, self.field = self.switch, key
    def end(self):
        if self.field: self.keys[self.owner] = self.field
        self.field, self.switch = None, self.stored              # _refresh puts the switch back to what is saved
    def pick(self, provider):
        self.switch = provider                                   # the control has moved before anything is told
        picked = self.switch
        self.end()
        self.stored = self.switch = picked
_page = KeyPage({"DeepSeek": "ds-old"}); _page.type("claude-new"); _page.pick("DeepSeek")
check("a Claude key typed and DeepSeek tapped: each keeps its own key, and DeepSeek is picked",
      (_page.keys, _page.stored), ({"DeepSeek": "ds-old", "Claude": "claude-new"}, "DeepSeek"))

# which screenshots go together
_shots = _read("stock/Shared/WAShots.m")
_together = float(re.search(r"kTogether = (\d+);", _shots).group(1))
def count_together(ages, wanted):                                # +[WAShots countTogether:wanted:], ages newest first
    n = 0
    for a in ages:
        if n >= wanted or a - ages[0] > _together: break
        n += 1
    return n
check("a second and third screenshot count only within three minutes of the newest",
      (_together, count_together([5, 40, 180], 3), count_together([5, 40, 400], 3), count_together([5, 90000, 90010], 3),
       count_together([5, 6, 7], 1), count_together([], 3), count_together([4000, 4100], 2)), (180.0, 3, 2, 1, 1, 0, 2))
_latest = _shots.split("+ (NSArray<WAShot *> *)latest:(NSInteger)count {")[1].split("\n}\n")[0]
check("only screenshots are taken by themselves; the latest picture of any kind needs a tap",
      ("if (!s.isScreenshot) continue;" in _latest, "countTogether:dates wanted:count" in _latest,
       _panel.count("[WAShots latestPicture]"), "[WAShots latestPicture]" in _panel.split("- (void)_topTapped {")[1].split("\n}\n")[0],
       "if (!shot.isScreenshot) share = 0;" in _panel), (True, True, 1, True, True))
check("every screen that will be sent is on show, the oldest on the left",
      ("for (WAShot *s in _shots.reverseObjectEnumerator)" in _panel, "for (NSInteger i = 0; i < 3; i++) {" in _panel,
       "return [a.date compare:b.date];" in _shots), (True, True, True))

# what happens to a chat's screen and replies when the keyboard closes
_closed = _panel.split("- (void)keyboardClosed {")[1].split("\n}\n")[0]
check("closing the keyboard lets go of the captured screen, its file, a picked picture and a capture on its way",
      ("[self _dropCaptured];" in _closed, "_photo = nil;" in _closed, "removeItemAtURL:file" in _closed, "_captureRun++;" in _closed,
       "[_panel keyboardClosed];" in _kbd.split("- (void)keyboardDidDisappear {")[1].split("\n}\n")[0],
       "if (_visible) [_panel keyboardClosed];" in _kbd, "me->_captureRun != run) return;" in _panel,
       "if (self->_run != run) return;" in _panel), (True,) * 8)
_done = _panel.split("completion:^(NSArray<NSString *> *replies, NSString *error) {")[1].split("- (void)showReplies:")[0]
check("replies are kept before anything else is asked, also for a keyboard that is gone; others' replies never pop up",
      (_done.index("[last keep];") < _done.index("WAPanel *me = weak;") < _done.index("if (me->_run != run) {") < _done.index("[me _show:all fresh:replies.count]"),
       _done.index("letGo();") > _done.index("[last keep];"), "performExpiringActivityWithReason" in _panel), (True, True, True))

class Keyboard:
    """WAPanel's run numbers and WALast: requests asked for, the keyboard closing and opening, a new process."""
    def __init__(self, disk=None, now=0.0):
        self.now, self.disk, self.last, self.read = now, disk, None, False
        self.run, self.view, self.busy, self.writing, self.captured, self.shown = 0, "vibes", False, 0, None, None
    def current(self):
        if not self.read: self.last, self.read = self.disk, True
        if self.last and not -60 <= self.now - self.last["at"] <= 600: self.last = self.disk = None
        return self.last
    def ask(self):
        self.run += 1; self.busy = True; self.writing += 1
        return self.run
    def answer(self, run, replies):
        self.writing -= 1
        if replies: self.last = self.disk = {"replies": replies, "at": self.now}; self.read = True
        if run != self.run: return "aside"
        self.busy = False
        if not replies: return "said"
        self.view, self.shown = "replies", replies
        return "shown"
    def close(self): self.run += 1; self.busy, self.view, self.captured = False, "vibes", None
    def chip(self):
        more, last = self.writing > (1 if self.busy else 0), self.current()
        return ("last, more coming" if more else "last") if last else ("being written" if more else None)
    def killed(self): return Keyboard(self.disk, self.now)
_k = Keyboard(); _k.captured = "chat A"; _r = _k.ask()
_was_chip = _k.chip(); _k.close(); _mid = (_k.captured, _k.view, _k.chip())
_got = _k.answer(_r, ["a", "b", "c"])
check("closed while the replies are written: nothing of chat A goes along, and the replies wait above the vibes",
      (_was_chip, _mid, _got, _k.view, _k.chip()), (None, (None, "vibes", "being written"), "aside", "vibes", "last"))
_k.now += 599; _new = _k.killed(); _there = _new.chip(); _new.now += 2
check("they outlive the keyboard's process, and go after ten minutes, the file too",
      (_there, _new.chip(), _new.disk), ("last", None, None))
_k = Keyboard(); _r1 = _k.ask(); _k.close(); _r2 = _k.ask()
check("a second chat's replies are shown; the first chat's, coming later, are only offered",
      (_k.chip(), _k.answer(_r2, ["x"]), _k.shown, _k.answer(_r1, ["a"]), _k.shown, _k.current()["replies"]),
      ("being written", "shown", ["x"], "aside", ["x"], ["a"]))
_last = _read("stock/Shared/WALast.m")
check("the file stays in the process's own caches, cannot be read while the phone is locked, and nothing of it is logged",
      ("kWALastFor = 600;" in _last, "NSCachesDirectory" in _last, "NSDataWritingFileProtectionCompleteUnlessOpen" in _last,
       "WAStore" in _last, "containerURL" in _last), (True, True, True, False, False))
check("the broadcast part deletes a picture nobody fetched, and one left by an earlier broadcast",
      ("5 * NSEC_PER_SEC), q, ^{" in _bc, "if (mine == self->_written) [[NSFileManager defaultManager] removeItemAtURL:f error:NULL];" in _bc,
       _bc.index("removeItemAtURL:left") < _bc.index("CFNotificationCenterAddObserver(")), (True, True, True))
_waits = int(re.search(r"tries < (\d+)\)", _panel).group(1)) * 0.12 + 0.12
check("... long after the keyboard has stopped waiting for it", _waits < 2.5, True)

# the tweak: the sheet closed last
class Sheets:
    """WPSheet's presentGlobally, _close, _putAside, _kept, _showLast and _batchDone."""
    def __init__(self): self.up = self.kept = None; self.at = self.now = 0.0
    def still(self):
        if self.kept and not self.kept["pending"] and self.now - self.at > 600: self.kept = None
        return self.kept
    def open(self, sheet):
        if self.up is not None and self.up is not sheet: self.close(self.up)
        if self.kept is sheet: self.kept = None
        self.up = sheet
    def close(self, sheet):
        if sheet["held"]: sheet["held"] = False; sheet["pending"] -= 1           # _dropHeld: never sent
        if self.up is not sheet: return
        if (sheet["replies"] or sheet["pending"]) and not (sheet["demo"] and self.kept and not self.kept["demo"]):
            self.kept, self.at = sheet, self.now
        self.up = None
    def offered(self):
        k = self.still()
        if not k or k is self.up or k["demo"] != self.up["demo"]: return None
        return "writing" if k["pending"] else "did not come" if not k["replies"] else int((self.now - self.at) // 60)
    def show_last(self):
        k = self.still()
        if not k or k is self.up: return
        self.close(self.up); self.open(k)
    def batch(self, sheet, replies):
        sheet["pending"] -= 1; sheet["replies"] = replies + sheet["replies"]
        if self.kept is sheet: self.at = self.now
def _sh(replies=(), pending=0, held=False, demo=False): return {"replies": list(replies), "pending": pending, "held": held, "demo": demo}
_w = Sheets(); _a = _sh(pending=1); _w.open(_a); _w.close(_a); _b = _sh(); _w.open(_b); _seen = [_w.offered()]
_w.now = 20; _w.batch(_a, ["one"]); _seen.append(_w.offered()); _w.now = 200; _seen.append(_w.offered())
_w.show_last()
check("closed while replies are written: the next sheet says so, then offers them, and a tap brings that sheet back",
      (_seen, _w.up is _a, _w.offered()), (["writing", 0, 3], True, None))
_w = Sheets(); _a, _b = _sh(["one"]), _sh(["two"]); _w.open(_a); _w.close(_a); _w.open(_b); _w.show_last(); _first = _w.up is _a
_w.show_last()
check("two sheets with replies: the button swaps them, nothing is lost", (_first, _w.up is _b, _w.kept is _a), (True, True, True))
_w = Sheets(); _a = _sh(["one"]); _w.open(_a); _w.close(_a); _w.now = 601; _w.open(_sh())
check("after ten minutes it is gone", (_w.offered(), _w.kept), (None, None))
_w = Sheets(); _a = _sh(pending=1, held=True); _w.open(_a); _w.close(_a)
check("a tap still held back when the sheet closes: nothing is sent, nothing is kept", (_a["pending"], _w.kept), (0, None))
_w = Sheets(); _a = _sh(pending=1); _w.open(_a); _w.close(_a); _w.batch(_a, []); _w.open(_sh())
check("the batch failed: the button says so (and its screens can be used again)", _w.offered(), "did not come")
_w = Sheets(); _a, _d = _sh(["one"]), _sh(["made up"], demo=True); _w.open(_a); _w.close(_a); _w.open(_d); _off = _w.offered(); _w.close(_d)
check("the self-test's sheet neither shows a real one nor pushes it out", (_off, _w.kept is _a), (None, True))
_w = Sheets(); _a, _b = _sh(["one"]), _sh(["two"]); _w.open(_a); _w.close(_a); _w.open(_b); _w.close(_a)
check("a sheet that is closed already does not close the next one (the moment after a copy)", _w.up is _b, True)
def memory_short(sheets):                                       # -[WPSheet _memoryShort] of the kept sheet
    k = sheets.kept
    if k and not k["pending"] and k["screens"] > 3: sheets.kept = None
_short = []
for _screens, _wait in ((12, 0), (3, 0), (12, 1)):
    _w = Sheets(); _a = _sh(["one"], pending=_wait); _a["screens"] = _screens; _w.open(_a); _w.close(_a); memory_short(_w)
    _short.append(_w.kept is _a)
check("iOS short of memory: only a long capture is let go, and never while its replies are being written",
      (_short, "if (gWPLast != me || me.pending > 0 || me.frames.count <= 3) return;" in _sheet,
       "UIApplicationDidReceiveMemoryWarningNotification" in _sheet), ([False, True, True], True, True))
_bub = _read("WPBubble.m")
_aside = _sheet.split("- (void)_putAside {")[1].split("\n}\n")[0]
_shut = _sheet.split("- (void)_close {")[1].split("\n}\n")[0]
check("those rules are the ones in WPSheet.m",
      ("kWPLastFor = 600;" in _sheet, "if (_allReplies.count == 0 && _pending == 0) return;" in _aside,
       "if (_demo && gWPLast && !gWPLast.demo) return;" in _aside, "last.demo != _demo) return nil;" in _sheet,
       _aside.index("gWPLast = self;") < _aside.index("viewControllers = @[];"),
       _shut.index("if (![self isUp]) return;") < _shut.index("[self _putAside];") < _shut.index("gWPWindow = nil;"),
       _gen.count("[self _batchDone];"), "if (up != self) [up _close];" in _sheet), (True, True, True, True, True, True, 2, True))
_present = _sheet.split("- (void)presentGlobally {")[1].split("\n}\n")[0]
check("a sheet that comes back is see-through, without a bar and laid out again, whatever UIKit tells it",
      ("nav.view.backgroundColor = UIColor.clearColor;" in _present, "[nav setNavigationBarHidden:YES animated:NO];" in _present,
       _present.index("BOOL again = self.isViewLoaded;") < _present.index("initWithRootViewController:self")
       < _present.index("makeKeyAndVisible") < _present.index("if (again) [self _showAnew];"),
       "[self.viewIfLoaded removeFromSuperview];" in _aside), (True, True, True, True))
check("nothing of a kept sheet is written to disk", any(w in _sheet.split("#pragma mark - the sheet closed last")[1].split("#pragma mark - on screen")[0]
      for w in ("writeTo", "NSUserDefaults", "NSData", "setValue")), False)
_adds = _bub.split("- (BOOL)_addedToWaitingSheet:(NSArray<UIImage *> *)shots {")[1].split("\n}\n")[0]
check("a tap and a hold both add to the sheet that waits for another screen, and only while it is there",
      (_bub.count("[self _addedToWaitingSheet:"), "if (![sheet isUp]) return NO;" in _adds,
       _bub.index("Nothing captured. Try again.") < _bub.index("[self _addedToWaitingSheet:frames]"),
       _bub.index("Couldn't read the screen. Try again.") < _bub.index("[self _addedToWaitingSheet:@[ shot ]]")), (2, True, True, True))
_stself, _strun = _read("stock/App/WASelfTest.m"), _read("stock/selftest.sh")
check("the Simulator checks the last replies and photographs them",
      ("[self _lastReplies:typingOut check:" in _stself, "11. screenshots that go together, and the last replies" in _stself,
       "shot 8-last-dark dark -wa-screen last" in _strun, "t.demoLast = [screen isEqualToString:@\"last\"];" in _read("stock/App/main.m")),
      (True,) * 4)

# ── answers that were cut off, and answers of a shape nobody expected ──
_api, _models, _ocrsrc, _was2 = _read("WMAPIClient.m"), _read("WMModels.m"), _read("WMOCR.m"), _was
def finished(raw):                                              # WMFinished
    at = raw.rfind("~~~")
    if at >= 0: return raw[:at + 3]
    t = raw.strip()
    return raw if t.startswith(("{", "[")) or '"replies"' in raw else ""
def cards(raw): return [c.strip() for c in raw.split("~~~") if c.strip()]
check("an answer stopped at its limit gives only the replies it finished",
      (cards(finished("first one\n~~~\nsecond one\n~~~\nthe third stops in the mid")), cards(finished("the first stops in the mid")),
       finished('{"replies": ["one", "tw')), (["first one", "second one"], [], '{"replies": ["one", "tw'))
_finished = _api.split("static NSString *WMFinished(NSString *raw) {")[1].split("\n}\n")[0]
check("that is what WMFinished does, and every provider's answer goes through it",
      ('rangeOfString:@"~~~" options:NSBackwardsSearch' in _finished, "return [raw substringToIndex:NSMaxRange(last)];" in _finished,
       'return json ? raw : @"";' in _finished, "_parseReplies:(cut ? WMFinished(answer) : answer)" in _api,
       "_parseReplies:(cut ? WMFinished(text) : text)" in _api, 'BOOL cut = [first[@"finish_reason"] isEqual:@"length"];' in _api,
       _api.count("replies = [self _chatReplies:json response:resp provider:@"), "if (replies.count == 0 && cut && cap < 16000 && attempt < 3) {" in _api),
      (True,) * 6 + (2, True))
def chat_text(j):                                               # -_chatReplies:, step by step, never indexing what is not there
    choices = j.get("choices") if isinstance(j, dict) else None
    first = choices[0] if isinstance(choices, list) and choices else None
    first = first if isinstance(first, dict) else {}
    message = first.get("message") if isinstance(first.get("message"), dict) else {}
    return message.get("content") if isinstance(message.get("content"), str) else ""
check("null, text or a list where a dictionary belongs: no replies, and no crash",
      [chat_text(j) for j in ({"choices": [{"message": None}]}, {"choices": [None]}, {"choices": "no"}, {"choices": []}, None, [],
                              {"choices": [{"message": {"content": None}}]}, {"choices": [{"message": {"content": "hi"}}]})], [""] * 7 + ["hi"])
_chat = _api.split("- (NSArray<NSString *> *)_chatReplies:")[1].split("\n}\n")[0]
check("each step of a server's answer is checked for its type, error texts too",
      ("[json isKindOfClass:[NSDictionary class]]" in _chat, "[choices isKindOfClass:[NSArray class]]" in _chat,
       "[first isKindOfClass:[NSDictionary class]]" in _chat, '[first[@"message"] isKindOfClass:[NSDictionary class]]' in _chat,
       '[message[@"content"] isKindOfClass:[NSString class]]' in _chat, '[@"message"][@"content"]' in _api,
       "if (![apiMsg isKindOfClass:[NSString class]]) apiMsg = nil;" in _api, "if (![api isKindOfClass:[NSString class]]) api = nil;" in _models),
      (True, True, True, True, True, False, True, True))
check("error messages name things that exist, each product its own",
      ([w for w in ("Regenerate", "key button on this page", "Settings > Wingman", '"API keys\\" in Wingman') if w in _api + _models],
       _api.count("[WMSettings keyPlace]"), '+ (NSString *)keyPlace { return @"in Settings (tap the provider' in _wms,
       '+ (NSString *)keyPlace { return @"in the Wingman app, under AI"; }' in _was2, "@\"AI\"" in _home,
       "[self _err:@\"No Claude API key" in _api), ([], 3, True, True, True, False))

# ── a long profile keeps its top, a long chat its end ──
_bounded = _api.split("static NSString *WMBounded(NSString *transcript, WMReplyMode mode) {")[1].split("\n}\n")[0]
def bounded(lines, mode, messaging=False):                      # WMBounded
    profile = mode in re.findall(r"WMReplyMode(\w+)", _bounded) and not messaging
    most = 41 if lines and lines[-1].startswith("PICKED (") else 40
    return lines if profile or len(lines) <= most else lines[-most:]
_long = [f"THEM: line {i}" for i in range(1, 58)]
_picked = _long + ["PICKED (shown over the box I type in, not a new message): THEM: line 3"]
check("57 lines: MatchME on a dating app gets all of them, Rizz the newest 40, MatchME in WhatsApp too",
      (len(bounded(_long, "MatchMe")), bounded(_long, "Rizz")[0], len(bounded(_long, "Rizz")), len(bounded(_long, "MatchMe", True))),
      (57, "THEM: line 18", 40, 40))
check("the swiped message's line is no message: 40 stay beside it", (len(bounded(_picked, "Rizz")), bounded(_picked, "Rizz")[-1] == _picked[-1],
      bounded(_picked, "Rizz")[0]), (41, True, "THEM: line 18"))
check("the reader hands over every line, and the cut is made where the vibe is known",
      ("out.count > 40" in _ocrsrc, "done(t, out.count, ordered);" in _ocrsrc, "transcript = WMBounded(transcript, mode);" in _api,
       _api.index("transcript = WMBounded(transcript, mode);") < _api.index("void (^cut)(NSArray<NSString *> *, NSError *)"),
       set(re.findall(r"WMReplyMode(\w+)", _bounded)) >= {"Icebreaker", "PhotoOpener", "MatchMe"}), (False, True, True, True, True))

# ── the tweak's Settings and its list of apps ──
_hold = _sheet.split("- (void)_writeHeld:(BOOL)held refine:")[1].split("\n#pragma mark")[0]
check("a second round keeps the photo style its reply was written in",
      ('NSInteger style = from ? [from[@"style"] integerValue] : _photoStyle;' in _hold, "WPPhotoStyleBrief(style)" in _hold,
       '@"style": @(style)' in _hold, "WPPhotoStyleBrief(_photoStyle)" in _hold), (True, True, True, False))
_setvc = _sheet.split("@implementation WPSettingsVC")[1].split("\n@end\n")[0]
_pick = _sheet.split("@implementation WPAppPickerVC")[1].split("\n@end\n")[0]
check("what is typed or ticked is kept however the page is left",
      [("- (void)viewWillDisappear:(BOOL)animated {\n    [super viewWillDisappear:animated];\n    [self _keepTyped];" in page) for page in (_setvc, _pick)]
      + ["if ([page respondsToSelector:@selector(_keepTyped)]) [(id)page _keepTyped];" in _shut,
         _shut.index("_keepTyped") < _shut.index("[self _putAside];"), 'forSettingKey:@"soundLikeMe"' in _setvc.split("- (void)_save {")[1]],
      [True, True, True, True, False])
_change2 = _setvc.split("- (void)_providerChanged {")[1].split("\n}\n")[0]
check("a key is kept for the provider its field was showing, before the switch changes anything",
      (_change2.index("[self _keepKey];") < _change2.index("[s saveProvider:p];") < _change2.index("_keyOf = p;") < _change2.index("_key.text ="),
       "[s saveKey:typed forProvider:_keyOf];" in _setvc), (True, True))
def keeps(typed, saved):                                        # -_keepKey
    t = typed.strip()
    return saved if len(t) < int(re.search(r"typed\.length < (\d+) \|\|", _setvc).group(1)) or re.search(r"\s", t) else t
check("a stray letter, an emptied field or other text from the clipboard does not replace a key",
      [keeps(t, "saved") for t in ("x", "", "see you at eight tonight then", " made-up-key-0123456789 ")], ["saved", "saved", "saved", "made-up-key-0123456789"])
_appsrc = _apps
_names = {k: re.findall(r'@"([^"]+)"', _appsrc.split(f"+ (BOOL){k}:(NSString *)bid {{")[1].split("\n}\n")[0]) for k in ("_looksLikeDating", "_looksLikeChat")}
def looks(bid, kind):                                           # +_id:has:
    b = bid.lower()
    words = re.split(r"[^a-z]+", b)
    return any(n in b if len(n) > 5 else n in words for n in _names[kind])
check("short names count only as a word of the ID, long ones anywhere",
      [looks(b, "_looksLikeDating") for b in ("com.narayana.health", "com.raya.app", "com.hilyard.notes", "co.hinge.app2", "org.aislemaps", "com.x.MyTinderDual")]
      + [looks(b, "_looksLikeChat") for b in ("com.slackline.sport", "com.Slack", "net.WhatsAppDual.x", "com.viber")],
      [False, True, False, True, False, True, False, True, True, True])
check("those rules are the ones in WMApps.m", ("t.length > 5 ? [b containsString:t] : [words containsObject:t]" in _appsrc,
      "[NSCharacterSet letterCharacterSet].invertedSet" in _appsrc, len(_names["_looksLikeDating"]), len(_names["_looksLikeChat"])), (True, True, 16, 23))
class Ticks:
    """The list of apps: a grey tick (known by itself), your own tick, none."""
    def __init__(self, known, chosen=(), hidden=()): self.known, self.chosen, self.hidden = set(known), set(chosen), set(hidden)
    def built_in(self, a): return a in self.known and a not in self.chosen
    def tap(self, a): (self.hidden if self.built_in(a) else self.chosen).symmetric_difference_update({a})
    def bubble(self, a): return (a in self.known or a in self.chosen) and a not in self.hidden
_t = Ticks({"slack"}); _steps = [_t.bubble("slack")]
for _ in range(2): _t.tap("slack"); _steps.append(_t.bubble("slack"))
_t.tap("notes"); _steps.append(_t.bubble("notes")); _t.tap("notes"); _steps.append(_t.bubble("notes"))
_t = Ticks({"hinge"}, chosen={"hinge"}); _t.tap("hinge"); _steps.append(_t.bubble("hinge")); _t.tap("hinge"); _steps.append(_t.bubble("hinge"))
check("a tap hides the bubble in an app it knows, another brings it back; other apps are ticked and unticked as before",
      _steps, [True, False, True, True, False, True, False])
check("the list, the settings and the bubble agree on that",
      ("NSMutableSet<NSString *> *set = [self _builtIn:bid] ? _hidden : _chosen;" in _pick, 'forSettingKey:@"hiddenApps"' in _pick,
       '_prefs[@"hiddenApps"]' in _wms, "- (NSArray<NSString *> *)hiddenApps { return @[]; }" in _was2,
       "!= WMAppKindNone && ![[WMSettings shared].hiddenApps containsObject:bid];" in _read("WPHost.m"), "hiddenApps" in _appsrc),
      (True, True, True, True, True, False))

# ── the iPhone 18 keyboard ──
_copy = _home.split("- (void)_copySettings {")[1].split("\n}\n")[0]
_opened = _panel.split("+ (void)noteKeyboardOpened:(BOOL)fullAccess {")[1].split("\n}\n")[0]
check("a picture nobody fetched is deleted when the keyboard opens as well",
      ("removeItemAtURL:left" in _opened, "[WAPanel noteKeyboardOpened:" in _kbd.split("- (void)keyboardWillAppear {")[1].split("\n}\n")[0]), (True, True))
check("copying the settings saves what is still being typed first", _copy.index("[self.view endEditing:YES];") < _copy.index("copySettingsForKeyboard"), True)
def word_before(b):                                             # WAWordBefore
    return re.search(r"(?:[^\W\d_]|['\u2019-])*$", b).group(0).lstrip("'\u2019-")
def word_after(a):                                              # WAWordAfter
    return re.match(r"(?:[^\W\d_]|['\u2019-])*", a).group(0).rstrip("'\u2019-")
def tap(before, after, word):                                   # a suggestion, in _barTapped:
    w = word_before(before); rest = word_after(after) if w else ""
    return before[:len(before) - len(w)] + word + ("" if rest else " "), after[len(rest):]
check("a suggestion takes the place of the whole word the cursor is in",
      [tap("Hel", "lo there", "Hello"), tap("I say hel", "", "hello"), tap("I say ", "hello", "so"), tap("don", "'t go", "don't"), tap("(hel", "lo)", "help")],
      [("Hello", " there"), ("I say hello ", ""), ("I say so ", "hello"), ("don't", " go"), ("(help", ")")])
_bar = _keys.split("- (void)_barTapped:(NSInteger)i {")[1].split("\n}\n")[0]
_refresh = _keys.split("- (void)_refreshBar {")[1].split("\n}\n")[0]
class SlowBox:
    """A text box that moves its cursor some beats late, as iOS may; deleting and typing act where the cursor is by then."""
    def __init__(self, before, after, late): self.before, self.after, self.late, self.now, self.moves = before, after, late, 0, []
    def move(self, n): self.moves.append((self.now + self.late, n)); self.settle()
    def settle(self):
        for m in [m for m in self.moves if m[0] <= self.now]:
            self.before, self.after = self.before + self.after[:m[1]], self.after[m[1]:]; self.moves.remove(m)
    def beat(self): self.now += 1; self.settle()
def tap_slow(before, after, w, late):                           # _barTapped: with the cursor inside a word, and _replace:with:tries:
    b = SlowBox(before, after, late); word, rest = word_before(before), word_after(after)
    b.move(len(rest))
    for tries in range(13):
        if tries: b.beat()
        if word_before(b.before) == word + rest and tries:
            b.before = b.before[:-len(word + rest)] + w; break
    return b.before + "|" + b.after
check("the cursor moves late: nothing is deleted before the whole word is in front of it, and never a letter of another word",
      [tap_slow("we say hel", "lo there", "hello", late) for late in (0, 1, 7, 99)],
      ["we say hello| there"] * 3 + ["we say hel|lo there"])
_replace = _keys.split("- (void)_replace:(NSString *)whole with:(NSString *)w tries:(NSInteger)tries {")[1].split("\n}\n")[0]
check("that is what the keyboard does, and it corrects nothing in there",
      (_bar.index("keyboardMoveCursor:(NSInteger)WACount(rest)") < _bar.index("[self _replace:[word stringByAppendingString:rest] with:w tries:0];"),
       "isEqualToString:whole];" in _replace and "if (there && (tries > 0 || ![WAStore isExtension])) {" in _replace,
       "} else if (tries < 12) {" in _replace, "[self _autocorrects] && !rest.length;" in _refresh,
       "word = [word stringByAppendingString:rest];" in _refresh, "_autoSpace = !rest.length;" in _bar), (True,) * 6)
_most = int(re.search(r"kMostCards = (\d+);", _panel).group(1))
def again(new, earlier):                                        # the completion in _runWithFrames:draft:
    out = list(new)
    if new:
        for r in earlier or []:
            if len(out) < _most and r not in out: out.append(r)
    return out
_sets = [[f"set {n} reply {i}" for i in range(3)] for n in range(7)]
_on = []
for _s in _sets: _on = again(_s, _on)
check("Again: the new replies on top, the earlier ones below, 15 at most, none twice; a failed one changes nothing",
      (again(["d", "a"], ["a", "b", "c"]), len(_on), _on[:3] == _sets[-1], _on[3:6] == _sets[-2], again([], ["a"])),
      (["d", "a", "b", "c"], 15, True, True, []))
_run = _panel.split("- (void)_runWithFrames:")[1].split("\n}\n")[0]
_ask = _engine.split("void (^ask)(NSString *) = ")[1].split("\n    };\n")[0]
check("the model is told the replies on show, only for that request, and all of them can be brought back",
      ("earlier = _showingReplies ? _replies : nil;" in _run, "shown:earlier" in _run, "last.replies = all;" in _run,
       _ask.index("[WMPrompts setShown:shown];") < _ask.index("generateRepliesWithProvider") < _ask.index("[WMPrompts setShown:nil];"),
       'if (i == _fresh) y = [self _addHeading:@"Earlier"' in _panel), (True,) * 5)
_load = _shots.split("+ (void)loadImagesFor:")[1].split("\n}\n")[0]
check("two or three screenshots are opened in the keyboard at the size they are sent, one alone and in the app in full",
      ("BOOL small = shots.count > 1 && [WAStore isExtension];" in _load, "small ? CGSizeMake(1568, 1568) : PHImageManagerMaximumSize" in _load,
       "small ? PHImageContentModeAspectFit : PHImageContentModeDefault" in _load, "1568" in _api), (True, True, True, True))
class Reader:
    """WAEngine's level: which reads were cut short last time, and for how long the level stays down."""
    def __init__(self): self.cut, self.cap, self.at, self.now = {}, None, None, 0.0
    def allowed(self): return 2 if self.cap is None or not 0 <= self.now - self.at <= 24 else self.cap
    def read(self, wanted, ends_well):
        level = min(wanted, self.allowed())
        if level == 0: return 0
        if ends_well: self.cut.pop(level, None)
        else:
            if self.cut.get(level): self.cap, self.at = level - 1, self.now
            self.cut[level] = True
        return level
_rd = Reader(); _seen = []
for _well in (False, True, False, False): _rd.read(2, _well); _seen.append(_rd.allowed())
_rd.now += 25; _seen.append(_rd.allowed()); _rd.read(2, False); _seen.append(_rd.allowed()); _rd.now += 25; _rd.read(2, True); _rd.read(2, False); _seen.append(_rd.allowed())
check("one interrupted read changes nothing, two in a row lower the reader for a day; then it gets another try",
      _seen, [2, 2, 2, 1, 2, 1, 2])
_level = _engine.split("+ (void)_noteCutShort {")[1].split("+ (NSInteger)selfTestCutShortAt:")[0]
check("those rules are the ones in WAEngine.m",
      ("BOOL twice = [ud boolForKey:WACutKey(died)];" in _level, "if (twice) {" in _level, "[ud setInteger:died - 1 forKey:kWACapKey];" in _level,
       "if (!v || age < 0 || age > 24 * 3600) return 2;" in _level, "removeObjectForKey:WACutKey(level)];" in _engine.split("readFrames:frames fast:")[1]), (True,) * 5)

# ── the API keys of the iPhone 18 app ──
class Vault:
    """WASettings: the settings file, the Keychain item, and the note the keyboard leaves once it has opened it."""
    def __init__(self, plain=None, open_app=True, open_kb=True): self.file, self.item, self.moved, self.stop, self.open = plain, {}, False, False, {"app": open_app, "kb": open_kb}
    def write(self, who, keys):
        if not self.open[who]: return False
        self.item = dict(keys); return True
    def reload(self, who):
        prefs, keys = dict(self.file or {}), None
        if who == "app" and not self.moved: return prefs, None
        keys = dict(self.item) if self.open[who] else {}         # a group that is not ours: "no such item"
        rest = {k: v for k, v in prefs.items() if not k.endswith("APIKey")}
        plain = len(rest) != len(prefs)
        if not plain and self.moved: return prefs, keys
        for k, v in prefs.items():
            if k.endswith("APIKey"): keys.pop(k, None); keys.update({k: v} if v.strip() else {})
        if not self.write(who, keys): return prefs, (keys if self.moved else None)
        self.moved = True
        if self.stop: raise SystemError("ended here")            # iOS ends the process in the middle of the move
        if plain: self.file = prefs = rest
        return prefs, keys
    def key(self, who, name):
        prefs, keys = self.reload(who)
        return (prefs[name] if name in prefs else (keys or {}).get(name, "")).strip()
    def save(self, who, name, value):
        prefs, keys = self.reload(who); d = dict(prefs); d[name] = value
        if keys is not None and name.endswith("APIKey"):
            new = {k: v for k, v in keys.items() if k != name}; new.update({name: value} if value.strip() else {})
            if self.write(who, new): del d[name]
        self.file = d; self.reload(who)
_v = Vault({"claudeAPIKey": "made-up", "myCity": "Testville"})
_before = (_v.key("app", "claudeAPIKey"), "claudeAPIKey" in _v.file)
_kbkey = _v.key("kb", "claudeAPIKey"); _after = (_v.key("app", "claudeAPIKey"), _v.file)
check("the key moves out of the settings when the keyboard opens, and both still have it",
      (_before, _kbkey, _after), (("made-up", True), "made-up", ("made-up", {"myCity": "Testville"})))
_v.save("app", "claudeAPIKey", "made-up-2"); _v.save("app", "myCity", "Elsewhere")
check("a new key typed in the app reaches the keyboard without passing through the settings",
      (_v.key("kb", "claudeAPIKey"), _v.file), ("made-up-2", {"myCity": "Elsewhere"}))
_v.save("app", "claudeAPIKey", ""); check("a key that is taken away is gone for both", (_v.key("app", "claudeAPIKey"), _v.key("kb", "claudeAPIKey")), ("", ""))
_v = Vault({"claudeAPIKey": "made-up"}, open_kb=False); _v.reload("kb")
check("a Keychain the keyboard cannot open: nothing moves, and the keyboard keeps its key",
      (_v.key("kb", "claudeAPIKey"), _v.moved, _v.file), ("made-up", False, {"claudeAPIKey": "made-up"}))
_v = Vault({"claudeAPIKey": "made-up"}, open_app=False); _v.reload("kb"); _v.save("app", "claudeAPIKey", "made-up-2")
check("one only the app cannot open: a key pasted there still reaches the keyboard", _v.key("kb", "claudeAPIKey"), "made-up-2")
_v = Vault({"claudeAPIKey": "made-up"}); _v.reload("kb"); _file, _v.file, _v.moved = _v.file, None, False
_v.reload("app"); _hid = dict(_v.item); _v.file, _v.moved = _file, True
check("settings the app cannot read (before the first unlock) cost no key", (_hid, _v.key("app", "claudeAPIKey")), ({"claudeAPIKey": "made-up"}, "made-up"))
_v = Vault({"claudeAPIKey": "made-up", "kimiAPIKey": "made-up-k"}); _v.reload("kb"); _v.file, _v.moved = None, False
_v.save("app", "claudeAPIKey", "made-up-2")
check("deleted and installed again: the keys are back, and one typed since then counts",
      (_v.key("kb", "claudeAPIKey"), _v.key("kb", "kimiAPIKey"), _v.file), ("made-up-2", "made-up-k", {}))
_v = Vault({"claudeAPIKey": "made-up"}); _v.stop = True
try: _v.reload("kb")
except SystemError: pass
_v.stop = False
check("ended in the middle of the move: the key is still in both places, and the next opening ends it",
      (_v.file, _v.item, _v.key("app", "claudeAPIKey"), _v.file), ({"claudeAPIKey": "made-up"}, {"claudeAPIKey": "made-up"}, "made-up", {}))
_rel = _was2.split("- (void)reload {")[1].split("\n}\n")[0]
check("those rules are the ones in WASettings.m: moved only by a side that read back what it wrote, and the keyboard goes first",
      ("return st == errSecSuccess && [WAVaultRead() isEqualToDictionary:keys];" in _was2, "if (!kb && !moved) return;" in _rel,
       "SecItemDelete" not in _was2, _rel.index("if (!WAVaultWrite(keys)) { if (!moved) _keys = nil; return; }")
       < _rel.index("[ud setBool:YES forKey:kWAMovedKey];") < _rel.index("[ud setObject:rest"),
       "if (st == errSecItemNotFound) return @{};" in _was2, "(__bridge id)kSecAttrAccessGroup: [WAStore groupID]" in _was2), (True,) * 6)
check("the item stays on this phone, and no key is ever logged",
      ("kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in _was2, "WAStore log" in _was2, _home.count('[WAStore log:@"API key saved"];')), (True, False, 1))
check("the Simulator checks the keys, the cursor inside a word and the reader's level",
      ("wa.keysInKeychain" in _stself, "selfTestTapBar:" in _stself, "selfTestCutShortAt:2" in _stself, "it stays in the settings while" in _stself), (True,) * 4)
check("... and that the reader finds the same chat in the smaller pictures",
      ("[self _smallReading:sample full:transcript out:o check:check then:^{" in _stself, "k = MIN(1, 1568 / MAX(w, h));" in _stself), (True, True))

# ───────────────────────── the version that lives inside an app (inapp/) ─────────────────────────
_built = re.search(r'SRC="(.*?)"', _read("inapp/build.sh"), re.S).group(1).split()
_insrc = {n: _read(n) for n in _built}
check("inside an app: the tweak's sheet, reader and requests are in it, SpringBoard's side is not",
      ({"WPSheet.m", "WMOCR.m", "WMAPIClient.m", "WMPrompts.m", "WMModels.m"} <= set(_built),
       {"Tweak.x", "WPHost.m", "WPFocus.m", "WPScroll.m", "WPSelfTest.m", "WMSettings.m", "stock/Shared/WAStore.m"} & set(_built)), (True, set()))
check("no block is held weakly anywhere in it (the October crash)",
      [n for n, s in _insrc.items() if re.search(r"__weak\s+__block|__block\s+__weak|__weak\s+\w[\w ]*\(\s*\^", s)], [])
check("nothing of the app is hooked or replaced, and no button of the app is ever pressed",
      ([n for n, s in _insrc.items() if re.search(r"method_setImplementation|method_exchangeImplementations|class_replaceMethod|MSHook", s)],
       "sendActionsForControlEvents" in _insrc["inapp/WIApp.m"]), ([], False))
_pic = _insrc["inapp/WIApp.m"][_insrc["inapp/WIApp.m"].index("+ (UIImage *)pictureOfLongEdge:"):]
_pic = _pic[:_pic.index("#pragma mark")]
check("what the app keeps out of screenshots is painted over after everything is drawn, and never opened up",
      (0 < _pic.index("WILookForClosed(") < _pic.index("drawViewHierarchyInRect") < _pic.index("WIPaintClosed("),
       [n for n, s in _insrc.items() if n.startswith("inapp/") and re.search(r"setDisableUpdateMask|[Ss]ecureTextEntry\s*(=[^=]|:)", s)]), (True, []))
check("... and the model hears what the grey is, only when a picture has such a place",
      ("if (gWMLeftOut && hasImages)" in _read("WMPrompts.m"), "[WMPrompts setLeftOut:[WIApp leftOutOf:frames]];" in _insrc["WPSheet.m"]), (True, True))
# a part of the page, framed with a finger (inapp/WIPick.m)
def inside(line, frame):                                # WMOCR WMInside: line (minX, maxX, top, bottom), frame (x, y, w, h)
    a, b, top, bottom = line
    x, y, w, h = frame
    if not y <= (top + bottom) / 2 <= y + h: return False
    return min(b, x + w) - max(a, x) >= 0.5 * min(b - a, w)
_page = {"hers above": (0.05, 0.50, 0.30, 0.316), "mine": (0.55, 0.95, 0.36, 0.376), "hers": (0.05, 0.62, 0.42, 0.436),
         "hers, second line": (0.05, 0.40, 0.444, 0.460), "her time": (0.52, 0.60, 0.447, 0.458), "mine below": (0.60, 0.95, 0.50, 0.516),
         "a wide answer": (0.05, 0.95, 0.60, 0.63)}
def picked(*frame): return [n for n, l in _page.items() if inside(l, frame)]
check("a frame keeps what is in it, drawn a little too tight or too wide, and nothing from the other side of a row",
      (picked(0.03, 0.41, 0.62, 0.06), picked(0.09, 0.424, 0.50, 0.03), picked(0.0, 0.34, 0.45, 0.10), picked(0.5, 0.34, 0.5, 0.10),
       picked(0.03, 0.59, 0.35, 0.05), picked(0.0, 0.0, 1.0, 1.0) == list(_page), picked(0.0, 0.70, 1.0, 0.2)),
      (["hers", "hers, second line", "her time"], ["hers", "hers, second line", "her time"], ["hers"], ["mine"], ["a wide answer"], True, []))
_ocrin, _pick, _psheet = _read("WMOCR.m"), _insrc["inapp/WIPick.m"], _insrc["WPSheet.m"]
check("WMOCR.m does what the model above does, and reads a part on the page it was cut from",
      ("if (mid < CGRectGetMinY(only) || mid > CGRectGetMaxY(only)) return NO;" in _ocrin,
       "CGFloat shared = MIN(b, CGRectGetMaxX(only)) - MAX(a, CGRectGetMinX(only));" in _ocrin,
       "return shared >= 0.5 * MIN(b - a, only.size.width);" in _ocrin,
       "if ([self pageOf:asked]) { img = [self pageOf:asked]; only = [self frameOf:asked]; }" in _ocrin,
       "return [self _messagesInImage:asked fast:YES];" in _ocrin), (True,) * 5)
check("the page to draw on is a picture like every other, with the closed places painted over, and there is no second way to one",
      ("[WIApp pictureOfLongEdge:CGFLOAT_MAX]" in _pick,
       [w for w in ("drawViewHierarchy", "renderInContext", "snapshotView", "CreateScreen", "disableUpdateMask", "IOSurface") if w in _pick],
       "for (NSValue *v in objc_getAssociatedObject(picture, &kWILeftOut)) {" in _insrc["inapp/WIApp.m"]), (True, [], True))
_ask4 = _psheet[_psheet.index("if (parts.count) {"):]
_ask4 = _ask4[:_ask4.index("[WMOCR readFrames:frames fast:fastOCR")]
check("only the parts are sent, and whole screens I left on the sheet beside them; whose words they are is read carefully",
      ("[WMOCR readFrames:parts fast:NO completion:" in _ask4, "[before arrayByAddingObjectsFromArray:ordered ?: parts]" in _ask4,
       "pageOf" in _ask4, "if (_frames.count == 1 && ![WMOCR pageOf:_frames[0]]) [_frames removeAllObjects];" in _psheet), (True, True, False, True))
_close2 = _psheet.split("- (void)_close {")[1].split("\n}")[0]
check("the same vibe asked of another part is a new question, not a second tap on the one being written",
      _psheet.index('ticket = [ticket stringByAppendingFormat:@"|%p", (void *)f];') < _psheet.index("if ([_inFlight containsObject:ticket])"), True)
check("the page goes with the sheet, so it is in no picture for the app switcher", 0 < _close2.index("[WIPick cancel];") < _close2.index("gWPWindow.hidden = YES;"), True)
_wmp = _read("WMPrompts.m")
check("a model is told that sides mean nothing in a piece, and is not sent looking for them there; the tweak knows no parts",
      ("Inside a piece left and right say nothing, so the rules about bubble sides do not hold there." in _wmp,
       "} else if (hasImages && WM_PARTS) {" in _wmp, "#else%s#define WM_PARTS 0%s#endif" % (("\r\n",) * 2 if "\r\n" in _wmp else ("\n",) * 2) in _wmp),
      (True, True, True))
check("a field of one line is the box only while I type in it, and never one for a password, a number or a code",
      ("[v isKindOfClass:[UITextField class]] && v.isFirstResponder && WIForWords" in _insrc["inapp/WIApp.m"],
       "f.isSecureTextEntry || f.textContentType.length" in _insrc["inapp/WIApp.m"]), (True, True))
check("it names the app it is in, not WhatsApp",
      [n for n in ("inapp/WIApp.m", "WPSheet.m", "WPBubble.m") if re.search(r'@"[^"\n]*WhatsApp[^"\n]*"', _insrc[n])], [])
check("a tapped reply waits for the sheet to go, and a search field is no message box",
      ("[self _close];\n            [WIApp typeReply:reply];" in _insrc["WPSheet.m"], 'rangeOfString:@"search"' in _insrc["inapp/WIApp.m"]), (True, True))

_ver = re.search(r'kWPVersion = @"(.*?)"', _sheet).group(1)
check("tweak version is the same in control and WPSheet.m", re.search(r"Version: (\S+)", _read("control")).group(1), _ver)

print("\n" + ("ALL PASSED" if FAIL == 0 else f"{FAIL} FAILED"))
sys.exit(1 if FAIL else 0)
