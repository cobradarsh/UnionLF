#!/usr/bin/env python3
"""Made-up chats drawn as phone screenshots, for the on-phone checks (`ocrfile` and `gen` in WPSelfTest.m).

    python tools/make_test_chats.py <out dir> [--set reader|vibes] [--keyboards <dir>]

Every picture is 1290 x 2796 (an iPhone Pro Max screen) in the look of WhatsApp, Hinge, Instagram or iMessage,
with or without the keyboard up. Beside the pictures go
    expected.json   for each picture, who said what, in order
    keyboard.txt    for each picture, where its keyboard begins (0-1, 1 = no keyboard): what SpringBoard tells
                    the tweak about a real capture. The phone's `ocrfile` uses it when it is in the folder;
                    without it the reader has the picture alone, as the stock app does.
tools/check_test_chats.py compares what the phone's reader made of the pictures with expected.json.

--keyboards: a folder of REAL keyboards, pasted under the drawn chats in place of the drawn keyboard. Each is a
whole-screen picture <tag>.png with <tag>.json beside it: {"screen": [w, h], "keyboard": [x, y, w, h]} in points
(what the CI job "Keyboard pictures (Simulator)" saves), and optionally "look": "light" | "dark" | "any" and
"bar": false for a keyboard without its row of suggested words. Tags used: ios18_light, ios18_dark,
ios18_light_nobar, ios18_dark_nobar, ios27_light, ios27_dark, themed (any of them may be missing).
Nothing here is a real conversation."""
import glob, io, json, os, sys
from PIL import Image, ImageDraw, ImageFont

S = 3
W, H = 430 * S, 932 * S
FONTS = "C:/Windows/Fonts/"
_cache = {}


def font(pt, bold=False, emoji=False):
    key = (pt, bold, emoji)
    if key not in _cache:
        name = "seguiemj.ttf" if emoji else ("segoeuib.ttf" if bold else "segoeui.ttf")
        _cache[key] = ImageFont.truetype(FONTS + name, int(round(pt * S)))
    return _cache[key]


def is_emoji(ch):
    o = ord(ch)
    return o >= 0x1F000 or 0x2600 <= o <= 0x27BF or o in (0x200D, 0xFE0F, 0x2B50, 0x2764)


def runs(text):
    out, cur, kind = [], "", None
    for ch in text:
        k = is_emoji(ch)
        if kind is None or k == kind:
            cur += ch
        else:
            out.append((cur, kind))
            cur = ch
        kind = k
    if cur:
        out.append((cur, kind))
    return out


def text_w(text, pt, bold=False):
    return sum(font(pt, bold, e).getlength(t) for t, e in runs(text))


def draw_text(d, x, y, text, pt, fill, bold=False):
    for t, e in runs(text):
        f = font(pt, bold, e)
        if e:
            d.text((x, y + pt * S * 0.12), t, font=f, embedded_color=True)
        else:
            d.text((x, y), t, font=f, fill=fill)
        x += f.getlength(t)
    return x


def wrap(text, pt, maxw):
    lines, cur = [], ""
    for word in text.split(" "):
        trial = (cur + " " + word).strip()
        if cur and text_w(trial, pt) > maxw:
            lines.append(cur)
            cur = word
        else:
            cur = trial
    if cur:
        lines.append(cur)
    return lines


