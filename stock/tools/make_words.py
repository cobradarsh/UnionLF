"""Builds stock/Keyboard/wa_words_en.txt, the word list behind the Wingman keyboard's swipe typing and suggestions.

Source: en_US_wordlist.combined from the Android Open Source Project's keyboard (LatinIME,
platform/packages/inputmethods/LatinIME, dictionaries/), Apache License 2.0. Each word there carries a frequency
from 0 to 255 (a log scale). Kept here: the most common words (not those marked not_a_word; offensive ones are kept but never offered, see
below), plus
Wingman's own additions below: chat shorthand and Hinglish, which the Android list does not have, and a floor
under words chats use far more than books do, with frequencies set by hand.

    python stock/tools/make_words.py <en_US_wordlist.combined> [count]

The output is plain text: a header (lines starting with #), then "word<TAB>frequency" lines, most common first.
Contractions need no list of their own: the keyboard matches "dont" to "don't" by the letters alone.
"""
import os
import re
import sys

KEEP = 60000

# Wingman's own additions (not from Android's list): chat shorthand and Hinglish, as people type them in chats.
# Frequencies on Android's 0..255 scale: 'the' is 222, 'perfect' 130, 'sapling' 66.
# camel-case names worth keeping whatever their frequency
BRANDS = {"iPhone", "iPad", "iPod", "iOS", "eBay", "YouTube", "LinkedIn", "WhatsApp", "FaceTime",
          "AirPods", "iCloud", "iMessage", "PlayStation", "McDonald's", "MacBook", "iTunes"}

