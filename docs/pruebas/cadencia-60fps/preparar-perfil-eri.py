#!/usr/bin/env python3
"""Crea un perfil temporal de ERI con los dos clips en Descargas."""
import hashlib
import json
import shutil
import tempfile
from datetime import datetime, timezone
from pathlib import Path

fixtures = Path(__file__).resolve().parent
profile = Path(tempfile.mkdtemp(prefix="eri-cadencia-perfil."))
for name in ("config", "data", "cache", "state", "documents"):
    (profile / name).mkdir()
(profile / "config/user-dirs.dirs").write_text(
    f'XDG_DOCUMENTS_DIR="{profile}/documents"\n', encoding="utf-8"
)

for rate in (24, 60):
    title = f"Cadence test {rate} fps"
    identifier = hashlib.sha256(title.encode()).hexdigest()
    download = profile / "documents/jiruhub/episode-downloads" / identifier
    media = download / "media"
    media.mkdir(parents=True)
    source = fixtures / f"cadence-{rate}.mp4"
    shutil.copyfile(source, media / "episode.mp4")
    size = source.stat().st_size
    digest = hashlib.sha256(source.read_bytes()).hexdigest()
    record = {
        "version": 1,
        "id": identifier,
        "title": title,
        "group": "Video de prueba",
        "episode": "1",
        "state": "completed",
        "received": size,
        "total": size,
        "entry": "episode.mp4",
        "position": 0,
        "created": datetime.now(timezone.utc).isoformat(),
        "files": {"episode.mp4": {"size": size, "digest": digest}},
        "subtitles": {},
    }
    (download / "record.json").write_text(json.dumps(record), encoding="utf-8")

print(profile)