STYLES = {
    # x positions in points on a 430 pt wide screen
    "whatsapp": dict(bg="#0B141A", bar="#1F2C34", bar_fg="#E9EDEF", header=103, name_x=98, name_y=56, name_centre=False,
                     them_bg="#1F2C34", them_fg="#E9EDEF", me_bg="#005C4B", me_fg="#E9EDEF", them_x=10, me_right=10,
                     pad_x=11, pad_y=7, pt=17, maxw=0.80, times=True, avatar=0, label=None, hint="", input_h=56,
                     dark=True, tabs=False, radius=16, gap_same=3, gap_other=10),
    "hinge": dict(bg="#FFFFFF", bar="#FFFFFF", bar_fg="#1A1A1A", header=150, name_x=0, name_y=58, name_centre=True,
                  them_bg="#F1EFEC", them_fg="#1A1A1A", me_bg="#5A3A66", me_fg="#FFFFFF", them_x=62, me_right=16,
                  pad_x=15, pad_y=12, pt=17, maxw=0.68, times=False, avatar=36, label="Sent", hint="Send a message",
                  input_h=62, dark=False, tabs=True, radius=20, gap_same=6, gap_other=16),
    "instagram": dict(bg="#000000", bar="#000000", bar_fg="#F5F5F5", header=104, name_x=92, name_y=56, name_centre=False,
                      them_bg="#262626", them_fg="#F5F5F5", me_bg="#3797F0", me_fg="#FFFFFF", them_x=54, me_right=14,
                      pad_x=13, pad_y=9, pt=16, maxw=0.68, times=False, avatar=28, label="Seen", hint="Message...",
                      input_h=58, dark=True, tabs=False, radius=20, gap_same=3, gap_other=14),
    "imessage": dict(bg="#FFFFFF", bar="#F6F6F6", bar_fg="#000000", header=108, name_x=0, name_y=84, name_centre=True,
                     them_bg="#E9E9EB", them_fg="#000000", me_bg="#0A84FF", me_fg="#FFFFFF", them_x=16, me_right=16,
                     pad_x=13, pad_y=8, pt=17, maxw=0.72, times=False, avatar=0, label="Delivered", hint="iMessage",
                     input_h=52, dark=False, tabs=False, radius=18, gap_same=3, gap_other=12),
}


def keyboard(d, top, dark):
    """An iOS style keyboard: suggestion bar, three rows of letters, the bottom row."""
    bg, key, fg, grey = ("#2B2B2D", "#6B6B6E", "#FFFFFF", "#464648") if dark else ("#D1D3D9", "#FFFFFF", "#000000", "#ABB0BA")
    d.rectangle([0, top * S, W, H], fill=bg)
    for i, word in enumerate(("I", "The", "I'm")):
        cx = (430 / 6) * (2 * i + 1)
        d.text(((cx * S) - text_w(word, 17) / 2, (top + 12) * S), word, font=font(17), fill=fg)
    y = top + 46
    rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    kw, kh, gap = 37.4, 43, 5.6
    for r, row in enumerate(rows):
        x = (430 - (len(row) * kw + (len(row) - 1) * gap)) / 2
        for ch in row:
            d.rounded_rectangle([x * S, y * S, (x + kw) * S, (y + kh) * S], radius=5 * S, fill=key)
            d.text(((x + kw / 2) * S - text_w(ch, 22) / 2, (y + 5) * S), ch, font=font(22), fill=fg)
            x += kw + gap
        y += kh + 11
    for label, x0, x1, fill in (("123", 4, 96, grey), ("space", 102, 328, key), ("return", 334, 426, grey)):
        d.rounded_rectangle([x0 * S, y * S, x1 * S, (y + kh) * S], radius=5 * S, fill=fill)
        d.text((((x0 + x1) / 2) * S - text_w(label, 16) / 2, (y + 10) * S), label, font=font(16), fill=fg)


KEYBOARDS = {}      # tag -> the real keyboard from its top edge down, W pixels wide, and what is known of it


def load_keyboards(folder):
    for path in sorted(glob.glob(os.path.join(folder, "*.png"))):
        side = path[:-4] + ".json"
        if not os.path.exists(side):
            continue
        info = json.load(io.open(side, encoding="utf-8"))
        shot = Image.open(path).convert("RGB")
        scale = shot.size[0] / info["screen"][0]
        part = shot.crop((0, int(round(info["keyboard"][1] * scale)), shot.size[0], shot.size[1]))
        part = part.resize((W, int(round(part.size[1] * W / part.size[0]))), Image.LANCZOS)
        tag = os.path.basename(path)[:-4]
        look = info.get("look") or ("dark" if "dark" in tag else "light")
        KEYBOARDS[tag] = dict(img=part, look=look, bar=info.get("bar", "nobar" not in tag))


