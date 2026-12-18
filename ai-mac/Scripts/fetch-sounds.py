#!/usr/bin/env python3
"""Fetch short CC0 (fallback CC BY) SFX from Openverse and convert to <=150 KB .caf files."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOUNDS_DIR = ROOT / "Sources" / "AILinkMacApp" / "Sounds"
CREDITS_PATH = SOUNDS_DIR / "CREDITS.md"
USER_AGENT = "ai-link-mac-sfx/1.0"
MAX_BYTES = 150 * 1024
MAX_DURATION_SEC = 1.5

SPECS = [
    ("click", ["ui click", "button click", "click"]),
    ("hop", ["bubble pop", "pop", "hop"]),
    ("footstep", ["footstep", "step"]),
    ("door", ["door open", "door latch", "door"]),
    ("typing", ["keyboard", "typing"]),
    ("coin", ["coin", "success chime", "chime"]),
    ("done", ["ding", "bell ding"]),
    ("error", ["error", "wrong buzzer", "buzzer", "buzz"]),
    ("mascot", ["cute beep", "robot beep", "beep"]),
    ("whoosh", ["whoosh", "swoosh"]),
]


def openverse_search(term: str, license_name: str, use_category: bool) -> list[dict]:
    params = {
        "q": term,
        "license": license_name,
        "page_size": "10",
    }
    if use_category:
        params["category"] = "sound_effect"
    url = "https://api.openverse.org/v1/audio/?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=20) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    return data.get("results", [])


def pick_candidates(term_list: list[str]) -> list[dict]:
    # Prefer CC0 (with category=sound_effect first, then without category if Openverse has untagged freesound items),
    # and only fall back to CC BY if no CC0 result exists.
    for license_name in ("cc0", "by"):
        found: list[dict] = []
        for use_cat in (True, False):
            for term in term_list:
                try:
                    results = openverse_search(term, license_name, use_cat)
                except Exception as exc:
                    print(f"warn: search failed ({term}, {license_name}, cat={use_cat}): {exc}", file=sys.stderr)
                    continue
                short = [
                    r for r in results
                    if r.get("url") and (r.get("duration") is None or 50 <= r["duration"] <= 3000)
                ]
                # Prefer clips that have explicit duration < 3000 ms, shorter first
                short.sort(key=lambda r: (r.get("duration") is None, r.get("duration") or 9999))
                found.extend(short)
            if found:
                return found
    return []


def download_file(url: str, dest: Path) -> None:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=30) as resp:
        dest.write_bytes(resp.read())


def is_real_audio(path: Path) -> bool:
    res = subprocess.run(["afinfo", str(path)], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return res.returncode == 0


def convert_to_caf(src: Path, out_caf: Path, tmp_dir: Path) -> None:
    ffmpeg = shutil.which("ffmpeg")
    # First try direct conversion if duration <= 1.5s, else trim with ffmpeg
    if ffmpeg:
        wav_tmp = tmp_dir / f"{out_caf.stem}_trim.wav"
        subprocess.run(
            [ffmpeg, "-y", "-i", str(src), "-t", str(MAX_DURATION_SEC), "-ac", "1", "-ar", "44100", str(wav_tmp)],
            check=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        subprocess.run(
            ["afconvert", "-f", "caff", "-d", "LEI16", str(wav_tmp), str(out_caf)],
            check=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        if out_caf.stat().st_size > MAX_BYTES:
            # Downsample to 22050 Hz mono so 1.5 s LEI16 is ~66 KB
            wav_low = tmp_dir / f"{out_caf.stem}_low.wav"
            subprocess.run(
                [ffmpeg, "-y", "-i", str(src), "-t", str(MAX_DURATION_SEC), "-ac", "1", "-ar", "22050", str(wav_low)],
                check=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            subprocess.run(
                ["afconvert", "-f", "caff", "-d", "LEI16", str(wav_low), str(out_caf)],
                check=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
    else:
        subprocess.run(
            ["afconvert", "-f", "caff", "-d", "LEI16", str(src), str(out_caf)],
            check=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )

    if not is_real_audio(out_caf):
        raise RuntimeError(f"Converted CAF failed afinfo: {out_caf}")
    if out_caf.stat().st_size > MAX_BYTES:
        raise RuntimeError(f"CAF exceeds {MAX_BYTES} bytes: {out_caf.stat().st_size}")


def main() -> int:
    SOUNDS_DIR.mkdir(parents=True, exist_ok=True)
    credits_rows: list[str] = []

    with tempfile.TemporaryDirectory(prefix="ai-link-sfx-") as tmp:
        tmp_dir = Path(tmp)
        for name, terms in SPECS:
            candidates = pick_candidates(terms)
            chosen = None
            out_caf = SOUNDS_DIR / f"{name}.caf"
            for idx, item in enumerate(candidates):
                ext = Path(urllib.parse.urlparse(item["url"]).path).suffix or ".audio"
                raw_path = tmp_dir / f"{name}_{idx}{ext}"
                try:
                    download_file(item["url"], raw_path)
                    if not is_real_audio(raw_path):
                        continue
                    caf_tmp = tmp_dir / f"{name}.caf"
                    convert_to_caf(raw_path, caf_tmp, tmp_dir)
                    shutil.copy2(caf_tmp, out_caf)
                    chosen = item
                    break
                except Exception as exc:
                    print(f"warn: candidate {idx} for {name} failed: {exc}", file=sys.stderr)
                    continue

            if not chosen:
                print(f"ERROR: no valid sound found for {name}", file=sys.stderr)
                return 1

            title = (chosen.get("title") or name).replace("|", "/").strip()
            creator = (chosen.get("creator") or "Unknown").replace("|", "/").strip()
            lic_code = (chosen.get("license") or "cc0").upper()
            lic_ver = chosen.get("license_version") or ""
            lic_str = f"CC {lic_code} {lic_ver}".strip() if lic_code == "BY" else f"{lic_code} {lic_ver}".strip()
            ov_url = f"https://openverse.org/audio/{chosen['id']}"
            src_url = chosen.get("foreign_landing_url") or chosen.get("url") or ""
            size_kb = out_caf.stat().st_size / 1024.0
            print(f"OK {name}.caf ({size_kb:.1f} KB) <- {title} [{lic_str}]")
            credits_rows.append(
                f"| `{name}.caf` | {title} | {creator} | {lic_str} | {ov_url} | {src_url} |"
            )

    credits_md = "\n".join([
        "# Sound Effects Credits",
        "",
        "Fetched via the public Openverse Audio API (`User-Agent: ai-link-mac-sfx/1.0`) by `Scripts/fetch-sounds.py`.",
        "",
        "| File | Title | Creator | License | Openverse URL | Source URL |",
        "| --- | --- | --- | --- | --- | --- |",
        *credits_rows,
        "",
    ])
    CREDITS_PATH.write_text(credits_md, encoding="utf-8")
    print(f"Wrote {CREDITS_PATH}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
