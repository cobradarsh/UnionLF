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

print("\n" + ("ALL PASSED" if FAIL == 0 else f"{FAIL} FAILED"))
sys.exit(1 if FAIL else 0)