def emoji_keyboard(d, top, dark):
    """The emoji keyboard: its search box, a title, rows of emoji, ABC at the bottom. No ten keys in it."""
    bg, box, fg, grey = ("#2B2B2D", "#3F3F42", "#FFFFFF", "#9A9AA0") if dark else ("#D1D3D9", "#E4E5EA", "#000000", "#6C6C70")
    d.rectangle([0, top * S, W, H], fill=bg)
    d.rounded_rectangle([10 * S, (top + 8) * S, 420 * S, (top + 44) * S], radius=10 * S, fill=box)
    d.text((44 * S, (top + 15) * S), "Search Emoji", font=font(17), fill=grey)
    d.text((14 * S, (top + 56) * S), "FREQUENTLY USED", font=font(12, True), fill=grey)
    faces = "\U0001F602\U0001F60D\U0001F62D\U0001F64F\U0001F525\U0001F44D\U0001F605\U0001F389"
    for r in range(4):
        for c in range(8):
            d.text(((16 + c * 51) * S, (top + 80 + r * 46) * S), faces[(r + c) % 8], font=font(30, emoji=True),
                   embedded_color=True)
    d.text((16 * S, (top + 272) * S), "ABC", font=font(16), fill=fg)


def render(style, name, msgs, kb=None, draft="", label=True, words=("I", "The", "I'm")):
    """msgs: (who, text) with who 'me' / 'them' / 'date'. Drawn bottom up, the last message just above the box
    to type in, as a chat scrolled to its end looks. kb: None (keyboard down), "drawn", "emoji", or the tag of a
    real keyboard. draft: what is typed in the box and not sent, "\n" between its lines.
    Returns the picture, the messages that are on it, and where the keyboard and the box begin (0-1)."""
    st = STYLES[style]
    img = Image.new("RGB", (W, H), st["bg"])
    d = ImageDraw.Draw(img)
    pt, lh = st["pt"], st["pt"] * 1.30
    real = KEYBOARDS.get(kb)
    if real:
        kb_top = (H - real["img"].size[1]) / S
    else:
        kb_top = (932 - 346) if kb else 932 - 34
    typed_lines = draft.split("\n") if draft else []
    input_h = st["input_h"] + 21 * max(0, len(typed_lines) - 1)
    box_top = kb_top - input_h

    # the conversation, bottom up
    y = box_top - 12
    shown = []
    last_me = max((i for i, m in enumerate(msgs) if m[0] == "me"), default=-1)
    for i in range(len(msgs) - 1, -1, -1):
        who, text = msgs[i]
        if who == "date":
            y -= 30
            if y < st["header"] + 8:
                break
            d.text((W / 2 - text_w(text, 12) / 2, y * S), text, font=font(12), fill="#8A8A8E")
            y -= 12
            continue
        mine = who == "me"
        if mine and i == last_me and st["label"] and label and i == len(msgs) - 1:
            y -= 18
            d.text(((430 - st["me_right"] - 2) * S - text_w(st["label"], 12), y * S), st["label"], font=font(12), fill="#8A8A8E")
            y -= 3
        stamp = ("9:%02d PM" % (10 + i)) if st["times"] else ""
        stamp_w = (text_w(stamp, 11) / S + (22 if mine else 8)) if stamp else 0
        maxw = 430 * st["maxw"] - 2 * st["pad_x"]
        lines = wrap(text, pt, maxw * S)
        widths = [text_w(l, pt) / S for l in lines]
        inline = stamp and widths[-1] + stamp_w <= maxw
        body_w = max(widths + ([widths[-1] + stamp_w] if inline else [stamp_w]))
        bw = body_w + 2 * st["pad_x"]
        bh = len(lines) * lh + 2 * st["pad_y"] + (0 if (inline or not stamp) else 15)
        top = y - bh
        if top < st["header"] + 6:
            break
        x0 = (430 - st["me_right"] - bw) if mine else st["them_x"]
        d.rounded_rectangle([x0 * S, top * S, (x0 + bw) * S, y * S], radius=st["radius"] * S,
                            fill=st["me_bg"] if mine else st["them_bg"])
        ty = top + st["pad_y"]
        for l in lines:
            draw_text(d, (x0 + st["pad_x"]) * S, ty * S, l, pt, st["me_fg"] if mine else st["them_fg"])
            ty += lh
        if stamp:
            sx = (x0 + bw - st["pad_x"]) * S - text_w(stamp, 11) - (14 * S if mine else 0)
            sy = (y - st["pad_y"] - 13) * S
            d.text((sx, sy), stamp, font=font(11), fill="#9FB3B0" if mine else "#8696A0")
            if mine:
                d.text((sx + text_w(stamp, 11) + 2 * S, sy), "\u2713\u2713", font=ImageFont.truetype(FONTS + "seguisym.ttf", 11 * S), fill="#53BDEB")
        if st["avatar"] and not mine and (i == len(msgs) - 1 or msgs[i + 1][0] != "them"):
            a = st["avatar"]
            d.ellipse([14 * S, (y - a) * S, (14 + a) * S, y * S], fill="#C9A27E")
        shown.append({"who": "ME" if mine else "THEM", "text": text})
        nxt = msgs[i - 1][0] if i > 0 else None
        y = top - (st["gap_same"] if nxt == who else st["gap_other"])
    shown.reverse()

    # header
    d.rectangle([0, 0, W, st["header"] * S], fill=st["bar"])
    d.text((40 * S, 14 * S), "9:41", font=font(16, True), fill=st["bar_fg"])
    d.rounded_rectangle([152 * S, 11 * S, 278 * S, 48 * S], radius=18 * S, fill="#000000")     # the island
    d.text((14 * S, (st["name_y"] - 8) * S), "\u2039", font=font(30), fill="#3797F0" if st["dark"] else "#0A84FF")
    if st["name_centre"]:
        d.text((W / 2 - text_w(name, 18, True) / 2, st["name_y"] * S), name, font=font(18, True), fill=st["bar_fg"])
    else:
        d.ellipse([48 * S, (st["name_y"] - 6) * S, 86 * S, (st["name_y"] + 32) * S], fill="#C9A27E")
        d.text((st["name_x"] * S, st["name_y"] * S), name, font=font(17, True), fill=st["bar_fg"])
    if st["tabs"]:
        for word, cx in (("Chat", 115), ("Profile", 315)):
            d.text((cx * S - text_w(word, 16, True) / 2, 116 * S), word, font=font(16, True),
                   fill="#1A1A1A" if word == "Chat" else "#9A9A9A")
        d.line([0, 149 * S, W, 149 * S], fill="#E5E5E5", width=S)

    # the box to type in, and the keyboard
    d.rectangle([0, box_top * S, W, H], fill=st["bar"])
    field = [52 * S, (box_top + 8) * S, (430 - 56) * S, (box_top + input_h - 8) * S]
    d.rounded_rectangle(field, radius=18 * S, outline="#3A3A3C" if st["dark"] else "#C7C7CC", width=S,
                        fill="#1C1C1E" if st["dark"] else "#FFFFFF")
    d.ellipse([12 * S, (box_top + input_h - 42) * S, 40 * S, (box_top + input_h - 14) * S], outline="#8A8A8E", width=2 * S)
    for k, typed in enumerate(typed_lines or ([st["hint"]] if st["hint"] else [])):
        d.text((field[0] + 12 * S, (box_top + st["input_h"] / 2 - 12 + 21 * k) * S), typed, font=font(16),
               fill=(st["me_fg"] if st["dark"] else "#000000") if draft else "#8A8A8E")
    if real:
        img.paste(real["img"], (0, H - real["img"].size[1]))
        if real["bar"] and words:
            ink = {"dark": "#FFFFFF", "light": "#000000"}.get(real["look"], "#E9C985")
            for i, word in enumerate(words):
                cx = (430 / 6) * (2 * i + 1)
                d.text(((cx * S) - text_w(word, 17) / 2, (kb_top + 11) * S), word, font=font(17), fill=ink)
    elif kb == "emoji":
        emoji_keyboard(d, kb_top, st["dark"])
    elif kb:
        keyboard(d, kb_top, st["dark"])
    else:
        d.rounded_rectangle([146 * S, 918 * S, 284 * S, 923 * S], radius=3 * S, fill="#FFFFFF" if st["dark"] else "#000000")
    return img, shown, (kb_top / 932 if kb else 1.0), box_top / 932


