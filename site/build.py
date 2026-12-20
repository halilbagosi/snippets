#!/usr/bin/env python3
"""Builds the Snippets document pages (support, privacy, license) into
site/<page>/index.html from one shared shell.

- support and privacy come from site/pages/<page>.html (just the content);
- license is the EULA the app bundles, so Help > License Agreement and the
  website always show the same text.

It also inlines style.css and home.css (minified) into every page, and writes\nsite.min.js from site.js, fingerprinted in every page's script tag.

The landing page (site/index.html) is written by hand, except for its
search/social metadata, favicons and header, which this script fills in
between <!-- seo -->, <!-- favicons --> and <!-- header --> markers so every
page shares one nav and one set of head tags, and the version between
<!-- version --> markers: the newest release in site/appcast.xml, the same
feed installed copies update from. release.sh runs this after adding a
release to the feed.

Guides (site/guides/<slug>/index.html) come from site/pages/guides/<slug>.html,
listed in GUIDES below; the script adds each one's related-guides and download
footer, writes the site/guides/ index, and lists them on the home page between
<!-- guides --> markers.

For search engines it also writes sitemap.xml, robots.txt and 404.html, and
structured data (JSON-LD): the app on the home page, the FAQ on support, an
article and breadcrumbs on every guide.

It also writes redirect pages at the old /snippets/ paths, where the site
lived before it moved to the root of snippets.halilbagosi.com; older builds
of the app link there. Run after
changing a page fragment, the shell below, or EULA.txt:

    python3 site/build.py
"""

import hashlib
import html
import json
import re
import subprocess
import xml.etree.ElementTree as ET
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "site"
EULA = ROOT / "Sources/Snippets/Resources/EULA.txt"

# Every canonical URL, og:url and sitemap entry is built from this.
SITE_URL = "https://snippets.halilbagosi.com"

# Where "Support Snippets" sends people.
SPONSOR = "https://github.com/sponsors/halilbagosi"

# The DMG the latest (non-pre-) release in the Pages repo carries.
DOWNLOAD = "https://github.com/halilbagosi/snippetsPage/releases/latest/download/Snippets.dmg"

AUTHOR = {"@type": "Person", "@id": f"{SITE_URL}/#author", "name": "Halil Bagosi",
          "url": "https://halilbagosi.com", "sameAs": ["https://github.com/halilbagosi"]}

# What the home page says to search engines and link previews. Keep the title
# under ~60 characters and the description under ~160, or results cut them.
HOME_TITLE = "Snippets: Free Code Snippet Manager & Organizer for Mac"
HOME_DESCRIPTION = ("A free code snippet manager and organizer for Mac. Save, search and live-preview "
                    "the code you reuse, and share it with Claude Code, Codex and Cursor over MCP.")
SOCIAL_IMAGE = ("media/social-card.png", 1200, 630,
                "Snippets, the free code snippet manager for Mac, showing its gallery of snippets.")

SHELL = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
{seo}
  <meta name="theme-color" content="#f5f6f8" media="(prefers-color-scheme: light)">
  <meta name="theme-color" content="#0e1014" media="(prefers-color-scheme: dark)">
{favicons}
  <link rel="stylesheet" href="{base}style.css">
  <script>try{{var n=navigator;if(/iPhone|iPad|iPod|Android/i.test(n.userAgent))document.documentElement.dataset.device="mobile"}}catch(e){{}}</script>
  <script src="{base}site.js" defer></script>
  <script data-goatcounter="https://snippetsapp.goatcounter.com/count" async src="https://gc.zgo.at/count.js"></script>
</head>
<body>
  <div class="backdrop" aria-hidden="true">
    <div class="glow glow-a"></div>
    <div class="glow glow-b"></div>
  </div>

{header}
  <main class="doc">
    <div class="wrap wrap-narrow">
{body}
    </div>
  </main>

  <footer class="site-footer">
    <div class="wrap">
      <span>© 2026 Halil Bagosi</span>
      <nav aria-label="Footer">
        <a href="{base}guides/">guides</a>
        <a href="{base}support/">support</a>
        <a href="{base}privacy/">privacy</a>
        <a href="{base}license/">license</a>
      </nav>
    </div>
  </footer>
