#!/usr/bin/env python3
"""Package the offline TTS models (Kokoro, KittenTTS) for the LingoX app.

Downloads the sherpa-onnx TTS archives into the cache dir (only when missing),
reads the files the app needs straight out of the tarballs (including the
espeak-ng-data/ phonemizer directory), and writes three reproducible zips plus
the manifest the app uses to list voices and find each package.

Inputs:
- --cache-dir (default build/tts-cache, relative to the repo root). Missing
  files are downloaded from
  https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/
  (kokoro-int8-multi-lang-v1_0.tar.bz2, kokoro-multi-lang-v1_0.tar.bz2,
  kitten-nano-en-v0_8-int8.tar.bz2, lexicon-en-us.txt).
- Tarball members are streamed to a temporary staging folder inside the cache
  dir, one archive at a time, so the 310 MB fp32 model is never held twice.

Outputs:
- --out-dir (default dist/tts-models, relative to the repo root):
  kokoro-v1_0-int8-r2.zip, kokoro-v1_0-fp32-r2.zip, kitten-nano-v0_8-int8-r2.zip.
  Files sit at the zip root alongside espeak-ng-data/, entries are sorted,
  timestamps are fixed to 2026-01-01 00:00:00, and compression is ZIP_DEFLATED
  at level 6.
- assets/tts/tts_models.json (UTF-8, LF, indent 1, ensure_ascii=False) with
  bytes, sha256 and installedBytes filled in for every package.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import sys
import tarfile
import tempfile
import urllib.request
import zipfile
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MANIFEST_OUT = ROOT / "assets" / "tts" / "tts_models.json"

RELEASE_BASE = "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/"
MANIFEST_BASE_URL = "https://pb.mushishixian.space/lingox/tts/"
MANIFEST_VERSION = 1

KOKORO_INT8_ARCHIVE = "kokoro-int8-multi-lang-v1_0.tar.bz2"
KOKORO_FP32_ARCHIVE = "kokoro-multi-lang-v1_0.tar.bz2"
KITTEN_ARCHIVE = "kitten-nano-en-v0_8-int8.tar.bz2"
LEXICON_FILE = "lexicon-en-us.txt"
DOWNLOADS = [KOKORO_INT8_ARCHIVE, KOKORO_FP32_ARCHIVE, KITTEN_ARCHIVE, LEXICON_FILE]

KOKORO_INT8_ZIP = "kokoro-v1_0-int8-r2.zip"
KOKORO_FP32_ZIP = "kokoro-v1_0-fp32-r2.zip"
KITTEN_ZIP = "kitten-nano-v0_8-int8-r2.zip"

ZIP_DATE_TIME = (2026, 1, 1, 0, 0, 0)
ZIP_COMPRESS_LEVEL = 6
CHUNK = 1024 * 1024

# Kokoro speaker sids come from the model metadata (exact values).
KOKORO_SIDS = {
    "af_heart": 3, "af_bella": 2, "af_nicole": 6, "af_sarah": 9,
    "af_sky": 10, "af_nova": 7, "af_aoede": 1, "af_kore": 5,
    "am_michael": 16, "am_adam": 11, "am_eric": 13, "am_liam": 15,
    "am_fenrir": 14, "am_puck": 18, "am_onyx": 17,
    "bf_emma": 21, "bf_isabella": 22, "bf_alice": 20, "bf_lily": 23,
    "bm_george": 26, "bm_fable": 25, "bm_lewis": 27, "bm_daniel": 24,
}
KOKORO_VOICE_ORDER = [
    "af_heart", "af_bella", "af_nicole", "af_sarah", "af_sky", "af_nova",
    "af_aoede", "af_kore",
    "am_michael", "am_adam", "am_eric", "am_liam", "am_fenrir", "am_puck",
    "am_onyx",
    "bf_emma", "bf_isabella", "bf_alice", "bf_lily",
    "bm_george", "bm_fable", "bm_lewis", "bm_daniel",
]
# Prefix -> (accent, label suffix). af_/am_ are US English, bf_/bm_ are GB.
KOKORO_PREFIX_LABELS = {
    "af": ("en-US", "美音女声"),
    "am": ("en-US", "美音男声"),
    "bf": ("en-GB", "英音女声"),
    "bm": ("en-GB", "英音男声"),
}

KITTEN_VOICES = [
    {"id": "expr-voice-2-f", "sid": 1, "labelZh": "女声 1", "accent": "en-US"},
    {"id": "expr-voice-3-f", "sid": 3, "labelZh": "女声 2", "accent": "en-US"},
    {"id": "expr-voice-4-f", "sid": 5, "labelZh": "女声 3", "accent": "en-US"},
    {"id": "expr-voice-5-f", "sid": 7, "labelZh": "女声 4", "accent": "en-US"},
    {"id": "expr-voice-2-m", "sid": 0, "labelZh": "男声 1", "accent": "en-US"},
    {"id": "expr-voice-3-m", "sid": 2, "labelZh": "男声 2", "accent": "en-US"},
    {"id": "expr-voice-4-m", "sid": 4, "labelZh": "男声 3", "accent": "en-US"},
    {"id": "expr-voice-5-m", "sid": 6, "labelZh": "男声 4", "accent": "en-US"},
]


@dataclass(frozen=True)
class ZipSpec:
    """One output zip.

    members: (name inside the archive's top folder, arcname in the zip).
    dirs: (directory inside the archive's top folder, prefix in the zip).
    cache_files: (file in the cache dir, arcname in the zip).
    """

    name: str
    archive: str
    members: tuple[tuple[str, str], ...]
    dirs: tuple[tuple[str, str], ...] = ()
    cache_files: tuple[tuple[str, str], ...] = ()

    @property
    def folder(self) -> str:
        return self.archive[: -len(".tar.bz2")]


ZIP_SPECS = [
    ZipSpec(
        name=KOKORO_INT8_ZIP,
        archive=KOKORO_INT8_ARCHIVE,
        members=(
            ("model.int8.onnx", "model.onnx"),
            ("voices.bin", "voices.bin"),
            ("tokens.txt", "tokens.txt"),
            ("lexicon-us-en.txt", "lexicon-us.txt"),
            ("lexicon-gb-en.txt", "lexicon-gb.txt"),
            ("LICENSE", "LICENSE"),
        ),
        dirs=(("espeak-ng-data", "espeak-ng-data"),),
    ),
    ZipSpec(
        name=KOKORO_FP32_ZIP,
        archive=KOKORO_FP32_ARCHIVE,
        members=(
            ("model.onnx", "model.onnx"),
            ("voices.bin", "voices.bin"),
            ("tokens.txt", "tokens.txt"),
            ("lexicon-us-en.txt", "lexicon-us.txt"),
            ("lexicon-gb-en.txt", "lexicon-gb.txt"),
            ("LICENSE", "LICENSE"),
        ),
        dirs=(("espeak-ng-data", "espeak-ng-data"),),
    ),
    ZipSpec(
        name=KITTEN_ZIP,
        archive=KITTEN_ARCHIVE,
        members=(
            ("model.int8.onnx", "model.onnx"),
            ("voices.bin", "voices.bin"),
            ("tokens.txt", "tokens.txt"),
            ("LICENSE", "LICENSE"),
        ),
        dirs=(("espeak-ng-data", "espeak-ng-data"),),
        cache_files=((LEXICON_FILE, "lexicon-us.txt"),),
    ),
]


def ensure_download(name: str, cache_dir: Path) -> Path:
    """Download a release asset into the cache unless it is already there."""
    target = cache_dir / name
    if target.exists():
        print(f"cached:      {name}")
        return target
    url = RELEASE_BASE + name
    print(f"downloading: {url}")
    part = cache_dir / (name + ".part")
    request = urllib.request.Request(url, headers={"User-Agent": "lingox-tts-packager"})
    with urllib.request.urlopen(request, timeout=60) as response, part.open("wb") as out:
        shutil.copyfileobj(response, out, CHUNK)
    part.replace(target)
    return target


def stage_files(spec: ZipSpec, cache_dir: Path, stage: Path) -> list[tuple[str, Path]]:
    """Copy the zip's files out of its tarball (and cache) into the staging dir."""
    wanted = {f"{spec.folder}/{member}": arc for member, arc in spec.members}
    dir_prefixes = [(f"{spec.folder}/{src_dir}/", dst_dir) for src_dir, dst_dir in spec.dirs]
    dir_matched = {src_dir: False for src_dir, _ in spec.dirs}
    staged: list[tuple[str, Path]] = []
    with tarfile.open(cache_dir / spec.archive, "r:bz2") as tar:
        for info in tar:
            if not info.isfile():
                continue
            arc = wanted.pop(info.name, None)
            if arc is None:
                for idx, (prefix, dst_dir) in enumerate(dir_prefixes):
                    if info.name.startswith(prefix):
                        rel = info.name[len(prefix) :].lstrip("/")
                        if rel:
                            arc = f"{dst_dir}/{rel}"
                            dir_matched[spec.dirs[idx][0]] = True
                        break
            if arc is None:
                continue
            dest = stage / arc
            dest.parent.mkdir(parents=True, exist_ok=True)
            with tar.extractfile(info) as src, dest.open("wb") as dst:
                shutil.copyfileobj(src, dst, CHUNK)
            staged.append((arc.replace("\\", "/"), dest))
    if wanted:
        missing = ", ".join(sorted(wanted))
        raise SystemExit(f"{spec.archive} is missing: {missing}")
    missing_dirs = [d for d, ok in dir_matched.items() if not ok]
    if missing_dirs:
        raise SystemExit(f"{spec.archive} is missing directory: {', '.join(sorted(missing_dirs))}")
    for cache_name, arc in spec.cache_files:
        dest = stage / arc
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(cache_dir / cache_name, dest)
        staged.append((arc.replace("\\", "/"), dest))
    return staged


def write_zip(zip_path: Path, files: list[tuple[str, Path]]) -> None:
    """Write a reproducible zip: sorted entries, fixed timestamps, deflate level 6."""
    part = zip_path.with_name(zip_path.name + ".part")
    with zipfile.ZipFile(part, "w", zipfile.ZIP_DEFLATED) as zf:
        for arc, src in sorted(files):
            info = zipfile.ZipInfo(arc, date_time=ZIP_DATE_TIME)
            info.compress_type = zipfile.ZIP_DEFLATED
            # ZipFile.open() given a ZipInfo does not pick up the constructor's
            # compresslevel, so it is set here explicitly.
            info._compresslevel = ZIP_COMPRESS_LEVEL
            info.external_attr = 0o644 << 16
            with src.open("rb") as fh, zf.open(info, "w") as dst:
                shutil.copyfileobj(fh, dst, CHUNK)
    part.replace(zip_path)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(CHUNK), b""):
            digest.update(chunk)
    return digest.hexdigest()


def kokoro_voices() -> list[dict]:
    voices = []
    for voice_id in KOKORO_VOICE_ORDER:
        prefix, name = voice_id.split("_", 1)
        accent, suffix = KOKORO_PREFIX_LABELS[prefix]
        voices.append({
            "id": voice_id,
            "sid": KOKORO_SIDS[voice_id],
            "labelZh": f"{name.capitalize()} · {suffix}",
            "accent": accent,
        })
    return voices


def package_entry(zip_name: str, info: dict) -> dict:
    return {
        "file": zip_name,
        "bytes": info["bytes"],
        "sha256": info["sha256"],
        "installedBytes": info["installedBytes"],
    }


def build_manifest(zips: dict[str, dict]) -> dict:
    return {
        "version": MANIFEST_VERSION,
        "baseUrl": MANIFEST_BASE_URL,
        "models": [
            {
                "id": "kokoro",
                "kind": "kokoro",
                "name": "Kokoro",
                "descriptionZh": "音质最好，美音和英音多种声音；生成稍慢",
                "license": "Apache-2.0",
                "sampleRate": 24000,
                "lexicons": {"en-US": "lexicon-us.txt", "en-GB": "lexicon-gb.txt"},
                "defaultVoice": "af_heart",
                "voices": kokoro_voices(),
                "packages": {
                    "android": package_entry(KOKORO_INT8_ZIP, zips[KOKORO_INT8_ZIP]),
                    "windows": package_entry(KOKORO_FP32_ZIP, zips[KOKORO_FP32_ZIP]),
                },
            },
            {
                "id": "kitten",
                "kind": "kitten",
                "name": "KittenTTS",
                "descriptionZh": "体积小、速度快，美音 8 种声音",
                "license": "Apache-2.0",
                "sampleRate": 24000,
                "lexicons": {"en-US": "lexicon-us.txt"},
                "defaultVoice": "expr-voice-2-f",
                "voices": KITTEN_VOICES,
                "packages": {
                    "android": package_entry(KITTEN_ZIP, zips[KITTEN_ZIP]),
                    "windows": package_entry(KITTEN_ZIP, zips[KITTEN_ZIP]),
                },
            },
        ],
    }


def resolve_root_path(value: str) -> Path:
    path = Path(value)
    return path if path.is_absolute() else ROOT / path


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("--cache-dir", default="build/tts-cache")
    parser.add_argument("--out-dir", default="dist/tts-models")
    args = parser.parse_args()

    cache_dir = resolve_root_path(args.cache_dir)
    out_dir = resolve_root_path(args.out_dir)
    cache_dir.mkdir(parents=True, exist_ok=True)
    out_dir.mkdir(parents=True, exist_ok=True)

    for name in DOWNLOADS:
        ensure_download(name, cache_dir)

    zips: dict[str, dict] = {}
    for spec in ZIP_SPECS:
        with tempfile.TemporaryDirectory(dir=cache_dir) as tmp:
            files = stage_files(spec, cache_dir, Path(tmp))
            zip_path = out_dir / spec.name
            write_zip(zip_path, files)
            zips[spec.name] = {
                "bytes": zip_path.stat().st_size,
                "sha256": sha256_file(zip_path),
                "installedBytes": sum(p.stat().st_size for _, p in files),
            }
        print(f"built: {zip_path} ({zips[spec.name]['bytes']} bytes)")

    manifest = build_manifest(zips)
    MANIFEST_OUT.parent.mkdir(parents=True, exist_ok=True)
    with MANIFEST_OUT.open("w", encoding="utf-8", newline="\n") as fh:
        fh.write(json.dumps(manifest, indent=1, ensure_ascii=False) + "\n")
    print(f"wrote: {MANIFEST_OUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