# Older lines that fill the screen, as a real chat does. Every picture ends with one of the tails below.
FILLER = [
    ("them", "Hey! How was your weekend?"),
    ("me", "Pretty good, went on a long drive out of the city"),
    ("them", "Ooh nice. Where to?"),
    ("me", "Nandi hills, left at five to catch the sunrise"),
    ("them", "Five in the morning?? You are braver than me"),
    ("me", "It was worth it, I promise"),
    ("date", "Today"),
]

TAILS = {
    # she sent several in a row after mine, the newest a question to me
    "three_in_a_row": [("them", "Okay so I finally tried that ramen place you told me about"),
                       ("me", "And? Was I right or was I right"),
                       ("them", "You were annoyingly right"),
                       ("them", "The spicy miso was unreal"),
                       ("them", "What do you usually order there?")],
    # I spoke last, with a question of my own
    "mine_last": [("them", "I am more of a mountains person honestly"),
                  ("me", "Mountains over beaches, respect"),
                  ("me", "Ever done a sunrise trek?")],
    # her newest is one short word under a longer one
    "short_newest": [("me", "I make a decent pasta, not to brag"),
                     ("them", "Decent? That is a low bar for a first impression"),
                     ("them", "Prove it")],
    # my long message, then two short ones of hers
    "long_mine_short_hers": [("them", "How was the trip?"),
                             ("me", "Long story. Missed the first train, made friends with a chai seller and somehow "
                                    "ended up at a wedding I was not invited to"),
                             ("them", "WHAT"),
                             ("them", "You cannot just leave it there")],
    # my newest is one short word
    "mine_short_last": [("them", "Fine, you pick the place then"),
                        ("me", "Deal")],
    # her newest is long and nearly as wide as the bubble can be
    "long_newest": [("me", "So what are you doing this Saturday"),
                    ("them", "Nothing planned yet, I was thinking of finally visiting that bookstore cafe in "
                             "Indiranagar everyone keeps talking about, have you been?")],
    # an emoji only message of hers at the very end
    "emoji_newest": [("me", "I just burnt my toast for the third time this week"),
                     ("them", "How do you even manage that"),
                     ("them", "\U0001F602\U0001F602\U0001F602")],
    # she asks me the same kind of question twice over
    "question_to_me": [("me", "Sunday was mostly cricket and a nap"),
                       ("them", "Haha sounds ideal"),
                       ("them", "What is your idea of a perfect Sunday?")],
}