</body>
</html>
"""

PAGES = {
    "support": ("Snippets Support: Help and FAQ for the Mac App",
                "Get help with Snippets, the free code snippet manager for Mac: answers to common "
                "questions about previews, Swift, AI agents and MCP, and how to contact support."),
    "privacy": ("Privacy Policy · Snippets for Mac",
                "Snippets collects no personal data. Your code snippet library stays on your Mac "
                "unless you connect an AI agent."),
    "license": ("License Agreement · Snippets for Mac",
                "The end user licence agreement for Snippets for macOS: free for personal and "
                "commercial use."),
    # Opened from share links: the snippets ride in the URL fragment and are
    # decoded in the browser, so this page never sees them server-side.
    "s": ("Shared snippets · Snippets",
              "Code shared from Snippets for macOS. Read it here, or open it in the app."),
}

# Guides, in the order the index and the home page list them:
# slug -> (title, description, short name for cards, date first published).
GUIDES = {
    "organize-code-snippets-mac": (
        "How to Organize Code Snippets on Mac",
        "Turn scattered gists, notes and repos into one searchable code library: collections, "
        "language filters, favorites and menu bar copy in a free Mac snippet manager.",
        "Organize your code snippets",
        "2026-12-20"),
    "agentic-coding-mac": (
        "Agentic Coding on macOS: Claude Code, Codex and Your Snippets",
        "Set up agentic coding on your Mac so Claude Code, Codex, Cursor or Copilot reuse your "
        "proven code from a local snippet library over MCP, instead of rewriting it.",
        "Agentic coding on macOS",
        "2026-12-20"),
    "mcp-code-snippets": (
        "Share Code Snippets with Claude Code, Codex and Cursor (MCP)",
        "Connect your code snippet library to Claude Code, Codex, Copilot, Cursor or Gemini CLI "
        "over MCP, so agents can find, use and save your snippets.",
        "Your snippets in every AI agent",
        "2026-12-08"),
    "glsl-metal-shader-preview": (
        "Preview GLSL and Metal Shaders Live on Mac",
        "Write a fragment shader, see it run instantly. Snippets previews Shadertoy-style GLSL "
        "and Metal shaders on your Mac, with sliders for your uniforms.",
        "Live GLSL and Metal shader previews",
        "2026-12-08"),
    "swiftui-preview-without-xcode-project": (
        "Preview SwiftUI Code Without an Xcode Project",
        "Run a SwiftUI view, button style or Swift script from a snippet, with no Xcode project: "
        "#Preview blocks render as in Xcode, compiled by the Xcode you have.",
        "SwiftUI previews without a project",
        "2026-12-08"),
    "react-component-preview": (
        "Live-Preview React, HTML and CSS Snippets on Mac",
        "Keep React components and HTML/CSS snippets in a library that renders them live, with "
        "Tailwind built in and a slider for every prop default.",
        "Live React and HTML previews",
        "2026-12-08"),
}
GUIDES_INDEX = ("Guides · Snippets, the Code Snippet Manager for Mac",
                "How to organize code snippets on Mac, set up agentic coding with Claude Code and "
                "Codex, and live-preview shaders, SwiftUI views and React components.")

NOT_FOUND = ("Page not found · Snippets", "This page doesn't exist.", """<p class="eyebrow reveal">// 404</p>
<h1 class="headline reveal">Nothing here.</h1>
<p class="lede reveal">This page doesn’t exist, or it has moved. Try the
<a href="/">Snippets home page</a>, or one of these:</p>
<ul class="reveal">
  <li><a href="/#features">What Snippets does</a></li>
  <li><a href="/guides/">Guides</a></li>
  <li><a href="/support/">Support and common questions</a></li>
  <li><a href="/privacy/">Privacy policy</a></li>
  <li><a href="/license/">License agreement</a></li>
