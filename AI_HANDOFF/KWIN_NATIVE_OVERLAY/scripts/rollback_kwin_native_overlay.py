#!/usr/bin/env python3
"""Restore the latest flutter_webrtc files backed up by the KWin overlay patcher."""
from __future__ import annotations

import argparse
import shutil
from pathlib import Path

BACKUP_PREFIX = "_kwin_native_backup_"
ADDED_PLUGIN_FILES = [
    "linux/kwin_screencast_capture.h",
    "linux/kwin_screencast_capture.cc",
    "linux/kwin_frame_converter.h",
    "linux/kwin_frame_converter.cc",
    "linux/protocols/zkde-screencast-unstable-v1.xml",
]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, default=Path.cwd())
    parser.add_argument("--backup", type=Path, default=None,
                        help="точная папка _kwin_native_backup_*. По умолчанию последняя")
    args = parser.parse_args()

    project = args.project.expanduser().resolve()
    plugin = project / "third_party/flutter_webrtc_local"
    if args.backup:
        backup = args.backup.expanduser().resolve()
    else:
        backups = sorted(
            (p for p in project.glob(f"{BACKUP_PREFIX}*") if p.is_dir()),
            key=lambda p: p.name,
        )
        if not backups:
            raise SystemExit(f"Не найдена резервная копия {BACKUP_PREFIX}* в {project}")
        backup = backups[-1]

    if not backup.is_dir() or not backup.name.startswith(BACKUP_PREFIX):
        raise SystemExit(f"Некорректная папка резервной копии: {backup}")

    files = [p for p in backup.rglob("*") if p.is_file()]
    if not files:
        raise SystemExit(f"Резервная копия пуста: {backup}")
    expected = {
        "third_party/flutter_webrtc_local/linux/CMakeLists.txt",
        "third_party/flutter_webrtc_local/common/cpp/include/flutter_webrtc_base.h",
        "third_party/flutter_webrtc_local/common/cpp/include/flutter_screen_capture.h",
        "third_party/flutter_webrtc_local/common/cpp/src/flutter_screen_capture.cc",
        "third_party/flutter_webrtc_local/common/cpp/src/flutter_media_stream.cc",
        "third_party/flutter_webrtc_local/common/cpp/include/flutter_webrtc.h",
        "third_party/flutter_webrtc_local/common/cpp/src/flutter_webrtc.cc",
    }
    present = {str(p.relative_to(backup)) for p in files}
    missing = expected - present
    if missing:
        raise SystemExit("В копии отсутствуют обязательные файлы: " + ", ".join(sorted(missing)))

    for source in files:
        relative = source.relative_to(backup)
        target = project / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)
        print(f"RESTORED {relative}")

    for relative in ADDED_PLUGIN_FILES:
        target = plugin / relative
        if target.is_file():
            target.unlink()
            print(f"REMOVED {target.relative_to(plugin)}")

    protocols = plugin / "linux/protocols"
    if protocols.is_dir() and not any(protocols.iterdir()):
        protocols.rmdir()

    print(f"ROLLBACK_OK backup={backup}")
    print("Примечание: pubspec.yaml dependency_overrides намеренно оставлен; локальный плагин 1.7.0 остаётся подключён.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