def real(kind, style):
    """The tag of a real keyboard of this kind ("themed", "ios18", "ios18_nobar", "ios27") for this look, or None."""
    look = "dark" if STYLES[style]["dark"] else "light"
    base, _, rest = kind.partition("_")
    for tag in (kind, "_".join(x for x in (base, look, rest) if x)):
        if tag in KEYBOARDS:
            return tag
    return None


DRAFT = "Honestly the tonkotsu"
DRAFT2 = "Honestly the tonkotsu, but only\nwhen I am really hungry"
DRAFT_WORDS = ("\u201ctonkotsu\u201d", "tonkatsu", "tonkotsu's")


def reader_set():
    """(name, look, messages, keyboard, typed and not sent, the box counts as keyboard) for every picture:
    each ending in each look with the keyboard down, and up in every keyboard there is. What the reader makes
    of each is compared with what was drawn."""
    out = []
    for style in STYLES:
        for tail, lines in TAILS.items():
            msgs = FILLER + lines
            out.append(("%s_%s" % (style, tail), style, msgs, None, "", False))
            if not KEYBOARDS:
                out.append(("%s_%s_kb" % (style, tail), style, msgs, "drawn", "", False))
            for short, kind in (("kbt", "themed"), ("kb18", "ios18")):
                if real(kind, style):
                    out.append(("%s_%s_%s" % (style, tail, short), style, msgs, real(kind, style), "", False))
            if real("ios27", style) and tail in ("three_in_a_row", "mine_last", "emoji_newest", "mine_short_last"):
                out.append(("%s_%s_kb27" % (style, tail), style, msgs, real("ios27", style), "", False))
        msgs = FILLER + TAILS["three_in_a_row"]
        # something typed and not sent, on one line and on two
        if not KEYBOARDS:
            out.append(("%s_draft_kb" % style, style, msgs, "drawn", DRAFT, False))
        for short, kind in (("kbt", "themed"), ("kb18", "ios18")):
            if real(kind, style):
                out.append(("%s_draft_%s" % (style, short), style, msgs, real(kind, style), DRAFT, False))
        if real("themed", style):
            out.append(("%s_draft2_kbt" % style, style, msgs, real("themed", style), DRAFT2, False))
        # a keyboard without its row of suggested words; the emoji keyboard, which has no keys to find
        if real("ios18_nobar", style):
            out.append(("%s_three_in_a_row_kb18nobar" % style, style, msgs, real("ios18_nobar", style), "", False))
        for tail in ("three_in_a_row", "mine_last"):
            out.append(("%s_%s_kbemoji" % (style, tail), style, FILLER + TAILS[tail], "emoji", "", False))
    # an app that makes the box part of its keyboard: SpringBoard then reports the box's top, not the keys'
    for style in ("imessage", "instagram"):
        for tail in ("three_in_a_row", "mine_last", "short_newest"):
            for short, kind in (("kbtacc", "themed"), ("kb18acc", "ios18")):
                if real(kind, style):
                    out.append(("%s_%s_%s" % (style, tail, short), style, FILLER + TAILS[tail], real(kind, style), "", True))
    return out


