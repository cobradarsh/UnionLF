#!/usr/bin/env python3
"""Made-up chats drawn as phone screenshots, for the on-phone checks (`ocrfile` and `gen` in WPSelfTest.m).

    python tools/make_test_chats.py <out dir> [--set reader|vibes|frames|upset|whatsapp] [--keyboards <dir>]

Every picture is 1290 x 2796 (an iPhone Pro Max screen) in the look of WhatsApp, Hinge, Instagram or iMessage,
with or without the keyboard up. Beside the pictures go
    expected.json   for each picture, who said what, in order
    keyboard.txt    for each picture, where its keyboard begins (0-1, 1 = no keyboard): what SpringBoard tells
                    the tweak about a real capture. The phone's `ocrfile` uses it when it is in the folder;
                    without it the reader has the picture alone, as the stock app does.
tools/check_test_chats.py compares what the phone's reader made of the pictures with expected.json.
--set frames draws ONE long chat on several screens (and frames.json: which screens are read together, in which
order they were "taken", and what the transcript of each such capture must be), for the phone's `ocrset`.

--keyboards: a folder of REAL keyboards, pasted under the drawn chats in place of the drawn keyboard. Each is a
whole-screen picture <tag>.png with <tag>.json beside it: {"screen": [w, h], "keyboard": [x, y, w, h]} in points
(what the CI job "Keyboard pictures (Simulator)" saves), and optionally "look": "light" | "dark" | "any" and
"bar": false for a keyboard without its row of suggested words. Tags used: ios18_light, ios18_dark,
ios18_light_nobar, ios18_dark_nobar, ios27_light, ios27_dark, themed (any of them may be missing).
--set whatsapp draws WhatsApp's extras around the bubbles (the reply bar over the box, Edited, the UNREAD
MESSAGES banner, reactions, the scroll-down button's count), none of which is a message.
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
    # Hinge as it looks in 2026-12: light bubbles with dark words; hers indented for her photo and at most 69% of the
    # screen wide, mine up to 80%, so a long message of mine starts only some 15 points right of hers. A quoted
    # reply has its quote above the bubble, on the page: a small photo, a line down the side, the quoted words.
    "hinge": dict(bg="#FFFFFF", bar="#FFFFFF", bar_fg="#1A1A1A", header=150, name_x=0, name_y=58, name_centre=True,
                  them_bg="#EFEFEF", them_fg="#1A1A1A", me_bg="#D6C7D9", me_fg="#1A1A1A", them_x=59, me_right=10,
                  pad_x=11, pad_y=12, pt=17, maxw=0.69, me_maxw=0.805, times=False, avatar=40, label="Sent",
                  hint="Send a message", input_h=62, dark=False, tabs=True, radius=20, gap_same=6, gap_other=16,
                  quote_above=True),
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


NO_WORDS = "[a bubble my phone could not read: a photo, a sticker, a voice note or emoji]"      # WMOCR kWMNoWords


def render(style, name, msgs, kb=None, draft="", label=True, words=("I", "The", "I'm"), cut_top=False, cut_bottom=0,
           extra=None):
    """msgs: (who, text) with who 'me' / 'them' / 'date', or (who, text, (name, words)) for a quoted reply as
    WhatsApp draws one: a box at the top of the bubble, the name ('You' for my words) over the quoted words, up to
    three lines of them. A blank line in a text starts a new paragraph in the same bubble: the reader takes each
    paragraph for a message of its own, so each is one on the list of what is on the picture (the first carries
    the quote, as "quote": {"who", "text"}).
    Drawn bottom up, the last message just above the box
    to type in, as a chat scrolled to its end looks. kb: None (keyboard down), "drawn", "emoji", or the tag of a
    real keyboard. draft: what is typed in the box and not sent, "\n" between its lines.
    cut_top: the bubble that no longer fits is drawn too, with the bar over its first lines, as a chat scrolled
    anywhere looks. cut_bottom: that many lines of the last bubble are under the box to type in.
    extra: what WhatsApp draws besides the bubbles, none of it a message: "reply_bar": (name, words), what I swiped
    to answer, shown over the box ('You' for my own words); "edited": places in msgs whose time says Edited;
    "unread": how many messages at the end come under an UNREAD MESSAGES banner; "badge": the number on the
    scroll-down button; "react": {place in msgs: emoji} under a bubble.
    Returns the picture, the messages that are on it, and where the keyboard and the box begin (0-1). A message
    has "i", its place in msgs; one that is cut has only the lines that show as "text", and "cut"."""
    st = STYLES[style]
    extra = extra or {}
    reply = extra.get("reply_bar")
    reacts = extra.get("react", {})
    img = Image.new("RGB", (W, H), st["bg"])
    d = ImageDraw.Draw(img)
    pt, lh = st["pt"], st["pt"] * 1.30
    real = KEYBOARDS.get(kb)
    if real:
        kb_top = (H - real["img"].size[1]) / S
    else:
        kb_top = (932 - 346) if kb else 932 - 34
    typed_lines = draft.split("\n") if draft else []
    input_h = st["input_h"] + 21 * max(0, len(typed_lines) - 1) + (54 if reply else 0)
    box_top = kb_top - input_h

    # the conversation, bottom up
    y = box_top - 12
    shown = []
    last_me = max((i for i, m in enumerate(msgs) if m[0] == "me"), default=-1)
    for i in range(len(msgs) - 1, -1, -1):
        who, text = msgs[i][0], msgs[i][1]
        quote = msgs[i][2] if len(msgs[i]) > 2 else None
        if who == "date":
            y -= 30
            if y < st["header"] + 8:
                break
            d.text((W / 2 - text_w(text, 12) / 2, y * S), text, font=font(12), fill="#8A8A8E")
            y -= 12
            continue
        mine = who == "me"
        if i in reacts:
            y -= 16                                # the reaction hangs under the bubble
        under = cut_bottom if i == len(msgs) - 1 else 0
        if mine and i == last_me and st["label"] and label and i == len(msgs) - 1 and not under:
            y -= 18
            d.text(((430 - st["me_right"] - 2) * S - text_w(st["label"], 12), y * S), st["label"], font=font(12), fill="#8A8A8E")
            y -= 3
        stamp = ("9:%02d PM" % (10 + i)) if st["times"] else ""
        if stamp and i in extra.get("edited", ()):
            stamp = "Edited " + stamp
        stamp_w = (text_w(stamp, 11) / S + (22 if mine else 8)) if stamp else 0
        maxw = 430 * (st.get("me_maxw", st["maxw"]) if mine else st["maxw"]) - 2 * st["pad_x"]
        above = quote if quote and st.get("quote_above") else None      # Hinge: the quote stands over the bubble
        if above:
            assert mine, "a quote over her bubble is not drawn"
            quote = None
        lines = []
        for para in text.split("\n"):
            lines += wrap(para, pt, maxw * S) if para else [""]
        widths = [text_w(l, pt) / S for l in lines]
        inline = stamp and widths[-1] + stamp_w <= maxw
        body_w = max(widths + ([widths[-1] + stamp_w] if inline else [stamp_w]))
        qh, q_lines = 0, []
        if quote:
            q_lines = wrap(quote[1], 14, (maxw - 22) * S)
            if len(q_lines) > 3:                   # the start of a long one
                last = q_lines[2]
                while text_w(last + "\u2026", 14) / S > maxw - 22 and len(last) > 4:
                    last = last[:-1]
                q_lines = q_lines[:2] + [last.rstrip() + "\u2026"]
            body_w = max(body_w, max([text_w(quote[0], 14, True)] + [text_w(l, 14) for l in q_lines]) / S + 22)
            qh = 56 + 18 * (len(q_lines) - 1)
        bw = body_w + 2 * st["pad_x"]
        bh = len(lines) * lh + 2 * st["pad_y"] + (0 if (inline or not stamp) else 15) + qh
        if under and len(lines) > under:           # its last lines are under the box to type in
            y = box_top + under * lh + st["pad_y"] + (0 if (inline or not stamp) else 15) - 2
        else:
            under = 0
        top = y - bh
        if above:                                  # small photo, a line down its side, the words on the page
            a_lines = wrap(above[1], 16, 0.72 * 430 * S)
            if len(a_lines) > 3:
                a_lines = a_lines[:2] + [a_lines[2].rstrip() + "\u2026"]
            a_right = 430 - st["me_right"] - 22
            a_left = a_right - max(text_w(l, 16) for l in a_lines) / S
            a_top = top - 12 - 20 * len(a_lines)
            assert a_top > st["header"] + 6, "the quote over a bubble must fit on the screen"
            d.ellipse([(a_left - 34) * S, a_top * S, (a_left - 12) * S, (a_top + 22) * S], fill="#C9A27E")
            if len(a_lines) > 1:
                d.rectangle([(a_left - 24) * S, (a_top + 26) * S, (a_left - 22) * S, (a_top + 20 * len(a_lines)) * S],
                            fill="#CFCFCF")
            for k, l in enumerate(a_lines):
                draw_text(d, a_left * S, (a_top + 20 * k) * S, l, 16, "#3C3C3C")
        # A line shows if it is clear of the bar (and of the strip under it that the reader takes for the bar)
        # and of the box. One that is not is left out of the picture: half a line of letters reads as anything.
        first_y = max(st["header"], 0.115 * 932) + 6 if top < st["header"] + 6 else top
        if top < st["header"] + 6 and not (cut_top and not under):
            break
        x0 = (430 - st["me_right"] - bw) if mine else st["them_x"]
        d.rounded_rectangle([x0 * S, top * S, (x0 + bw) * S, y * S], radius=st["radius"] * S,
                            fill=st["me_bg"] if mine else st["them_bg"])
        if quote:                                  # the box, its coloured bar, the name, the quoted words
            qx, qy = x0 + 5, top + 5
            d.rounded_rectangle([qx * S, qy * S, (x0 + bw - 5) * S, (qy + qh - 6) * S], radius=8 * S,
                                fill="#0A4A3E" if mine else "#111B21")
            d.rectangle([qx * S, (qy + 4) * S, (qx + 4) * S, (qy + qh - 10) * S], fill="#53BDEB")
            d.text(((qx + 12) * S, (qy + 4) * S), quote[0], font=font(14, True), fill="#53BDEB")
            for k, l in enumerate(q_lines):
                draw_text(d, (qx + 12) * S, (qy + 23 + 18 * k) * S, l, 14, "#AEBAC1")
        ty = top + st["pad_y"] + qh
        seen = []
        for l in lines:
            if ty >= first_y and (not under or ty + lh <= box_top - 2):
                draw_text(d, (x0 + st["pad_x"]) * S, ty * S, l, pt, st["me_fg"] if mine else st["them_fg"])
                seen.append(l)
            ty += lh
        if top < st["header"] + 6 or under:        # a cut bubble: what shows of it, and no more bubbles above it
            timed = bool(stamp) and not under and y - st["pad_y"] - 13 >= first_y
            if seen or timed:
                # Only its time shows: for the reader that is a bubble whose words it cannot see, like a photo.
                shown.append({"who": "ME" if mine else "THEM", "text": " ".join(seen) if seen else NO_WORDS, "i": i,
                              "cut": "bottom" if under else "top"})
            if timed:
                sx = (x0 + bw - st["pad_x"]) * S - text_w(stamp, 11) - (14 * S if mine else 0)
                d.text((sx, (y - st["pad_y"] - 13) * S), stamp, font=font(11), fill="#9FB3B0" if mine else "#8696A0")
            if not under:
                break
            nxt = msgs[i - 1][0] if i > 0 else None
            y = top - (st["gap_same"] if nxt == who else st["gap_other"])
            continue
        if stamp:
            sx = (x0 + bw - st["pad_x"]) * S - text_w(stamp, 11) - (14 * S if mine else 0)
            sy = (y - st["pad_y"] - 13) * S
            d.text((sx, sy), stamp, font=font(11), fill="#9FB3B0" if mine else "#8696A0")
            if mine:
                d.text((sx + text_w(stamp, 11) + 2 * S, sy), "\u2713\u2713", font=ImageFont.truetype(FONTS + "seguisym.ttf", 11 * S), fill="#53BDEB")
        if st["avatar"] and not mine and (i == len(msgs) - 1 or msgs[i + 1][0] != "them"):
            a = st["avatar"]
            d.ellipse([14 * S, (y - a) * S, (14 + a) * S, y * S], fill="#C9A27E")
        paras = [p.replace("\n", " ").strip() for p in text.split("\n\n")]
        for k in range(len(paras) - 1, -1, -1):        # (the list is turned round at the end)
            one = {"who": "ME" if mine else "THEM", "text": paras[k], "i": i}
            q = quote or above
            if q and k == 0:
                one["quote"] = {"who": "ME" if q[0] == "You" else "THEM", "text": q[1]}
            shown.append(one)
        if i in reacts:                            # a small pill over the bubble's lower edge
            px = (x0 + bw - 46) if mine else (x0 + 8)
            d.rounded_rectangle([px * S, (y - 4) * S, (px + 38) * S, (y + 22) * S], radius=13 * S,
                                fill=st["bar"], outline=st["bg"], width=2 * S)
            d.text(((px + 9) * S, (y - 1) * S), reacts[i], font=font(15, emoji=True), embedded_color=True)
        nxt = msgs[i - 1][0] if i > 0 else None
        y = (a_top if above else top) - (st["gap_same"] if nxt == who else st["gap_other"])
        if extra.get("unread") and i == len(msgs) - extra["unread"]:
            y -= 4
            words_u = "%d UNREAD MESSAGE%s" % (extra["unread"], "S" if extra["unread"] > 1 else "")
            d.rectangle([0, (y - 30) * S, W, y * S], fill="#182229" if st["dark"] else "#E9EDEF")
            d.text((W / 2 - text_w(words_u, 12) / 2, (y - 23) * S), words_u, font=font(12), fill="#8696A0")
            y -= 30 + 8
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
    if reply:                                      # what I swiped to answer: a box over the one I type in
        qx0, qy0, qx1, qy1 = 8, box_top + 6, 422, box_top + 52
        d.rounded_rectangle([qx0 * S, qy0 * S, qx1 * S, qy1 * S], radius=8 * S, fill="#111B21" if st["dark"] else "#F0F2F5")
        d.rectangle([qx0 * S, (qy0 + 3) * S, (qx0 + 4) * S, (qy1 - 3) * S], fill="#06CF9C" if reply[0] == "You" else "#53BDEB")
        d.text(((qx0 + 12) * S, (qy0 + 4) * S), reply[0], font=font(14, True), fill="#06CF9C" if reply[0] == "You" else "#53BDEB")
        words_r = reply[1]
        while text_w(words_r + "\u2026", 14) / S > qx1 - qx0 - 60 and len(words_r) > 4:
            words_r = words_r[:-1]
        draw_text(d, (qx0 + 12) * S, (qy0 + 23) * S, words_r + ("" if words_r == reply[1] else "\u2026"), 14, "#8696A0")
        d.text(((qx1 - 26) * S, (qy0 + 12) * S), "\u2715", font=ImageFont.truetype(FONTS + "seguisym.ttf", 16 * S), fill="#8696A0")
        box_top += 54
        input_h -= 54
    field = [52 * S, (box_top + 8) * S, (430 - 56) * S, (box_top + input_h - 8) * S]
    d.rounded_rectangle(field, radius=18 * S, outline="#3A3A3C" if st["dark"] else "#C7C7CC", width=S,
                        fill="#1C1C1E" if st["dark"] else "#FFFFFF")
    d.ellipse([12 * S, (box_top + input_h - 42) * S, 40 * S, (box_top + input_h - 14) * S], outline="#8A8A8E", width=2 * S)
    for k, typed in enumerate(typed_lines or ([st["hint"]] if st["hint"] else [])):
        d.text((field[0] + 12 * S, (box_top + st["input_h"] / 2 - 12 + 21 * k) * S), typed, font=font(16),
               fill=(st["me_fg"] if st["dark"] else "#000000") if draft else "#8A8A8E")
    if extra.get("badge"):
        cy = box_top - (54 if reply else 0) - 40
        d.ellipse([382 * S, (cy - 18) * S, 418 * S, (cy + 18) * S], fill=st["bar"])
        d.text((392 * S, (cy - 14) * S), "\u2304", font=ImageFont.truetype(FONTS + "seguisym.ttf", 18 * S), fill="#8696A0")
        d.ellipse([374 * S, (cy - 26) * S, 394 * S, (cy - 6) * S], fill="#25D366")
        n = str(extra["badge"])
        d.text((384 * S - text_w(n, 11, True) / 2, (cy - 24) * S), n, font=font(11, True), fill="#0B141A")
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
    return img, shown, (kb_top / 932 if kb else 1.0), (box_top - (54 if reply else 0)) / 932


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
    # I answered her FIRST message with a quoted reply: her second one is still open
    "quote_mine": [("them", "Okay so I finally tried that ramen place you told me about"),
                   ("them", "Also are you free on Saturday?"),
                   ("me", "It is the best one in town", ("Maya", "Okay so I finally tried that ramen place you told me about"))],
    # she answered my message with a quoted reply: the box is headed "You"
    "quote_hers": [("me", "You should come along next time"),
                   ("them", "Only if you drive", ("You", "You should come along next time"))],
    # her newest message is a day and nothing else: not the date an app prints between two days of a chat
    "day_newest": [("me", "Which day works for you then?"),
                   ("them", "Saturday")],
    # ...and mine is one, too
    "day_mine": [("them", "When did you get back?"),
                 ("me", "Yesterday")],
    # her newest message is the one word "You": not the name above a quote
    "you_newest": [("me", "Who makes the better biryani then, you or me?"),
                   ("them", "You")],
    # my newest message is nothing but her name
    "name_newest": [("them", "Guess who just got promoted"),
                    ("me", "Maya")],
    # the last word of her message is "you", and wraps onto a line of its own on a WhatsApp-wide bubble
    "you_wrapped": [("me", "I make a decent pasta, not to brag"),
                    ("them", "Random thought, do you cook at all? Or is it biryani deliveries all the way down for you")],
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
    # she asks me a plain fact about my life that nothing in the chat answers: unlike a question of taste, the
    # replies must not each make up an answer of their own (checked 2026-12-19, Wingman Plus 1.0.83)
    "work_question": [("them", "Okay wait, I just realised something"),
                      ("them", "I have no idea what you do for work"),
                      ("them", "So what do you actually do?")],
    # she asks me the same kind of question twice over
    "question_to_me": [("me", "Sunday was mostly cricket and a nap"),
                       ("them", "Haha sounds ideal"),
                       ("them", "What is your idea of a perfect Sunday?")],
}


# Last night's chat ended on a good night from her and nothing came since: a morning greeting answers none of it,
# and may name her early start (Greetings, checked 2026-12-19, Wingman Plus 1.0.88). Not a tail: it needs its own
# day marker, so it is not drawn in the reader set.
GOODNIGHT = FILLER[:-1] + [("date", "Yesterday"),
                           ("them", "Okay I need to sleep, I have an early start tomorrow"),
                           ("me", "Go sleep! Good luck with the early start"),
                           ("them", "Thank you! Good night")]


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


# Hinge, my long messages (1.0.101, after a real chat): her bubbles are indented for her photo and mine can be nearly
# as wide as the screen, so my long bubble starts only some 15 points right of hers and was taken for hers. Here my
# long story is cut by the bar at the top, her laugh at it is still open, and my last bubble answers an OLDER message
# of hers that has scrolled away: Hinge shows that one above my bubble, on the page.
HINGE_CUT = FILLER + [
    ("them", "Wait, you never told me how the road trip to Coorg went!"),
    ("me", "Oh it was chaos from the very first hour. We left at five to beat the traffic and still got stuck behind a "
           "herd of goats near Mysore for twenty minutes. Then the car's music system died, so my friend sang every "
           "old Bollywood song he knows, badly, for three hours straight. The homestay made up for all of it though. "
           "Coffee from their own estate, a cat that slept on our bonnet every night, and a waterfall nobody else "
           "seemed to know about. We swam till our fingers went numb and ate the best pandi curry of my life. I am "
           "already planning the next one, minus the singing."),
    ("them", "Hahaha a goat traffic jam \U0001F602 and three hours of live music, your poor ears. The waterfall sounds "
             "unreal though, I have always wanted to find a secret spot like that. Take me along next time, I promise "
             "not to sing"),
    ("me", "Willpower suits you, but I still owe you a proper coffee for that morning \u2615",
     ("Maya", "Morning! The coffee machine broke so I am running on pure willpower today")),
]
# ...and the quoted message is on the screen: her question, then my long answer with her question above it.
HINGE_QUOTE = FILLER[:4] + [
    ("them", "Random question, what is the first thing you do on a Sunday morning? Be honest"),
    ("me", "Honestly? I put on an old cricket match, make a masala omelette for two even though I live alone, and call "
           "my grandmother, who tells me exactly what I am doing wrong with my life. Then a long run by the lake if the "
           "weather is kind, and a nap I pretend I am not taking.",
     ("Maya", "Random question, what is the first thing you do on a Sunday morning? Be honest")),
    ("them", "A masala omelette for two when you live alone \U0001F602 that is either very hopeful or very hungry"),
]


def reader_set():
    """(name, look, messages, keyboard, typed and not sent, the box counts as keyboard[, what else render is told])
    for every picture:
    each ending in each look with the keyboard down, and up in every keyboard there is. What the reader makes
    of each is compared with what was drawn."""
    out = []
    for style in STYLES:
        for tail, lines in TAILS.items():
            if tail.startswith("quote_") and style != "whatsapp":      # drawn the way WhatsApp draws a quote
                continue
            msgs = FILLER + lines
            out.append(("%s_%s" % (style, tail), style, msgs, None, "", False))
            if tail in ("quote_mine", "quote_hers", "you_newest", "name_newest", "you_wrapped", "day_newest", "day_mine"):
                continue                                               # keyboard down is enough for these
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
    # Hinge's long messages of mine and its quotes over my bubble (1.0.101)
    out.append(("hinge_long_mine_cut", "hinge", HINGE_CUT, None, "", False, dict(cut_top=True)))
    out.append(("hinge_quote_shown", "hinge", HINGE_QUOTE, None, "", False, {}))
    if real("themed", "hinge"):
        out.append(("hinge_long_mine_cut_kbt", "hinge", HINGE_CUT, real("themed", "hinge"), "", False, dict(cut_top=True)))
    # an app that makes the box part of its keyboard: SpringBoard then reports the box's top, not the keys'
    for style in ("imessage", "instagram"):
        for tail in ("three_in_a_row", "mine_last", "short_newest"):
            for short, kind in (("kbtacc", "themed"), ("kb18acc", "ios18")):
                if real(kind, style):
                    out.append(("%s_%s_%s" % (style, tail, short), style, FILLER + TAILS[tail], real(kind, style), "", True))
    return out


# Quotes of messages that are no longer on the screen (1.0.98): her reply quotes a message of mine from earlier in
# the day, so only the quote box shows my words; my reply quotes hers, in two paragraphs; then her one word under the
# unread banner. The reader used to give her my quoted words, and the replies gave her my morning.
QUOTE_LOST = FILLER + [
    ("me", "Which side of town is the gig?"),
    ("them", "The open air place in Whitefield"),
    ("me", "Open air in December? Take a jacket, it gets cold there once the sun is down"),
    ("them", "Yep been to a show there before"),
    ("them", "Will take one"),
    ("them", "What are you reading", ("You", "Made pancakes and filter coffee. Now reading on the balcony till the "
                                           "plumber turns up.")),
    ("me", "Just a thriller to pass the time till he gets here\n\nIt's an old Agatha Christie",
     ("Maya", "What are you reading")),
    ("them", "Ok"),
]
# ...and her answer to it is nothing but an emoji: a bubble with no words to read, under the quote of my words
QUOTE_EMOJI = FILLER + [
    ("me", "Open air in December? Take a jacket, it gets cold there once the sun is down"),
    ("them", "Yep been to a show there before"),
    ("them", "\U0001F602", ("You", "Made pancakes and filter coffee. Now reading on the balcony till the plumber "
                                  "turns up.")),
]


def whatsapp_set():
    """WhatsApp as it really looks, beyond the bubbles: none of these extras is a message, and none may change who
    spoke last or what is open."""
    three = FILLER + TAILS["three_in_a_row"]
    mine = FILLER + TAILS["mine_last"]
    n3, nm = len(three), len(mine)
    out = []
    for kb, tag in ((None, ""), ("drawn", "_kb")):
        out += [("wa_reply_hers%s" % tag, three, kb, dict(reply_bar=("Maya", "The spicy miso was unreal"))),
                ("wa_reply_hers_old%s" % tag, three, kb, dict(reply_bar=("Maya", "Okay so I finally tried that ramen place you told me about"))),
                ("wa_reply_mine%s" % tag, mine, kb, dict(reply_bar=("You", "Ever done a sunrise trek?"))),
                ("wa_reply_mine_open%s" % tag, three, kb, dict(reply_bar=("You", "And? Was I right or was I right"))),
                ("wa_edited%s" % tag, three, kb, dict(edited={n3 - 1, n3 - 4})),
                ("wa_unread%s" % tag, three, kb, dict(unread=3)),
                ("wa_badge%s" % tag, three, kb, dict(badge=3)),
                ("wa_react%s" % tag, three, kb, dict(react={n3 - 4: "\u2764\ufe0f", n3 - 2: "\U0001F602"})),
                ("wa_react_mine_last%s" % tag, mine, kb, dict(react={nm - 3: "\U0001F44D"})),
                ("wa_all%s" % tag, three, kb, dict(unread=3, edited={n3 - 1}, react={n3 - 4: "\u2764\ufe0f"}, badge=2)),
                ("wa_quote_lost%s" % tag, QUOTE_LOST, kb, dict(unread=1, react={len(QUOTE_LOST) - 4: "\u2764\ufe0f"})),
                ("wa_quote_emoji%s" % tag, QUOTE_EMOJI, kb, {})]
    return out


def vibe_set():
    """The chats every vibe is run on: she spoke last (three in a row, the newest a question to me), with the
    keyboard up when a real one was given; I spoke last, keyboard down; she asks what I do for work, which
    nothing in the chat answers; and last night's chat ended on her good night, for a morning greeting."""
    return [("a_she_spoke_last", "hinge", FILLER + TAILS["three_in_a_row"], real("themed", "hinge"), "", False),
            ("b_i_spoke_last", "whatsapp", FILLER + TAILS["mine_last"], None, "", False),
            ("c_work_question", "hinge", FILLER + TAILS["work_question"], real("themed", "hinge"), "", False),
            ("d_morning_after", "whatsapp", GOODNIGHT, None, "", False)]