</ul>""")


def attr(text: str) -> str:
    return html.escape(text, quote=True)


def jsonld(data) -> str:
    # "</" can't appear inside a <script>, so escape the slash.
    return ('  <script type="application/ld+json">\n'
            + indent(json.dumps(data, ensure_ascii=False, indent=2).replace("</", "<\\/"), "  ")
            + "\n  </script>")


def seo(path, title, description, *, data=None, index=True, kind="website"):
    """<title>, description, canonical, Open Graph, Twitter card and JSON-LD.
    `path` is the page's path from the site root, such as "support/"."""
    url = f"{SITE_URL}/{path}"
    image, width, height, alt = SOCIAL_IMAGE
    tags = [
        f"  <title>{html.escape(title)}</title>",
        f'  <meta name="description" content="{attr(description)}">',
    ]
    if not index:
        tags.append('  <meta name="robots" content="noindex">')
        return "\n".join(tags)
    tags += [
        f'  <link rel="canonical" href="{url}">',
        f'  <meta property="og:type" content="{kind}">',
        '  <meta property="og:site_name" content="Snippets">',
        '  <meta property="og:locale" content="en_US">',
        f'  <meta property="og:url" content="{url}">',
        f'  <meta property="og:title" content="{attr(title)}">',
        f'  <meta property="og:description" content="{attr(description)}">',
        f'  <meta property="og:image" content="{SITE_URL}/{image}">',
        f'  <meta property="og:image:width" content="{width}">',
        f'  <meta property="og:image:height" content="{height}">',
        f'  <meta property="og:image:alt" content="{attr(alt)}">',
        '  <meta name="twitter:card" content="summary_large_image">',
    ]
    if data:
        tags.append(jsonld(data))
    return "\n".join(tags)


def favicons(base: str) -> str:
    # The un-themed 192px icon is for search results (Google wants a multiple
    # of 48px); browsers use the later, theme-matched ones.
    return (f'  <link rel="icon" href="{base}favicon.ico" sizes="48x48">\n'
            f'  <link rel="icon" href="{base}icon-192.png" type="image/png" sizes="192x192">\n'
            f'  <link rel="icon" href="{base}icon-light.png" media="(prefers-color-scheme: light)">\n'
            f'  <link rel="icon" href="{base}icon-dark.png" media="(prefers-color-scheme: dark)">\n'
            f'  <link rel="apple-touch-icon" href="{base}apple-touch-icon.png">')


def header(base, current):
    """The nav every page shares. `base` is the path back to the site root."""
    mark = ' aria-current="page"'
    links = f'      <a href="{base}#features">features</a>\n' + "\n".join(
        f'      <a href="{base}{p}/"{mark if p == current else ""}>{p}</a>'
        for p in ("guides", "support", "privacy", "license")
    )
    return f"""  <header class="nav glass">
    <a class="brand" href="{base or './'}"><img class="theme-light" src="{base}icon-light-64.png" width="28" height="28" alt=""><img class="theme-dark" src="{base}icon-dark-64.png" width="28" height="28" alt="">snippets</a>
    <nav class="nav-links" aria-label="Site">
{links}
    </nav>
    <a class="btn btn-glass btn-sponsor" href="{SPONSOR}" target="_blank" rel="noopener" aria-label="Support Snippets"><svg viewBox="0 -.55 16 16" fill="currentColor" aria-hidden="true"><path d="M8 14.2 6.9 13.2C3 9.7.5 7.4.5 4.6.5 2.4 2.2.7 4.4.7c1.2 0 2.5.6 3.6 1.8C9.1 1.3 10.4.7 11.6.7c2.2 0 3.9 1.7 3.9 3.9 0 2.8-2.5 5.1-6.4 8.6z"/></svg><span>Support Snippets</span></a>
    <a class="btn btn-primary" href="{DOWNLOAD}" aria-label="Download Snippets for Mac" data-goatcounter-click="download-dmg" data-goatcounter-title="Snippets.dmg"><svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M8 2v8.5M4.5 7 8 10.5 11.5 7M3 13.5h10"/></svg><span>download</span></a>
  </header>
"""