EXTRA = {
    # chat shorthand
    "lol": 150, "lmao": 135, "omg": 140, "btw": 130, "tbh": 128, "idk": 132, "brb": 118, "ttyl": 112, "wyd": 118,
    "hbu": 112, "wbu": 108, "gn": 115, "gm": 112, "tc": 110, "np": 115, "ty": 118, "ikr": 112, "smh": 108,
    "ngl": 115, "imo": 115, "rn": 118, "bday": 115, "pls": 130, "plz": 125, "thx": 120, "haha": 150,
    "hahaha": 135, "hehe": 128, "hmm": 140, "hmmm": 118, "yay": 128, "yup": 132, "nope": 130, "gonna": 145,
    "wanna": 140, "gotta": 132, "kinda": 132, "sorta": 112, "ya": 125, "yea": 130, "yeah": 160, "okie": 112,
    "okay": 160, "ok": 155, "sup": 112, "wassup": 108, "bruh": 115, "bro": 130, "sis": 115, "babe": 128,
    "bae": 112, "cuz": 118, "coz": 118, "cos": 110, "tho": 125, "thru": 112, "u": 140, "ur": 135, "r": 120,
    "gud": 108, "dm": 115, "irl": 108, "fyi": 112, "asap": 125, "af": 108, "istg": 100, "lowkey": 115,
    "highkey": 100, "vibe": 125, "vibes": 125, "vibing": 108, "slay": 108, "rizz": 100, "cutie": 115,
    "selfie": 115, "emoji": 112, "insta": 115, "whatsapp": 118, "hinge": 108, "bumble": 105, "tinder": 105,
    "goodnight": 128, "gnight": 100, "morning": 150, "sweetheart": 118, "hottie": 100, "wifey": 100,
    # Hinglish
    "hai": 140, "hain": 128, "nahi": 138, "nahin": 120, "nai": 112, "kya": 138, "haan": 132, "haa": 112,
    "haanji": 108, "acha": 132, "achha": 125, "accha": 120, "achcha": 105, "achhi": 115, "acchi": 110,
    "theek": 130, "thik": 120, "yaar": 135, "bhai": 132, "bhaiya": 112, "didi": 110, "kar": 128, "karo": 125,
    "karna": 120, "karne": 118, "karta": 115, "karti": 115, "karte": 115, "kiya": 125, "kiye": 112, "kuch": 132,
    "kuchh": 112, "bas": 125, "abhi": 132, "mein": 132, "mujhe": 128, "mujhko": 105, "tum": 132, "tu": 125,
    "aap": 130, "hum": 125, "ham": 105, "kal": 128, "aaj": 130, "kaise": 128, "kaisa": 118, "kaisi": 118,
    "kyun": 125, "kyu": 120, "kab": 120, "kahan": 120, "kaha": 112, "kaun": 118, "matlab": 120, "pata": 125,
    "sab": 125, "sahi": 125, "bohot": 118, "bahut": 120, "bht": 108, "chal": 120, "chalo": 125, "ho": 132,
    "hoon": 120, "hu": 118, "hun": 108, "tha": 120, "thi": 120, "raha": 118, "rahi": 118, "rahe": 115,
    "gaya": 118, "gayi": 115, "gaye": 112, "mera": 125, "meri": 125, "mere": 125, "tera": 118, "teri": 118,
    "tere": 118, "apna": 115, "apni": 115, "apne": 115, "uska": 110, "uski": 110, "unka": 105, "ek": 120,
    "arre": 118, "arey": 108, "oye": 108, "ji": 120, "bilkul": 115, "zaroor": 112, "jaldi": 115, "baad": 118,
    "pehle": 115, "sach": 115, "pyaar": 118, "pyar": 118, "dil": 120, "khana": 118, "ghar": 120, "kaam": 120,
    "din": 118, "raat": 115, "subah": 112, "shaam": 110, "phir": 118, "fir": 110, "wapas": 108, "yahan": 112,
    "wahan": 108, "idhar": 108, "udhar": 105, "saath": 115, "liye": 118, "wala": 115, "wali": 112, "wale": 112,
    "kitna": 112, "kitni": 108, "itna": 112, "itni": 108, "thoda": 115, "thodi": 112, "zyada": 112,
    "jyada": 108, "mast": 115, "badhiya": 115, "bekar": 105, "bakwas": 105, "pagal": 112, "chup": 105,
    "dekho": 112, "dekh": 112, "suno": 112, "sun": 125, "bolo": 115, "bol": 112, "batao": 115, "bata": 115,
    "samjha": 108, "samjhi": 105, "samajh": 108, "chahiye": 115, "sakta": 112, "sakti": 108, "sakte": 108,
    "lagta": 112, "lagti": 108, "laga": 108, "lagi": 108, "hoga": 112, "hogi": 108, "kabhi": 112,
    "hamesha": 108, "sirf": 112, "bhi": 132, "aur": 132, "lekin": 112, "toh": 125, "ki": 125, "ka": 125,
    "ke": 125, "ko": 125, "se": 125, "pe": 115, "mai": 115, "tumhe": 112, "tumhara": 108, "tumhari": 108,
    "aapka": 108, "aapki": 108, "koi": 118, "dost": 115, "jaan": 115, "jaanu": 108, "babu": 108, "shona": 100,
    "sundar": 105, "chai": 118, "milte": 112, "milo": 108, "milna": 108, "aaja": 108, "aao": 108, "jao": 110,
    "chalega": 108, "shukriya": 100, "namaste": 108, "mat": 120, "pakka": 112, "scene": 120, "timepass": 100,
    "nhi": 125, "ni": 105, "kr": 115, "kro": 112, "krna": 108, "krke": 100, "mtlb": 105, "pta": 112, "bhot": 110,
    "vo": 112, "wo": 115, "ye": 120, "yeh": 118, "woh": 112, "yr": 112, "hn": 105, "thk": 100, "sb": 108,
    "kb": 105, "jb": 105, "tb": 105, "mei": 108, "rha": 112, "rhi": 110, "rhe": 108, "gya": 110, "gyi": 108,
    "kese": 105, "kesa": 105, "kyuki": 105, "kyunki": 105, "pr": 105, "sath": 110, "tujhe": 108, "tujhse": 100,
    "mujhse": 105, "usko": 105, "unko": 100, "isko": 100, "kidhar": 100, "abe": 100, "achaa": 105, "hehehe": 105,
    "bhaut": 100, "acchha": 100, "kal": 128, "parso": 100, "jaa": 108, "aa": 108, "kha": 100, "kaha": 112,
    # more chat shorthand
    "fr": 112, "tmrw": 112, "tmr": 105, "tom": 112, "bc": 110, "ofc": 115, "ily": 108, "hbd": 108, "abt": 108,
    "bf": 112, "gf": 112, "bestie": 112, "lmk": 112, "hmu": 105, "nvm": 112, "ig": 110, "dms": 105, "omw": 112,
    "rofl": 105, "jk": 112, "kk": 108, "hahah": 112, "hahahaha": 105, "ohh": 118, "ohhh": 105, "umm": 115,
    "ummm": 100, "yayy": 100, "yess": 105, "yesss": 100, "noo": 105, "nooo": 100, "sooo": 108, "soo": 108,
    "sry": 105, "msg": 112, "msgs": 105, "pic": 125, "pics": 120, "vid": 110, "fav": 115, "fave": 108,
    "convo": 112, "bday": 115, "obv": 105, "obvs": 100, "prolly": 105, "def": 115, "deffo": 100, "gr8": 100,
    # food and places people mention in chats in India
    "dosa": 112, "idli": 108, "vada": 105, "samosa": 110, "paneer": 112, "roti": 110, "naan": 108, "dal": 112,
    "chole": 105, "rajma": 105, "paratha": 108, "poha": 105, "upma": 100, "maggi": 108, "momos": 110,
    "chaat": 108, "lassi": 105, "biryani": 118, "tikka": 108, "masala": 112, "kulfi": 105, "jalebi": 105,
    "ladoo": 100, "gulab": 105, "jamun": 105, "pani": 112, "puri": 108, "pav": 105, "bhaji": 105, "thali": 105,
    "swiggy": 108, "zomato": 108, "blinkit": 100, "zepto": 100, "ola": 105, "uber": 115, "rapido": 100,
    "bengaluru": 108, "gurgaon": 105, "noida": 105, "pune": 110, "hyderabad": 110, "chennai": 110, "kolkata": 108,
    "goa": 112, "jaipur": 105, "indiranagar": 100, "koramangala": 100, "bandra": 100, "diwali": 112, "holi": 110,
}