def upset_set():
    """Made-up chats for ShespissedOFF: she has said what is wrong and turned down a same-day plan; she has gone
    cold without saying why; and she asks me a straight question."""
    said_no = [("me", "Hey, you have been quiet since yesterday. Is everything okay?"),
               ("them", "Honestly? You make no effort. You never call and we hardly ever meet"),
               ("me", "You are right. Can I take you out for dinner tonight?"),
               ("them", "No")]
    cold = [("me", "How was your day?"), ("them", "Fine"), ("me", "Just fine? What happened?"), ("them", "Nothing")]
    asked = [("me", "Sorry, yesterday got away from me"),
             ("them", "It always does. You said you would call and you did not"),
             ("them", "Do you even want this?")]
    return [("u1_said_no", "whatsapp", FILLER + said_no, None, "", False),
            ("u2_gone_cold", "whatsapp", FILLER + cold, None, "", False),
            ("u3_asks_me", "hinge", FILLER + asked, None, "", False)]


# One long chat, for captures of more than one screen. Most of its bubbles run over two or three lines, so that
# the top of a screen usually cuts into one.
LONG = [
    ("them", "So how did the big presentation go? I have been wondering about it all afternoon, you were so nervous"),
    ("me", "Better than expected, nobody fell asleep and my manager even nodded twice, which from him is a standing ovation"),
    ("them", "High praise"),
    ("me", "I even got a question that was not about the wifi password, so I am counting the whole thing as a win"),
    ("them", "Look at you, a professional. Next they will ask you to do it again every single month, you know that"),
    ("me", "Celebrating with biryani tonight, the proper kind, with far too much raita and absolutely no regrets"),
    ("them", "From where? This matters more than you think, I judge people on their biryani place"),
    ("me", "Meghana, obviously. I am not an animal, and the boneless one before you ask the next question"),
    ("them", "Okay you have taste, I will give you that. I was ready to end this conversation right here otherwise"),
    ("me", "So I have been told"),
    ("them", "By who, your mother? Because mothers say that about everything their sons order, it does not count"),
    ("me", "She is a very fair judge, she once sent back my own cooking and I have never fully recovered"),
    ("them", "Random thought, do you cook at all? Or is it biryani deliveries all the way down for you"),
    ("me", "I make a decent pasta, not to brag. It has survived two dinner parties and one very honest flatmate"),
    ("them", "Decent is a low bar for a first impression, you are supposed to be selling yourself here"),
    ("me", "Fine, an excellent pasta. People have wept. One of them was me, but that was mostly the onions"),
    ("them", "Now we are talking"),
    ("them", "What goes in this excellent pasta then? Be specific, I am taking notes for when I hold you to it"),
]
# She asks again because I did not answer: the same words twice on one screen, the second her newest message.
REPEAT = FILLER + [("them", "Are you coming tonight?"), ("me", "Still stuck at work, will know by seven"),
                   ("them", "Are you coming tonight?")]