def license_body() -> str:
    # One line, newlines as &#10;: the legal block is pre-wrap, so the page
    # indentation applied below must not reach inside it.
    eula = html.escape(EULA.read_text().strip()).replace("\n", "&#10;")
    return f"""<p class="eyebrow reveal">// license</p>
<h1 class="headline reveal">License Agreement</h1>
<p class="lede reveal">Snippets is free to use, at home and at work. This is the agreement you
accept by installing it. The same text is in the app under Help ▸ License Agreement.</p>

<div class="card glass reveal">
  <div class="legal">{eula}</div>
</div>

<p class="reveal">Snippets also includes open-source components under their own MIT licences. The app
lists them under Help ▸ Third-Party Notices.</p>"""


def plain(fragment: str) -> str:
    """The text of an HTML fragment, tags dropped and whitespace collapsed."""
    text = " ".join(html.unescape(re.sub(r"<[^>]+>", " ", fragment)).split())
    return re.sub(r" ([,.;:!?])(?=\s|$)", r"\1", text)


def faq_data(body: str):
    """FAQPage structured data from the support page's <details> questions."""
    pairs = re.findall(r"<details>\s*<summary>(.*?)</summary>(.*?)</details>", body, re.S)
    if not pairs:
        raise SystemExit("error: site/pages/support.html has no <details> questions")
    return {"@context": "https://schema.org", "@type": "FAQPage", "mainEntity": [
        {"@type": "Question", "name": plain(q),
         "acceptedAnswer": {"@type": "Answer", "text": plain(a)}} for q, a in pairs]}


def home_data(version: str):
    """The app, the site and its author, for the home page."""
    return {"@context": "https://schema.org", "@graph": [
        {"@type": "WebSite", "@id": f"{SITE_URL}/#website", "url": f"{SITE_URL}/",
         "name": "Snippets", "alternateName": "Snippets for Mac", "inLanguage": "en",
         "publisher": {"@id": AUTHOR["@id"]}},
        AUTHOR,
        {"@type": "SoftwareApplication", "@id": f"{SITE_URL}/#app", "name": "Snippets",
         "alternateName": "Snippets for Mac", "url": f"{SITE_URL}/",
         "description": HOME_DESCRIPTION,
         "applicationCategory": "DeveloperApplication",
         "applicationSubCategory": "Code snippet manager",
         "operatingSystem": "macOS 26 or later",
         "softwareVersion": version,
         "softwareRequirements": "macOS 26 or later. Swift previews need Xcode.",
         "downloadUrl": DOWNLOAD, "installUrl": DOWNLOAD,
         "isAccessibleForFree": True,
         "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
         "image": f"{SITE_URL}/icon-light.png",
         "screenshot": [f"{SITE_URL}/media/gallery-light.webp", f"{SITE_URL}/media/gallery-dark.webp"],
         "featureList": [
             "Save, organize and search reusable code snippets in nested collections",
             "Live previews for HTML, CSS, JavaScript, TypeScript, React, GLSL, Metal and Swift",
             "MCP server for Claude Code, Codex, Copilot, Cursor and other AI agents",
             "Efficiency ratings with Claude Code or Gemini CLI",
             "Menu bar quick copy and clipboard capture",
             "Shortcuts and Siri actions",
             "Import and export as a single .snippets file",
         ],
         "author": {"@id": AUTHOR["@id"]}, "publisher": {"@id": AUTHOR["@id"]}},
    ]}


def human_date(iso: str) -> str:
    d = date.fromisoformat(iso)
    return f"{d.day} {d.strftime('%B %Y')}"


def guide_cards(base: str, slugs, *, reveal=True) -> str:
    """Linked cards for `slugs`; `base` is the path back to the site root."""
    cls = "guide-card glass reveal" if reveal else "guide-card glass"
    return '<div class="guide-cards">\n' + "\n".join(
        f'  <a class="{cls}" href="{base}guides/{s}/">\n'
        f'    <h3>{html.escape(GUIDES[s][2])}</h3>\n'
        f'    <p>{html.escape(GUIDES[s][1])}</p>\n'
        f'  </a>' for s in slugs) + "\n</div>"


def breadcrumbs(*trail) -> dict:
    """BreadcrumbList from (name, path) pairs, home first."""
    return {"@type": "BreadcrumbList", "itemListElement": [
        {"@type": "ListItem", "position": i, "name": name, "item": f"{SITE_URL}/{path}"}
        for i, (name, path) in enumerate(trail, 1)]}