# Upper-case words kept (every other one, such as DWT or RFK, is left out).
CAPS = {"OK", "UK", "US", "USA", "TV", "PC", "DVD", "CD", "BBC", "CNN", "FBI", "NASA", "BBQ", "BMW", "CEO", "DJ",
        "GPS", "HD", "ID", "LA", "NYC", "PM", "AM", "VIP", "VR", "AI", "DIY", "ATM", "SUV", "MBA", "EU", "IPL", "IIT",
        "NRI", "UPI", "MRI", "ICU", "IQ", "UFO", "NBA", "NFL", "FIFA", "GIF", "PDF", "SMS", "USB", "WiFi"}

# Words a chat needs more often than the book and news text behind Android's list: at least this frequency.
AT_LEAST = {
    "I'm": 178, "it's": 168, "don't": 185, "can't": 165, "won't": 158, "I'll": 165, "I'd": 145, "you're": 162,
    "that's": 162, "what's": 155, "he's": 140, "she's": 145, "there's": 140, "isn't": 140, "didn't": 160,
    "doesn't": 150, "wasn't": 140, "couldn't": 144, "wouldn't": 140, "shouldn't": 130, "haven't": 140,
    "hasn't": 125, "aren't": 135, "you'll": 140, "you've": 135, "they're": 140, "they'll": 125, "who's": 125,
    "how's": 135, "you'd": 125, "they've": 120, "weren't": 115, "let's": 150, "we're": 140, "we'll": 135,
    "I've": 160, "here's": 125, "y'all": 100, "where's": 120, "when's": 105, "weird": 130,
    "hi": 155, "hey": 150, "hello": 160, "cute": 135, "gorgeous": 125, "beautiful": 140, "pretty": 150,
    "babe": 130, "sweet": 130, "tonight": 140, "tomorrow": 145, "weekend": 140, "coffee": 140, "dinner": 140,
    "lunch": 135, "date": 140, "plans": 140, "free": 145, "busy": 135, "sure": 155, "great": 155, "awesome": 140,
    "nice": 155, "cool": 150, "love": 160, "miss": 145, "smile": 135, "pic": 130, "pics": 125, "photo": 135,
    "photos": 130, "text": 140, "call": 150, "sleep": 140, "morning": 150, "night": 150, "today": 155,
    "yes": 165, "yeah": 162, "no": 175, "maybe": 150, "please": 150, "thanks": 150, "thank": 150, "sorry": 150,
    "wow": 140, "fun": 145, "funny": 135, "haha": 150, "lol": 150, "okay": 160, "ok": 158, "good": 170,
    "really": 165, "actually": 150, "honestly": 135, "literally": 130, "definitely": 140, "probably": 145,
    "wait": 150, "tell": 160, "talk": 150, "meet": 145, "drink": 135, "drinks": 130, "movie": 135, "trip": 135,
}


