"""Render REPORT.md to report/REPORT.pdf (Markdown -> HTML -> headless Chrome/Edge print).

Usage: uv run --no-project --with markdown python scripts/build_pdf.py
"""

import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import markdown

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "REPORT.md"
OUT = ROOT / "report" / "REPORT.pdf"

BROWSERS = [
    r"C:\Program Files\Google\Chrome\Application\chrome.exe",
    r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
    "google-chrome",
    "chromium",
    "msedge",
]

CSS = """
@page { size: A4; margin: 12mm 13mm 13mm 13mm;
  @bottom-left { content: "QuickLend security review · Miftahul Arifin"; font: 8pt Arial, sans-serif; color: #777; }
  @bottom-right { content: "Page " counter(page) " of " counter(pages); font: 8pt Arial, sans-serif; color: #777; } }
body { font: 9pt/1.34 "Segoe UI", Arial, sans-serif; color: #1b1b1b; }
h1 { font-size: 19pt; margin: 0 0 4pt; }
h2 { font-size: 12.5pt; border-bottom: 1px solid #ccc; padding-bottom: 2pt; margin: 10pt 0 4pt; }
h3 { font-size: 10.5pt; margin: 9pt 0 3pt; page-break-after: avoid; }
p, li { margin: 2pt 0; }
ul { padding-left: 16pt; margin: 3pt 0; }
table { border-collapse: collapse; width: 100%; margin: 5pt 0; font-size: 8.3pt; page-break-inside: auto; }
th, td { border: 1px solid #d0d0d0; padding: 1.8pt 4pt; vertical-align: top; text-align: left; }
th { background: #f2f2f2; }
tr { page-break-inside: avoid; }
code { font: 7.9pt Consolas, "Courier New", monospace; background: #f4f4f4; padding: 0 2px; }
pre { background: #f7f7f7; border: 1px solid #e2e2e2; padding: 4pt 6pt; font-size: 7.5pt; line-height: 1.22;
      white-space: pre-wrap; margin: 5pt 0; }
pre { page-break-inside: avoid; }
pre:has(code.language-diff) { page-break-inside: auto; }
pre code { background: none; padding: 0; font-size: 7.5pt; }
pre .add { color: #11622a; background: #eaf6ec; display: inline-block; width: 100%; }
pre .del { color: #8a1c1c; background: #fbeaea; display: inline-block; width: 100%; }
hr { border: 0; border-top: 1px solid #ddd; margin: 6pt 0; }
a { color: #1a4f9c; text-decoration: none; }
strong { color: #000; }
"""


def color_diffs(body: str) -> str:
    def repl(m: re.Match) -> str:
        lines = m.group(2).split("\n")
        out = []
        for ln in lines:
            if ln.startswith("+"):
                out.append(f'<span class="add">{ln}</span>')
            elif ln.startswith("-"):
                out.append(f'<span class="del">{ln}</span>')
            else:
                out.append(ln)
        return m.group(1) + "\n".join(out) + m.group(3)

    return re.sub(r'(<pre><code class="language-diff">)(.*?)(</code></pre>)', repl, body, flags=re.S)


def find_browser() -> str:
    for b in BROWSERS:
        if Path(b).exists() or shutil.which(b):
            return b
    sys.exit("No Chrome/Edge/Chromium found")


def main() -> None:
    md = SRC.read_text(encoding="utf-8")
    # Links to files in this repository do not resolve inside a PDF: keep the path as text.
    md = re.sub(r"\[([^\]]+)\]\((?!https?://|#)([^)]+)\)", lambda m: f"{m.group(1)} (`{m.group(2).split('#')[0]}`)" if m.group(1) != m.group(2).split('#')[0] else f"`{m.group(1)}`", md)
    body = markdown.markdown(md, extensions=["tables", "fenced_code", "sane_lists"])
    body = color_diffs(body)
    doc = f"""<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">
<title>QuickLend Security Review</title><style>{CSS}</style></head><body>{body}</body></html>"""

    OUT.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        page = Path(tmp) / "report.html"
        page.write_text(doc, encoding="utf-8")
        subprocess.run(
            [
                find_browser(),
                "--headless=new",
                "--disable-gpu",
                "--no-pdf-header-footer",
                f"--user-data-dir={Path(tmp) / 'profile'}",
                f"--print-to-pdf={OUT}",
                page.as_uri(),
            ],
            check=True,
            capture_output=True,
        )
    print(f"wrote {OUT} ({OUT.stat().st_size / 1024:.0f} KiB)")


if __name__ == "__main__":
    main()
