#!/usr/bin/env python3
"""Compare what the phone's reader made of the made-up chats with what was drawn.

    python tools/check_test_chats.py <dir with expected.json> <ocrfile.txt from the phone> [-v]

For each picture: the speakers in order, the words (loosely: the fast reader gets a letter wrong now and then),
and above all the END of the chat, since that decides what a reply answers: who spoke last and how many
messages of theirs are open.

A bubble with no words in it (emoji only) cannot be read. Where the app prints a time in every bubble the reader
still knows the bubble is there and writes "[a bubble my phone could not read ...]" for it: that counts as right.
Where nothing gives the bubble away it is missing from the transcript: counted apart, as a known limit (the
prompt tells a model that sees the screenshot to look for exactly that)."""
import difflib, io, json, re, sys


def norm(s):
    return re.sub(r"[^a-z0-9]+", "", s.lower())


def parse(path):
    out, name, lines, part = {}, None, [], 0
    for raw in io.open(path, encoding="utf-8", errors="replace").read().split("\n"):
        m = re.match(r"=== (\S+) \((\d+) messages\)", raw)
        if m:
            name, lines, part = m.group(1), [], 0
            out[name] = lines
            continue
        if raw.startswith("--- "):
            part += 1
            continue
        if name and part == 0 and raw.strip():
            m = re.match(r"(ME|THEM)(?: \(replying to [^)]*\))?: (.*)", raw)
            if m:
                lines.append({"who": m.group(1), "text": m.group(2)})
            elif lines:
                lines[-1]["text"] += " " + raw.strip()
    return out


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


def main():
    want_all = json.load(io.open(sys.argv[1] + "/expected.json", encoding="utf-8"))
    got_all = parse(sys.argv[2])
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