OFFENSIVE_CAP = 60
MILD = {"sexy", "damn"}             # dating-chat words the list marks (possibly) offensive


def main():
    src = sys.argv[1]
    keep = int(sys.argv[2]) if len(sys.argv) > 2 else KEEP
    here = os.path.dirname(os.path.abspath(__file__))
    out = os.path.join(here, "..", "Keyboard", "wa_words_en.txt")
    words, capped, blocked = [], set(), set()
    for line in open(src, encoding="utf-8"):
        if line.startswith(" word="):
            d = dict(kv.split("=", 1) for kv in line.strip().split(","))
            if d.get("not_a_word"):
                continue
            w, f = d["word"], int(d["f"])
            if w not in MILD and d.get("flags") == "offensive":
                blocked.add(w)
            elif w not in MILD and d.get("possibly_offensive") == "true":
                capped.add(w)
            if not re.fullmatch(r"[A-Za-z][A-Za-z'\-]*", w):    # letters only (and ' or -): no digits, no accents
                continue
            if d.get("flags") == "abbreviation" or (len(w) > 1 and w.replace("'", "").isupper() and w not in CAPS):
                continue                                     # DWT, RFK: noise for a chat keyboard
            if w[0].isupper() and f < 75:                    # rare names and places
                continue
            # O'Toole, McGrath, DuPont: surnames a swipe lands on by mistake far more often than anyone types them
            if w[0].isupper() and "'" in w and f < 110 and w not in BRANDS:
                continue
            if any(c.isupper() for c in w[1:]) and f < 100 and w not in BRANDS:
                continue
            words.append((w, f))
    common = {w.lower(): f for w, f in words}
    # Possessives ("Carr's", "pole's") crowd out plurals in a swipe: kept only when common, or of a common word.
    words = [(w, f) for w, f in words
             if not w.endswith("'s") or f >= 100 or (w[0].islower() and common.get(w[:-2], 0) >= 130)]
    words.sort(key=lambda wf: -wf[1])                      # stable: the list's own order among equals
    kept, seen = [], set()
    for w, f in words:
        if w.lower() in seen and w != w.lower():           # 'Will' after 'will': the plain form is enough
            continue
        if len(kept) >= keep:
            break
        kept.append([w, f])
        seen.add(w)
    # Offensive words stay in, chosen by their own frequency, so that typed they are left alone (no "ducking"),
    # but they are never offered, as with Android's "Block offensive words": those the list marks offensive get
    # frequency 0 (no swipe, completion or correction gives them), those it marks possibly offensive sit below
    # the autocorrect floor (70). Two mild ones a dating chat uses often keep their frequency.
    for k in kept:
        if k[0] in blocked:
            k[1] = 0
        elif k[0] in capped:
            k[1] = min(k[1], OFFENSIVE_CAP)
    index = {w: i for i, (w, f) in enumerate(kept)}
    for w, f in EXTRA.items():
        if w in index:
            kept[index[w]][1] = max(kept[index[w]][1], f)
        else:
            kept.append([w, f])
    index = {w: i for i, (w, f) in enumerate(kept)}
    for w, f in AT_LEAST.items():
        if w in index:
            kept[index[w]][1] = max(kept[index[w]][1], f)
        else:
            kept.append([w, f])
    kept.sort(key=lambda wf: -wf[1])
    with open(out, "w", encoding="utf-8", newline="\n") as o:
        o.write("# Wingman keyboard word list, made by stock/tools/make_words.py. Words and frequencies (0..255) from\n")
        o.write("# en_US_wordlist.combined of the Android Open Source Project keyboard (LatinIME), Apache License 2.0,\n")
        o.write("# trimmed to the most common words; chat shorthand and Hinglish added by Wingman.\n")
        for w, f in kept:
            o.write(f"{w}\t{f}\n")
    print(f"{len(kept)} words -> {os.path.normpath(out)}")


if __name__ == "__main__":
    main()