def make_frames(out):
    """The end of LONG ("s0"), the same chat scrolled up by three and by six messages ("s3", "s6"; "s3b" is s3 with
    its last bubble half under the box), and a screen so far up that it shares nothing with the end ("far").
    Going back for more of a chat means scrolling UP, so a capture usually has the newest screen first: the
    reader has to turn such a capture round, and to list the bubbles two screens share only once."""
    sets, tops = [], []
    for style in ("whatsapp", "hinge"):
        info = {}

        def screen(tag, cut, kb=None, cut_bottom=0):
            msgs = LONG[:len(LONG) - cut]
            img, shown, kb_top, _ = render(style, "Maya", msgs, kb=kb, label=False, cut_top=True, cut_bottom=cut_bottom)
            name = "%s_%s.png" % (style, tag)
            img.save(os.path.join(out, name))
            info[name] = shown
            tops.append("%s %.4f" % (name, kb_top))
            return name

        s0, s3, s6, s3b = screen("s0", 0), screen("s3", 3), screen("s6", 6), screen("s3b", 3, cut_bottom=1)
        cut = 7
        while cut < len(LONG) - 3 and len(LONG) - cut > info[s0][0]["i"]:      # until nothing of s0 is left on it
            cut += 1
        far = screen("far", cut)
        s0kb = screen("s0kb", 0, real("themed", style)) if real("themed", style) else None

        def together(taken, order=None):
            """order: the screens oldest first, when each shares bubbles with the next. None: read as taken."""
            if order:
                best = {}
                for n in order:
                    for m in info[n]:
                        if m["i"] not in best or (best[m["i"]].get("cut") and not m.get("cut")):
                            best[m["i"]] = m                       # the whole bubble, where one of the screens has it
                msgs = [best[i] for i in sorted(best)]
            else:
                msgs = [m for n in taken for m in info[n]]
            sets.append(dict(taken=taken, order=order or taken,
                             expect=[{"who": m["who"], "text": m["text"]} for m in msgs]))

        together([s0, s3], [s3, s0])                 # newest first, as a chat is usually captured
        together([s3, s0], [s3, s0])                 # oldest first
        together([s0, s3, s6], [s6, s3, s0])
        together([s6, s3, s0], [s6, s3, s0])
        together([s0, s3b], [s3b, s0])               # the older screen's last bubble is half under the box
        together([s3b, s0], [s3b, s0])
        together([s0, far])                          # nothing shared: nothing to go by, stays as taken
        if s0kb:
            together([s0kb, s3], [s3, s0kb])         # the newest screen with the keyboard up
        for n in (s0, s3, s6, s3b, far):
            print("  ", n, "".join(("%s%s" % (m["who"][0], {"top": "^", "bottom": "_"}.get(m.get("cut"), ""))) for m in info[n]),
                  "from message", info[n][0]["i"])
    img, shown, kb_top, _ = render("whatsapp", "Maya", REPEAT)
    img.save(os.path.join(out, "whatsapp_repeat.png"))
    tops.append("whatsapp_repeat.png %.4f" % kb_top)
    sets.append(dict(taken=["whatsapp_repeat.png"], order=["whatsapp_repeat.png"],
                     expect=[{"who": m["who"], "text": m["text"]} for m in shown]))
    with io.open(os.path.join(out, "frames.json"), "w", encoding="utf-8") as f:
        json.dump(sets, f, ensure_ascii=False, indent=1)
    with io.open(os.path.join(out, "keyboard.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(tops) + "\n")
    print(len(tops), "pictures,", len(sets), "captures in", out)
    for one in sets:
        print("   ocrset", " ".join(one["taken"]))


def main():
    out = sys.argv[1]
    which = sys.argv[sys.argv.index("--set") + 1] if "--set" in sys.argv else "reader"
    if "--keyboards" in sys.argv:
        load_keyboards(sys.argv[sys.argv.index("--keyboards") + 1])
    os.makedirs(out, exist_ok=True)
    if which == "frames":
        make_frames(out)
        return
    expected, tops = {}, []
    if which == "whatsapp":
        picked = {}
        for name, msgs, kb, extra in whatsapp_set():
            img, shown, kb_top, box_top = render("whatsapp", "Maya", msgs, kb=kb, extra=extra)
            img.save(os.path.join(out, name + ".png"))
            expected[name + ".png"] = shown
            tops.append("%s.png %.4f" % (name, kb_top))
            if extra.get("reply_bar"):          # what the PICKED line must say: the whole message the bar quotes
                bar_name, words = extra["reply_bar"]
                whole = next(m for m in reversed(shown) if m["text"].startswith(words))
                picked[name + ".png"] = "%s: %s" % ("ME" if bar_name == "You" else "THEM", whole["text"])
        with io.open(os.path.join(out, "expected.json"), "w", encoding="utf-8") as f:
            json.dump(expected, f, ensure_ascii=False, indent=1)
        with io.open(os.path.join(out, "picked.json"), "w", encoding="utf-8") as f:
            json.dump(picked, f, ensure_ascii=False, indent=1)
        with io.open(os.path.join(out, "keyboard.txt"), "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(tops) + "\n")
        print(len(expected), "pictures in", out)
        return
    for one in (vibe_set() if which == "vibes" else upset_set() if which == "upset" else reader_set()):
        name, style, msgs, kb, draft, box_inside = one[:6]
        img, shown, kb_top, box_top = render(style, "Maya", msgs, kb=kb, draft=draft,
                                             words=DRAFT_WORDS if draft else ("I", "The", "I'm"),
                                             **(one[6] if len(one) > 6 else {}))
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