def guide_page(slug: str) -> tuple[str, dict]:
    """A guide's body (fragment plus generated header and footer) and its JSON-LD."""
    title, description, short, published = GUIDES[slug]
    source = SITE / "pages" / "guides" / f"{slug}.html"
    modified = max(published, last_changed(source))
    body = (f'<p class="eyebrow reveal"><a href="../">// guides</a></p>\n'
            + source.read_text().rstrip() + "\n\n"
            f"""<div class="card glass guide-cta reveal">
  <h2>Try it in Snippets</h2>
  <p>Snippets is a free code snippet manager for Mac, with live previews and an MCP server for
  your AI agents. No account, no tracking.</p>
  <a class="btn btn-primary" href="{DOWNLOAD}" data-goatcounter-click="download-dmg" data-goatcounter-title="Snippets.dmg">Download for Mac</a>
  <span class="muted">free · macOS 26 or later</span>
</div>

<p class="meta reveal">Updated {human_date(modified)}</p>

<h2 class="reveal">More guides</h2>
""" + guide_cards("../../", [s for s in GUIDES if s != slug]))
    url = f"{SITE_URL}/guides/{slug}/"
    data = {"@context": "https://schema.org", "@graph": [
        {"@type": "TechArticle", "headline": title, "description": description,
         "url": url, "mainEntityOfPage": url, "inLanguage": "en",
         "datePublished": published, "dateModified": modified,
         "image": f"{SITE_URL}/{SOCIAL_IMAGE[0]}",
         "author": AUTHOR, "publisher": {"@id": AUTHOR["@id"]},
         "about": {"@type": "SoftwareApplication", "name": "Snippets", "url": f"{SITE_URL}/",
                   "applicationCategory": "DeveloperApplication", "operatingSystem": "macOS"}},
        breadcrumbs(("Snippets", ""), ("Guides", "guides/"), (title, f"guides/{slug}/")),
    ]}
    if "<details>" in body:
        faq = faq_data(body)
        del faq["@context"]
        data["@graph"].append(faq)
    return body, data


def guides_index() -> tuple[str, dict]:
    body = ("""<p class="eyebrow reveal">// guides</p>
<h1 class="headline reveal">Guides</h1>
<p class="lede reveal">How to get more out of Snippets, the free code snippet manager for Mac:
organize the code you reuse, hand your library to AI agents, and watch shaders, SwiftUI views
and React components run right next to their source.</p>

""" + guide_cards("../", GUIDES))
    data = {"@context": "https://schema.org", "@graph": [
        {"@type": "CollectionPage", "name": "Snippets guides", "url": f"{SITE_URL}/guides/",
         "description": GUIDES_INDEX[1], "inLanguage": "en",
         "hasPart": [{"@type": "TechArticle", "headline": g[0], "url": f"{SITE_URL}/guides/{s}/"}
                     for s, g in GUIDES.items()]},
        breadcrumbs(("Snippets", ""), ("Guides", "guides/")),
    ]}
    return body, data


def home_guides() -> str:
    """The home page's guides section, between <!-- guides --> markers."""
    return f"""    <section id="guides" class="guides wrap" aria-labelledby="guides-title">
      <p class="section-label reveal">// guides</p>
      <h2 id="guides-title" class="headline reveal">Learn the ropes.</h2>
{indent(guide_cards("", GUIDES), "      ")}
      <p class="reveal"><a href="guides/">All guides</a></p>
    </section>
"""


def latest_version() -> str:
    """The shortVersionString of the highest sparkle:version in the appcast."""
    sp = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
    items = ET.parse(SITE / "appcast.xml").getroot().iter("item")
    releases = [(int(i.findtext(sp + "version")), i.findtext(sp + "shortVersionString")) for i in items]
    if not releases:
        raise SystemExit("error: site/appcast.xml lists no releases")
    return max(releases)[1].strip()


