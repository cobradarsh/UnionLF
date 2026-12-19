#!/usr/bin/env python3
"""Compare what the phone's reader made of the made-up chats with what was drawn.

    python tools/check_test_chats.py <dir with expected.json> <ocrfile.txt from the phone> [-v]
    python tools/check_test_chats.py --sets <dir with frames.json> <ocrset.txt from the phone>

For each picture: the speakers in order, the words (loosely: the fast reader gets a letter wrong now and then),
and above all the END of the chat, since that decides what a reply answers: who spoke last and how many
messages of theirs are open.

A bubble with no words in it (emoji only) cannot be read. Where the app prints a time in every bubble the reader
still knows the bubble is there and writes "[a bubble my phone could not read ...]" for it: that counts as right.
Where nothing gives the bubble away it is missing from the transcript: counted apart, as a known limit (the
prompt tells a model that sees the screenshot to look for exactly that).

The bar over the box that shows what I swiped to answer is no message: the reader writes it on a PICKED line of its
own. picked.json beside expected.json (the whatsapp set) says which pictures have one and what it must say; on any
other picture a PICKED line is wrong.

A quoted reply is drawn with a "quote" on its message: the reader must write it as "WHO (replying to SIDE's "..."):"
with the side the quote's name names, and must not write a quote on a message drawn without one."""
import difflib, io, json, re, sys


def norm(s):
    return re.sub(r"[^a-z0-9]+", "", s.lower())


def cut_short(drawn, read):
    """True when a message was read without its beginning or its end: a wrong letter is the fast reader's
    doing, a missing word is the code's (a last word alone on its line, taken for something else)."""
    a, b = norm(drawn), norm(read)
    if not a:
        return False
    if difflib.SequenceMatcher(None, a, b).ratio() < 0.8:
        return True
    k = min(6, len(a))
    close = lambda x, y: difflib.SequenceMatcher(None, x, y).ratio() >= 0.6
    return len(b) < len(a) - 2 and not (close(a[:k], b[:k]) and close(a[-k:], b[-k:]))


LINE = re.compile(r'(ME|THEM)(?: \(replying to (ME|THEM)\'s "(.*?)"\))?: (.*)')


def quote_problem(want, got):
    """What is wrong with the quote the reader wrote on a message, or None."""
    w, g = want.get("quote"), got.get("quote")
    if not w and not g:
        return None
    if w and not g:
        return "the quote of %s's %r on %r was not read as a quote" % (w["who"], w["text"][:30], want["text"][:30])
    if g and not w:
        return "a quote (%s's %r) on %r, where none was drawn" % (g["who"], g["text"][:30], want["text"][:30])
    a, b = norm(w["text"])[:20], norm(g["text"].rstrip("\u2026"))[:20]
    if w["who"] != g["who"] or difflib.SequenceMatcher(None, a, b[:len(a)]).ratio() < 0.8:
        return "the quote on %r read as %s's %r, drawn as %s's %r" % (want["text"][:30], g["who"], g["text"][:30],
                                                                      w["who"], w["text"][:30])
    return None


def parse(path):
    """{picture: its messages}, {picture: what its PICKED line says, as "WHO: words"}"""
    out, picked, name, lines, part = {}, {}, None, [], 0
    for raw in io.open(path, encoding="utf-8", errors="replace").read().split("\n"):
        m = re.match(r"=== (\S+) \((\d+) messages\)", raw)
        if m:
            name, lines, part = m.group(1), [], 0
            out[name] = lines
            continue
        if raw.startswith("--- "):
            part += 1
            continue
        if name and part == 0 and raw.startswith("PICKED ("):
            picked[name] = raw.split("): ", 1)[1] if "): " in raw else raw
            continue
        if name and part == 0 and raw.strip():
            m = LINE.match(raw)
            if m:
                lines.append({"who": m.group(1), "text": m.group(4)})
                if m.group(2):
                    lines[-1]["quote"] = {"who": m.group(2), "text": m.group(3)}
            elif lines:
                lines[-1]["text"] += " " + raw.strip()
    return out, picked


def tail(msgs):
    """(who spoke last, how many messages in that last run)."""
    if not msgs:
        return ("nobody", 0)
    who, n = msgs[-1]["who"], 0
    for m in reversed(msgs):
        if m["who"] != who:
            break
        n += 1
    return (who, n)


def readable(m):
    return len(norm(m["text"])) > 0        # an emoji-only message has no letters for the reader to find


MARK = "[a bubble my phone could not read"


def is_mark(m):
    return m["text"].startswith(MARK)