def vibe_set():
    """The two chats every vibe is run on: she spoke last (three in a row, a question to me), and I spoke last."""
    return [("a_she_spoke_last", "hinge", FILLER + TAILS["three_in_a_row"], None, "", False),
            ("b_i_spoke_last", "whatsapp", FILLER + TAILS["mine_last"], None, "", False)]


def main():
    out = sys.argv[1]
    which = sys.argv[sys.argv.index("--set") + 1] if "--set" in sys.argv else "reader"
    if "--keyboards" in sys.argv:
        load_keyboards(sys.argv[sys.argv.index("--keyboards") + 1])
    os.makedirs(out, exist_ok=True)
    expected, tops = {}, []
    for name, style, msgs, kb, draft, box_inside in (vibe_set() if which == "vibes" else reader_set()):
        img, shown, kb_top, box_top = render(style, "Maya", msgs, kb=kb, draft=draft,
                                             words=DRAFT_WORDS if draft else ("I", "The", "I'm"))
        img.save(os.path.join(out, name + ".png"))
        expected[name + ".png"] = shown
        tops.append("%s.png %.4f" % (name, box_top if box_inside else kb_top))
    with io.open(os.path.join(out, "expected.json"), "w", encoding="utf-8") as f:
        json.dump(expected, f, ensure_ascii=False, indent=1)
    with io.open(os.path.join(out, "keyboard.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(tops) + "\n")
    print(len(expected), "pictures in", out, "| real keyboards:", ", ".join(sorted(KEYBOARDS)) or "none (drawn one used)")


if __name__ == "__main__":
    main()
