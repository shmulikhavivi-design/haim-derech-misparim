#!/usr/bin/env python3
"""Offline public-guide regression checks. No production data, network, or ad requests."""
from html.parser import HTMLParser
from pathlib import Path
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
BASE = "https://haimderechmisparim.com"
SLUGS = ("life-path", "compatibility", "first-date", "communication", "safe-dating", "profile")
PUBLISHER = "5427442055891431"

class Page(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.h1 = 0
        self.article = 0
        self.links = []
        self.canonicals = []
        self.meta = {}
        self.scripts = []
        self.external_scripts = []
        self.html = {}
        self.inline_events = []
        self.script = None
        self._article_depth = 0
        self.article_text = []
    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "html":
            self.html = a
        if tag == "h1":
            self.h1 += 1
        if tag == "article":
            self.article += 1
            self._article_depth += 1
        if tag == "a":
            self.links.append(a.get("href", ""))
        if tag == "link" and a.get("rel") == "canonical":
            self.canonicals.append(a.get("href"))
        if tag == "meta" and "name" in a:
            self.meta[a["name"]] = a.get("content")
        if tag == "script":
            if a.get("src"):
                self.external_scripts.append(a["src"])
            else:
                self.script = []
        self.inline_events.extend(k for k in a if k.startswith("on"))
    def handle_data(self, data):
        if self.script is not None:
            self.script.append(data)
        if self._article_depth:
            self.article_text.append(data)
    def handle_endtag(self, tag):
        if tag == "script" and self.script is not None:
            self.scripts.append("".join(self.script))
            self.script = None
        if tag == "article":
            self._article_depth -= 1

def page(path):
    p = Page()
    p.feed(path.read_text(encoding="utf-8"))
    return p

def require(value, message):
    if not value:
        raise AssertionError(message)

def no_ads(path):
    text = path.read_text(encoding="utf-8")
    require(not re.search(r"adsbygoogle|googlesyndication", text, re.I), f"unexpected ad script: {path}")

def main():
    guides = ROOT / "guides"
    sitemap = ET.parse(ROOT / "sitemap.xml")
    ns = {"s": "http://www.sitemaps.org/schemas/sitemap/0.9"}
    actual = [e.text for e in sitemap.findall("s:url/s:loc", ns)]
    urls = [BASE + "/", BASE + "/guides/"] + [BASE + "/guides/" + s + ".html" for s in SLUGS]
    require(len(actual) == len(set(actual)) and set(actual) == set(urls), "sitemap mismatch")
    descriptions = []
    for slug in ("index", *SLUGS):
        path = guides / f"{slug}.html"
        p = page(path)
        expected = BASE + ("/guides/" if slug == "index" else f"/guides/{slug}.html")
        require(p.html.get("lang") == "he" and p.html.get("dir") == "rtl", f"language/direction: {path}")
        require(p.h1 == 1 and p.canonicals == [expected], f"heading/canonical: {path}")
        require(bool(p.meta.get("description")), f"missing description: {path}")
        descriptions.append(p.meta["description"])
        require(not p.scripts and not p.external_scripts and not p.inline_events, f"scripts or inline events: {path}")
        require("./index.html" in p.links and "../index.html" in p.links, f"navigation: {path}")
        for link in p.links:
            if link.startswith("./"):
                require((guides / link).is_file(), f"broken guide link: {link}")
        if slug == "index":
            for item in SLUGS:
                require(f"./{item}.html" in p.links, f"missing hub link: {item}")
        else:
            require(p.article == 1, f"missing main editorial article: {path}")
            require(len(" ".join(p.article_text).split()) >= 150, f"article too short: {path}")
        no_ads(path)
        print(f"PASS {path.relative_to(ROOT)}")
    require(len(descriptions) == len(set(descriptions)), "duplicate meta descriptions")
    for name in ("index.html", "staging.html"):
        path = ROOT / name
        p = page(path)
        require(p.links.count("guides/index.html") == 3, f"missing public entry links: {name}")
        if name == "index.html":
            require(p.meta.get("google-adsense-account") == f"ca-pub-{PUBLISHER}", "publisher verification mismatch")
        no_ads(path)
        with tempfile.TemporaryDirectory() as tmp:
            for i, script in enumerate(p.scripts):
                js = Path(tmp) / f"inline-{i}.js"
                js.write_text(script, encoding="utf-8")
                subprocess.run(["node", "--check", str(js)], check=True, capture_output=True, text=True)
        print(f"PASS {name}: {len(p.scripts)} inline scripts checked; all three guide links")
    require((ROOT / "ads.txt").read_text().strip() == f"google.com, pub-{PUBLISHER}, DIRECT, f08c47fec0942fa0", "ads.txt mismatch")
    require(f"Sitemap: {BASE}/sitemap.xml" in (ROOT / "robots.txt").read_text(), "robots sitemap missing")
    for name in ("hdm-photo-view.js","hdm-auto-profiles.js"):
        subprocess.run(["node","--check",str(ROOT/name)],check=True,capture_output=True,text=True)
    print("PASS sitemap, robots, ads.txt, and existing JS syntax; no ad SDK loaded")

if __name__ == "__main__":
    main()