def check_sets(folder, path):
    """Captures of several screens: were they read in chat order, and is the transcript the chat?"""
    text = io.open(path, encoding="utf-8", errors="replace").read()
    got = {}
    for block in text.split("=== ")[1:]:
        head, _, rest = block.partition("\n")
        names = re.sub(r" \(\d+ messages\)$", "", head.strip())
        order = re.search(r"given to the model as: (.*)", rest).group(1).split()
        body = rest.split("--- what the prompt is told")[0]
        lines = []
        for raw in body.split("\n"):
            m = LINE.match(raw)
            if m:
                lines.append({"who": m.group(1), "text": m.group(4)})
        got[names] = (order, lines)                 # a capture read twice: the later reading counts
    bad = 0
    for one in json.load(io.open(folder + "/frames.json", encoding="utf-8")):
        names = " ".join(one["taken"])
        if names not in got:
            print("MISSING ", names)
            bad += 1
            continue
        order, lines = got[names]
        problems = []
        if order != one["order"]:
            problems.append("order: should be %s, was %s" % (" ".join(one["order"]), " ".join(order)))
        want = [(m["who"], norm(m["text"])) for m in one["expect"]]
        read = [(m["who"], norm(m["text"])) for m in lines]
        if len(want) != len(read) or any(w[0] != r[0] or cut_short(w[1], r[1]) for w, r in zip(want, read)):
            problems.append("transcript: %d messages drawn (%s), %d read (%s)" % (
                len(want), "".join(w[0][0] for w in want), len(read), "".join(r[0][0] for r in read)))
            problems.append("   drawn ends: %s | read ends: %s" % (one["expect"][-1]["text"][:40], lines[-1]["text"][:40] if lines else "-"))
        print("%s %s" % ("WRONG  " if problems else "ok     ", names))
        for p in problems:
            print("          " + p)
        bad += bool(problems)
    print("\n%d captures read wrongly" % bad)
    return 1 if bad else 0


def main():
    if sys.argv[1] == "--sets":
        return check_sets(sys.argv[2], sys.argv[3])
    want_all = json.load(io.open(sys.argv[1] + "/expected.json", encoding="utf-8"))
    got_all, got_picked = parse(sys.argv[2])
    try:
        want_picked = json.load(io.open(sys.argv[1] + "/picked.json", encoding="utf-8"))
    except OSError:
        want_picked = {}
    verbose = "-v" in sys.argv
    bad, limits = 0, 0
    for name in sorted(want_all):
        want = want_all[name]
        got = got_all.get(name)
        if got is None:
            print("MISSING ", name)
            bad += 1
            continue
        problems, limit = [], None
        seen = [(m["who"], readable(m)) for m in want]                  # every bubble, wordless ones as a marker
        unseen = [(m["who"], True) for m in want if readable(m)]        # wordless bubbles not in the transcript
        read = [(g["who"], not is_mark(g)) for g in got]
        if read == seen:
            pass
        elif read == unseen:
            limit = "a bubble with no words is not in the transcript"
            if tail(got) != tail(want):
                limit += " (and it was the newest: drawn %s x%d, read %s x%d)" % (tail(want) + tail(got))
        else:
            if tail(got) != tail(want):
                problems.append("end of chat: drawn %s x%d, read %s x%d" % (tail(want) + tail(got)))
            show = lambda seq: "".join(w[0] if words else w[0].lower() for w, words in seq)
            problems.append("speakers: drawn %s, read %s (small letter: a bubble without words)" % (show(seen), show(read)))
        extra = [g["text"] for g in got if not is_mark(g)
                 and not any(difflib.SequenceMatcher(None, norm(g["text"]), norm(w["text"])).ratio() > 0.6 for w in want)]
        if extra:
            problems.append("read but never drawn as a message: %r" % extra)
        if read == seen:                    # the same bubbles: then each one's words, to its last word, and quotes
            for w, g in zip(want, got):
                if readable(w) and cut_short(w["text"], g["text"]):
                    problems.append("words lost: drawn %r, read %r" % (w["text"], g["text"]))
                q = quote_problem(w, g)
                if q:
                    problems.append(q)
        wp, gp = want_picked.get(name), got_picked.get(name)
        if wp and not gp:
            problems.append("the bar over the box (%s) was not read as what I swiped to answer" % wp)
        elif gp and not wp:
            problems.append("a PICKED line where nothing was swiped: %s" % gp)
        elif wp and (wp.split(":")[0] != gp.split(":")[0] or cut_short(wp.split(": ", 1)[1], gp.split(": ", 1)[1])):
            problems.append("PICKED says %r, should say %r" % (gp, wp))
        elif wp and verbose:
            print("          picked: %s" % gp)
        if problems:
            bad += 1
        elif limit:
            limits += 1
        if problems or limit or verbose:
            print("%s %s" % ("WRONG  " if problems else ("limit  " if limit else "ok     "), name))
            for p in problems + ([limit] if limit and not problems else []):
                print("          " + p)
            if problems and verbose:
                for g in got:
                    print("            %s: %s" % (g["who"], g["text"]))
    print("\n%d of %d pictures read wrongly; %d more hold a bubble without words that nothing gives away"
          % (bad, len(want_all), limits))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