def last_changed(*paths: Path) -> str:
    """The newest commit date (YYYY-MM-DD) touching any of `paths`, else today."""
    try:
        out = subprocess.run(["git", "-C", str(ROOT), "log", "-1", "--format=%cs", "--",
                              *map(str, paths)], capture_output=True, text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        out = ""
    return out.strip() or date.today().isoformat()


def indent(text: str, by: str) -> str:
    """Indents every line by `by`, except inside <pre> blocks, where
    whitespace is content."""
    out, in_pre = [], False
    for line in text.splitlines():
        out.append(by + line if line.strip() and not in_pre else line)
        opened, closed = line.rfind("<pre"), line.rfind("</pre>")
        if opened > closed:
            in_pre = True
        elif closed != -1:
            in_pre = False
    return "\n".join(out)


def fill(text: str, name: str, block: str) -> str:
    begin, end = f"<!-- {name} -->\n", f"<!-- /{name} -->"
    if begin not in text or end not in text:
        raise SystemExit(f"error: site/index.html has no <!-- {name} --> marker")
    i, j = text.index(begin) + len(begin), text.index(end)
    return text[:i] + block + text[j:]


for page, (title, description) in PAGES.items():
    body = license_body() if page == "license" else (SITE / "pages" / f"{page}.html").read_text().rstrip()
    data = faq_data(body) if page == "support" else None
    out = SITE / page / "index.html"
    out.parent.mkdir(exist_ok=True)
    # The share page only ever shows someone's link; there is nothing to index.
    out.write_text(SHELL.format(seo=seo(f"{page}/", title, description, data=data, index=page != "s"),
                                base="../", favicons=favicons("../"),
                                header=header("../", page), body=indent(body, "      ")))
    print(f"wrote {out.relative_to(ROOT)}")

# GitHub Pages serves 404.html for any missing path, at any depth, so its
# links are root-relative.
title, description, body = NOT_FOUND
(SITE / "404.html").write_text(SHELL.format(seo=seo("404.html", title, description, index=False),
                                            base="/", favicons=favicons("/"),
                                            header=header("/", None), body=indent(body, "      ")))
print("wrote site/404.html")

for slug, (title, description, _, _) in GUIDES.items():
    body, data = guide_page(slug)
    out = SITE / "guides" / slug / "index.html"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(SHELL.format(seo=seo(f"guides/{slug}/", title, description, data=data, kind="article"),
                                base="../../", favicons=favicons("../../"),
                                header=header("../../", "guides"), body=indent(body, "      ")))
    print(f"wrote {out.relative_to(ROOT)}")
body, data = guides_index()
(SITE / "guides" / "index.html").write_text(
    SHELL.format(seo=seo("guides/", *GUIDES_INDEX, data=data), base="../", favicons=favicons("../"),
                 header=header("../", "guides"), body=indent(body, "      ")))
print("wrote site/guides/index.html")

# The hand-written home page gets the same head tags, header and favicons, between markers.
home = SITE / "index.html"
version = latest_version()
text = home.read_text()
for name, block in (("seo", seo("", HOME_TITLE, HOME_DESCRIPTION, data=home_data(version)) + "\n"),
                    ("favicons", favicons("") + "\n"),
                    ("header", header("", None)),
                    ("guides", home_guides())):
    text = fill(text, name, block)
text, found = re.subn(r"(<!-- version -->).*?(<!-- /version -->)", rf"\g<1>{version}\g<2>", text)
if not found:
    raise SystemExit(f"error: {home.relative_to(ROOT)} has no <!-- version --> marker")
home.write_text(text)
print(f"wrote {home.relative_to(ROOT)} (head, header, favicons, guides, version {version})")

# The site used to live under /snippets/ (halilbagosi.github.io/snippets/...,
# which GitHub now redirects to this domain). Older app builds link to those
# paths, so each one forwards to its new home, and asks not to be indexed.
REDIRECT = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>Snippets</title>
  <meta name="robots" content="noindex">
  <meta http-equiv="refresh" content="0; url={to}">
  <link rel="canonical" href="{url}">
  <script>location.replace("{to}" + location.hash)</script>
</head>
<body>
  <p><a href="{to}">Snippets has moved here.</a></p>
</body>
</html>
"""
for old, new in (("", "/"), ("support/", "/support/"), ("privacy/", "/privacy/"), ("license/", "/license/")):
    out = SITE / "snippets" / old / "index.html"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(REDIRECT.format(to=new, url=SITE_URL + new))
print("wrote redirects under site/snippets/")

# The share page previews snippets with the same runtimes the app bundles,
# fetched only when a preview needs them; site/preview-builder.js is the
# app's preview engine, ported (see WebPreviewBuilderParityTests).
PREVIEW_RUNTIME = ROOT / "Sources" / "Snippets" / "Resources" / "WebPreview"
(SITE / "preview").mkdir(exist_ok=True)
for name in ["react.production.min.js", "react-dom.production.min.js", "babel.min.js",
             "tailwind.browser.min.js", "bootstrap.min.css", "bootstrap.bundle.min.js"]:
    data = (PREVIEW_RUNTIME / name).read_bytes()
    out = SITE / "preview" / name
    if not out.exists() or out.read_bytes() != data:
        out.write_bytes(data)
print("wrote site/preview/ (preview runtimes)")

# Every indexable page, with the date its content last changed.
sources = {
    "": [SITE / "index.html", SITE / "appcast.xml"],
    "guides/": [SITE / "build.py"],
    **{f"guides/{s}/": [SITE / "pages" / "guides" / f"{s}.html"] for s in GUIDES},
    "support/": [SITE / "pages/support.html"],
    "privacy/": [SITE / "pages/privacy.html"],
    "license/": [EULA],
}
urls = "\n".join(
    f"  <url>\n    <loc>{SITE_URL}/{path}</loc>\n    <lastmod>{last_changed(*paths)}</lastmod>\n  </url>"
    for path, paths in sources.items())
(SITE / "sitemap.xml").write_text(
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n' + urls + "\n</urlset>\n")
(SITE / "robots.txt").write_text(
    "User-agent: *\nAllow: /\n\n"
    f"Sitemap: {SITE_URL}/sitemap.xml\n")
print("wrote site/sitemap.xml and site/robots.txt")

# Stylesheets are inlined into every page, minified: a <link> blocks the first
# paint for a round trip per file, and together they are ~11 KB gzipped. The
# <style data-css="…"> tag is refreshed from the file on every run.
def minify_css(css: str) -> str:
    css = re.sub(r"/\*.*?\*/", "", css, flags=re.S)
    css = re.sub(r"\s+", " ", css)
    return re.sub(r"\s*([{};,])\s*", r"\1", css).replace(";}", "}").strip()


# The script is served minified as site.min.js; site.js stays the readable
# source. Conservative: whole-line comments, indentation and blank lines go,
# nothing inside a line is touched.
def minify_js(js: str) -> str:
    lines = (line.strip() for line in js.splitlines())
    return "\n".join(l for l in lines if l and not l.startswith("//")) + "\n"


(SITE / "site.min.js").write_text(minify_js((SITE / "site.js").read_text()))
styles = {name: minify_css((SITE / f"{name}.css").read_text()) for name in ("style", "home")}

# Fingerprint the script in every page (site.min.js?v=<hash>). GitHub Pages
# tells browsers to keep it for 10 minutes, so without this a visitor can get
# a new page with an old script. A new hash is a new URL.
digest = hashlib.sha256((SITE / "site.min.js").read_bytes()).hexdigest()[:10]
pages = ([SITE / "index.html", SITE / "404.html", SITE / "guides" / "index.html"]
         + [SITE / p / "index.html" for p in PAGES]
         + [SITE / "guides" / s / "index.html" for s in GUIDES])
for page in pages:
    text = page.read_text()
    for name, css in styles.items():
        tag = f'<style data-css="{name}">{css}</style>'
        text = re.sub(rf'<link rel="stylesheet" href="(?:/|(?:\.\./)*){name}\.css(?:\?v=[0-9a-f]+)?">', lambda m: tag, text)
        text = re.sub(rf'<style data-css="{name}">.*?</style>', lambda m: tag, text, flags=re.S)
    text = re.sub(r'site(?:\.min)?\.js(\?v=[0-9a-f]+)?"', f'site.min.js?v={digest}"', text)
    page.write_text(text)
print(f"inlined style.css, home.css; site.min.js?v={digest}")
