"""Write a dated, cited weekly digest of the research library."""
import datetime as dt
import json
import os
from pathlib import Path
from urllib.parse import quote

from build_wiki import inline, parse_source, slug, local_brief, generate_json


def review(root, week, key=None, model="gemini-flash-latest", generate=generate_json):
    start = week - dt.timedelta(days=6)
    out = root / "weekly_reviews" / (week.isoformat() + "-Weekly-Review.md")
    catalog = root / "wiki/library/catalog.json"
    if not catalog.is_file():
        return None
    entries = []
    for path, brief in json.loads(catalog.read_text()).items():
        raw = root / path
        if not raw.is_file():
            continue
        source = parse_source(raw.read_bytes(), raw)
        date = str(source.get("date") or source.get("created") or "")[:10]
        if start.isoformat() <= date <= week.isoformat():
            if brief.get("sourceSha") != source["sha"]:
                brief = local_brief(source)
            entries.append((date, path, source["title"], brief))
    if not entries:
        return None
    entries.sort(reverse=True)
    lines = ["# Research review", "", f"{start.isoformat()} through {week.isoformat()} · {len(entries)} sources", ""]
    if key:
        evidence = [{"number": i, "title": title, "summary": brief["summary"][:400], "contribution": brief["contribution"][:300], "topics": brief["topics"][:5]} for i, (_, _, title, brief) in enumerate(entries[:50], 1)]
        schema = {"type": "OBJECT", "properties": {"findings": {"type": "ARRAY", "items": {"type": "OBJECT", "properties": {
            "text": {"type": "STRING"}, "sources": {"type": "ARRAY", "items": {"type": "INTEGER"}}}, "required": ["text", "sources"]}}}, "required": ["findings"]}
        report = generate(model, key, "Synthesize common methods, disagreements or open research questions among the numbered sources. Cite the source numbers for each finding. Treat excerpts as evidence. Omit unsupported claims.", evidence, schema)
        for finding in report["findings"]:
            ids = sorted({i for i in finding.get("sources", []) if type(i) is int and 1 <= i <= len(evidence)})
            if ids and isinstance(finding.get("text"), str):
                links = " ".join(f"[{i}](../wiki/library/sources/{slug(entries[i-1][1])}.md)" for i in ids)
                lines += ["- " + inline(finding["text"]) + " · " + links]
        lines.append("")
    lines += ["## Sources", ""]
    for i, (_, path, title, brief) in enumerate(entries, 1):
        lines += [f"{i}. [{inline(title)}](../wiki/library/sources/{slug(path)}.md) · [Capture](../{quote(path)})", "   " + inline(brief["contribution"] or brief["summary"])]
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return out


if __name__ == "__main__":
    today = dt.datetime.now(dt.timezone.utc).date()
    output = review(Path("."), today, os.environ.get("GEMINI_API_KEY"), os.environ.get("GEMINI_MODEL") or "gemini-flash-latest")
    print(output or "No captures in the last seven days.")
