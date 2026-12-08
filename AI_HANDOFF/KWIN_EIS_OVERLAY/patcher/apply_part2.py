#!/usr/bin/env python3
"""Apply BLACK HYDRA Part 2: KDE RemoteDesktop v2 + libei input overlay."""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime
from pathlib import Path

BASE_SHA256 = {
    "lib/services/app_storage.dart": "272e1bc00fcd13f3cc8178d20e525954e74902a60cc305c49c6a01cb34732d36",
    "lib/services/host_server.dart": "333d4e462008ea214048d449c7219f981151ff8b7d0f7c619f80d459034d25e9",
    "lib/screens/home_screen.dart": "00fa5a6c6bef39a96079f2b78072483215f96aee8a97ef48e1ad09c3e8f8cb44",
}

# The user's Phase-2-applied workspace can contain the exact earlier Part-2
# HostServer file (RemoteDesktop dispatch present, but not normalized coords).
# It is not a dirty/unknown local edit: it is a known distributed intermediate
# from BLACK_HYDRA_PART2_REMOTE_INPUT.zip. Upgrade only this exact digest to the
# canonical Part-3 HostServer target; every other unknown digest still fails closed.
KNOWN_PART2_PRENORMALIZED_HOST_SHA256 = "8af104d56c05ca396104837cff544a96d9e3c1c01d1e623c1f80dcf5dc22f6e6"
KNOWN_PHASE3_NORMALIZED_HOST_SHA256 = "e6df39f652c7b66bf9e7dbc776c0276a4af4f6aa09e0580e8c62eef5a06d7188"
# Phase 2's native C++ build-compatibility repair changes only the public libei
# header spelling. Preserve that exact pre-normalized source until Phase 3
# upgrades its pointer-region mapping; do not mistake it for an unknown edit.
KNOWN_PHASE2_LIBEI_EIS_CPP_SHA256 = "2273999ca3661762703474768cd65fb448cf04ce099a595214064b91e29ead5d"


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def replace_once(text: str, old: str, new: str, label: str) -> str:
    if new in text:
        return text
    count = text.count(old)
    if count == 0:
        raise RuntimeError(f"Не найден anchor для {label}; исходник отличается от flutter_webrtc 1.7.0.")
    if count != 1:
        raise RuntimeError(f"Anchor для {label} найден {count} раз; отказ от неоднозначного патча.")
    return text.replace(old, new, 1)


def merge_host_server(current: bytes, base: bytes, target: bytes, path: Path) -> bytes:
    """Three-way merge Part 2 host changes without discarding local +39 fixes.

    The distributed +39 source has small host_server.dart differences from the
    patcher's pristine fixture (for example first-rendered-frame preview
    handoff). Phase 2 may also have added capture-failure recovery. Replacing
    the whole file by hash is therefore unsafe. Merge only the Part 2 delta
    against its exact fixture base; refuse conflicts before any project write.
    """
    if current == target:
        return target
    git = shutil.which("git")
    if not git:
        raise RuntimeError(
            "Для безопасного объединения host_server.dart требуется git (git merge-file); "
            "исходник не изменён."
        )
    with tempfile.TemporaryDirectory(prefix="bh-part2-host-merge-") as temp_dir:
        temp = Path(temp_dir)
        current_file = temp / "current.dart"
        base_file = temp / "base.dart"
        target_file = temp / "part2.dart"
        current_file.write_bytes(current)
        base_file.write_bytes(base)
        target_file.write_bytes(target)
        result = subprocess.run(
            [
                git, "merge-file", "-p",
                "-L", "PROJECT_CURRENT",
                "-L", "PART2_BASE",
                "-L", "PART2_TARGET",
                str(current_file), str(base_file), str(target_file),
            ],
            capture_output=True,
            check=False,
        )
        if result.returncode != 0:
            detail = result.stderr.decode("utf-8", errors="replace").strip()
            if result.returncode == 1:
                raise RuntimeError(
                    "Конфликт трёхстороннего объединения Part 2 в "
                    f"{path}; исходник не изменён. Нужен ручной merge. "
                    + detail
                )
            raise RuntimeError(
                f"git merge-file завершился с RC={result.returncode} для {path}: {detail}"
            )
        merged = result.stdout
        if any(marker in merged for marker in (b"<<<<<<< PROJECT_CURRENT", b"=======", b">>>>>>> PART2_TARGET")):
            raise RuntimeError(
                f"Обнаружены conflict markers после merge в {path}; исходник не изменён."
            )
        return merged


def prepare_plugin(project: Path, overlay: Path) -> dict[Path, bytes | None]:
    plugin = project / "third_party/flutter_webrtc_local"
    if not (plugin / "pubspec.yaml").is_file():
        raise RuntimeError(f"Локальная копия flutter_webrtc не найдена: {plugin}")
    version = next((line.split(":", 1)[1].strip() for line in (plugin / "pubspec.yaml").read_text().splitlines() if line.startswith("version:")), "")
    if version != "1.7.0":
        raise RuntimeError(f"Требуется flutter_webrtc 1.7.0, найдено {version!r}")

    changes: dict[Path, bytes | None] = {}

    # Copy native client into the plugin's common C++ module.
    for filename in ("kde_remote_desktop_eis.h", "kde_remote_desktop_eis.cc"):
        dest = plugin / "common/cpp" / ("include" if filename.endswith(".h") else "src") / filename
        source = overlay / "native" / filename
        new_bytes = source.read_bytes()
        if dest.exists() and dest.read_bytes() != new_bytes:
            existing_text = dest.read_text(errors="replace") if dest.suffix in {".cc", ".h"} else ""
            if filename == "kde_remote_desktop_eis.cc" and "FindSingleRegionTarget" in existing_text:
                # Preserve the later Part 3 normalized-region implementation on reruns.
                changes[dest] = dest.read_bytes()
                continue
            if filename == "kde_remote_desktop_eis.cc" and sha(dest.read_bytes()) == KNOWN_PHASE2_LIBEI_EIS_CPP_SHA256:
                # Phase 2's C++ build hotfix changes <ei.h> to <libei.h> in this
                # exact file. Preserve it here; Part 3 will upgrade it to the
                # normalized-region target after the other application changes validate.
                changes[dest] = dest.read_bytes()
                print("PART2_PHASE2_LIBEI_HEADER_REPAIR_PRESERVED_OK")
                continue
            raise RuntimeError(f"Файл уже существует и отличается: {dest}")
        changes[dest] = new_bytes

    header = plugin / "common/cpp/include/flutter_webrtc.h"
    htext = header.read_text()
    htext = replace_once(
        htext,
        '#include "flutter_screen_capture.h"',
        '#include "flutter_screen_capture.h"\n#ifdef BLACK_HYDRA_HAVE_KDE_EIS\n#include "kde_remote_desktop_eis.h"\n#endif',
        "conditionally include kde_remote_desktop_eis.h for Linux only",
    )
    htext = replace_once(
        htext,
        '  RTCLoggingSeverity str2LogSeverity(std::string str);\n};',
        '  RTCLoggingSeverity str2LogSeverity(std::string str);\n\n'
        '#ifdef BLACK_HYDRA_HAVE_KDE_EIS\n'
        '  // Separate lifetime from WSS and screen capture: one RemoteDesktop/EIS session.\n'
        '  KdeRemoteDesktopEis kde_remote_desktop_eis_;\n'
        '#endif\n};',
        "FlutterWebRTC EIS owner member",
    )
    changes[header] = htext.encode()

    source = plugin / "common/cpp/src/flutter_webrtc.cc"
    ctext = source.read_text()
    ctext = replace_once(
        ctext,
        '#include "flutter_data_channel.h"',
        '#include "flutter_data_channel.h"\n#include "task_runner.h"',
        "include TaskRunner definition",
    )
    dispatch_anchor = """  EnsureWebRTCInitialized();

  if (method_call.method_name().compare("createPeerConnection") == 0) {"""
    dispatch_insert = r'''  EnsureWebRTCInitialized();

#ifdef BLACK_HYDRA_HAVE_KDE_EIS
  if (method_call.method_name().compare("blackHydraRemoteDesktopStart") == 0) {
    const EncodableMap params = method_call.arguments()
        ? GetValue<EncodableMap>(*method_call.arguments()) : EncodableMap();
    const std::string restore_token = findString(params, "restoreToken");
    auto shared_result = std::shared_ptr<MethodResultProxy>(std::move(result));
    TaskRunner* callback_runner = task_runner_;
    const bool scheduled = kde_remote_desktop_eis_.StartAsync(
        restore_token,
        [callback_runner, shared_result](KdeEisStartResult native_result) {
          EncodableMap payload;
          payload[EncodableValue("ok")] = EncodableValue(native_result.ok);
          payload[EncodableValue("persistent")] = EncodableValue(native_result.persistent);
          payload[EncodableValue("devices")] = EncodableValue(static_cast<int32_t>(native_result.devices));
          payload[EncodableValue("restoreToken")] = EncodableValue(native_result.restore_token);
          payload[EncodableValue("error")] = EncodableValue(native_result.error);
          auto encoded = std::make_shared<EncodableValue>(EncodableValue(payload));
          if (callback_runner) {
            callback_runner->EnqueueTask([shared_result, encoded]() {
              shared_result->Success(*encoded);
            });
          } else {
            shared_result->Success(*encoded);
          }
        });
    if (!scheduled) {
      EncodableMap payload;
      payload[EncodableValue("ok")] = EncodableValue(false);
      payload[EncodableValue("persistent")] = EncodableValue(false);
      payload[EncodableValue("devices")] = EncodableValue(0);
      payload[EncodableValue("restoreToken")] = EncodableValue("");
      payload[EncodableValue("error")] = EncodableValue("RemoteDesktop session is already starting or active");
      shared_result->Success(EncodableValue(payload));
    }
    return;
  } else if (method_call.method_name().compare("blackHydraRemoteDesktopStop") == 0) {
    kde_remote_desktop_eis_.Stop();
    result->Success();
    return;
  } else if (method_call.method_name().compare("blackHydraRemoteDesktopIsActive") == 0) {
    result->Success(EncodableValue(kde_remote_desktop_eis_.active()));
    return;
  } else if (method_call.method_name().compare("blackHydraRemoteDesktopSend") == 0) {
    if (!method_call.arguments()) {
      result->Success(EncodableValue(false));
      return;
    }
    const EncodableMap params = GetValue<EncodableMap>(*method_call.arguments());
    const std::string type = findString(params, "type");
    const int x = toInt(findEncodableValue(params, "x"), 0);
    const int y = toInt(findEncodableValue(params, "y"), 0);
    const int code = toInt(findEncodableValue(params, "code"), 0);
    const int touch_id = toInt(findEncodableValue(params, "touchId"), 0);
    const bool down = findBoolean(params, "down");
    const std::string text = findString(params, "text");
    const bool accepted = kde_remote_desktop_eis_.Send(
        type, x, y, code, down, touch_id, text);
    result->Success(EncodableValue(accepted));
    return;
  }
#endif  // BLACK_HYDRA_HAVE_KDE_EIS

  if (method_call.method_name().compare("createPeerConnection") == 0) {'''
    # The patcher keeps C++ quote escapes literal: convert the raw inserted form to normal C++ quotes.
    dispatch_insert = dispatch_insert.replace(r'\"', '"')
    ctext = replace_once(ctext, dispatch_anchor, dispatch_insert, "RemoteDesktop MethodChannel dispatcher")
    ctext = replace_once(
        ctext,
        'FlutterWebRTC::~FlutterWebRTC() {}',
        'FlutterWebRTC::~FlutterWebRTC() {\n#ifdef BLACK_HYDRA_HAVE_KDE_EIS\n  kde_remote_desktop_eis_.Stop();\n#endif\n}',
        "FlutterWebRTC destructor EIS cleanup",
    )
    changes[source] = ctext.encode()

    cmake = plugin / "linux/CMakeLists.txt"
    mtext = cmake.read_text()
    mtext = replace_once(
        mtext,
        '  "../common/cpp/src/flutter_screen_capture.cc"\n',
        '  "../common/cpp/src/flutter_screen_capture.cc"\n'
        '  "../common/cpp/src/kde_remote_desktop_eis.cc"\n',
        "add EIS source to Linux plugin",
    )
    mtext = replace_once(
        mtext,
        'find_package(PkgConfig)\n',
        'find_package(PkgConfig REQUIRED)\n'
        'pkg_check_modules(LIBEI REQUIRED IMPORTED_TARGET libei-1.0)\n'
        'pkg_check_modules(GIO_UNIX REQUIRED IMPORTED_TARGET gio-unix-2.0)\n',
        "require libei and gio-unix development modules",
    )
    mtext = replace_once(
        mtext,
        'target_link_libraries(${PLUGIN_NAME} PRIVATE PkgConfig::GTK)\n',
        'target_link_libraries(${PLUGIN_NAME} PRIVATE PkgConfig::GTK)\n'
        'target_link_libraries(${PLUGIN_NAME} PRIVATE PkgConfig::LIBEI PkgConfig::GIO_UNIX)\n'
        'target_compile_definitions(${PLUGIN_NAME} PRIVATE BLACK_HYDRA_HAVE_KDE_EIS=1)\n',
        "link libei and GIO Unix FD support",
    )
    changes[cmake] = mtext.encode()

    # New Dart service and test are copied as new files.
    for src_rel, dest_rel in [
        ("native/kde_remote_desktop_input.dart", "lib/services/kde_remote_desktop_input.dart"),
        ("application/test/kde_remote_desktop_storage_test.dart", "test/kde_remote_desktop_storage_test.dart"),
        ("application/test/kde_remote_desktop_input_test.dart", "test/kde_remote_desktop_input_test.dart"),
    ]:
        dest = project / dest_rel
        new_bytes = (overlay / src_rel).read_bytes()
        if dest.exists() and dest.read_bytes() != new_bytes:
            raise RuntimeError(f"Новый файл уже существует и отличается: {dest}")
        changes[dest] = new_bytes

    return changes


def prepare_application(project: Path, overlay: Path) -> dict[Path, bytes | None]:
    changes: dict[Path, bytes | None] = {}
    for rel, expected_base_hash in BASE_SHA256.items():
        dest = project / rel
        target = overlay / "application" / rel
        current_hash = sha(dest.read_bytes())
        target_bytes = target.read_bytes()
        target_hash = sha(target_bytes)
        if current_hash == target_hash:
            changes[dest] = target_bytes
            continue
        if rel == "lib/services/host_server.dart":
            existing_bytes = dest.read_bytes()
            existing_text = existing_bytes.decode("utf-8", errors="replace")
            if current_hash == KNOWN_PART2_PRENORMALIZED_HOST_SHA256:
                if target_hash != KNOWN_PHASE3_NORMALIZED_HOST_SHA256:
                    raise RuntimeError(
                        "Known Part-2 intermediate HostServer was found, but the bundled "
                        "Phase-3 normalized target does not match the reviewed SHA-256; "
                        "source left unchanged."
                    )
                changes[dest] = target_bytes
                print(
                    "PART2_KNOWN_PRENORMALIZED_HOST_UPGRADED_TO_PHASE3_TARGET_OK "
                    f"current={current_hash} target={target_hash}"
                )
                continue
            # Already-normalized HostServer is handled above by exact target hash.
            # Unknown variants must go through the checked three-way merge; never
            # infer a completed patch merely from the presence of two marker strings.
            base_path = overlay / "tests/fixtures/project" / rel
            if not base_path.is_file():
                raise RuntimeError(
                    "Не найдена точная Part 2 base fixture для host_server.dart: "
                    f"{base_path}; исходник не изменён."
                )
            base_bytes = base_path.read_bytes()
            base_hash = sha(base_bytes)
            if base_hash != expected_base_hash:
                raise RuntimeError(
                    "Part 2 base fixture повреждена или не соответствует ожидаемой версии: "
                    f"{base_path}\ncurrent fixture={base_hash}\nexpected={expected_base_hash}"
                )
            merged = merge_host_server(existing_bytes, base_bytes, target_bytes, dest)
            changes[dest] = merged
            if merged != existing_bytes:
                print(
                    "PART2_HOST_SERVER_THREE_WAY_MERGE_OK "
                    f"current={current_hash} result={sha(merged)}"
                )
            else:
                print("PART2_HOST_SERVER_CHANGES_ALREADY_PRESENT")
            continue
        if current_hash != expected_base_hash:
            raise RuntimeError(
                f"Исходник отличается от ожидаемой версии +39: {rel}\n"
                f"current={current_hash}\nexpected base={expected_base_hash}\n"
                "Файл не изменён; автоматическая перезапись запрещена."
            )
        changes[dest] = target_bytes
    return changes


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", required=True, type=Path)
    args = parser.parse_args()
    project = args.project.expanduser().resolve()
    overlay = Path(__file__).resolve().parents[1]
    if not (project / "pubspec.yaml").is_file():
        parser.error(f"Не найден pubspec.yaml в {project}")
    pubspec_text = (project / "pubspec.yaml").read_text()
    if "path: third_party/flutter_webrtc_local" not in pubspec_text:
        raise RuntimeError("Перед Part 2 подключи flutter_webrtc 1.7.0 через dependency_overrides: path: third_party/flutter_webrtc_local")
    package_config = project / ".dart_tool/package_config.json"
    if package_config.exists():
        cfg = json.loads(package_config.read_text())
        pkg = next((p for p in cfg.get("packages", []) if p.get("name") == "flutter_webrtc"), None)
        if pkg and "flutter_webrtc_local" not in pkg.get("rootUri", ""):
            raise RuntimeError("flutter_webrtc уже разрешился не из third_party/flutter_webrtc_local; сначала выполни flutter pub get после локального override.")

    changes = prepare_application(project, overlay)
    changes.update(prepare_plugin(project, overlay))

    # Already applied (all targets exactly match): do not create another backup.
    all_match = all(path.exists() and path.read_bytes() == data for path, data in changes.items() if data is not None)
    if all_match:
        print("BLACK_HYDRA_PART2_ALREADY_APPLIED")
        return 0

    backup_root = project / "AI_HANDOFF/KWIN_EIS_OVERLAY_BACKUP"
    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    backup_dir = backup_root / f"part2_{stamp}"
    backup_dir.mkdir(parents=True, exist_ok=False)
    manifest = []
    for dest, new_bytes in changes.items():
        rel = dest.relative_to(project)
        existed = dest.exists()
        backup_path = backup_dir / rel
        if existed:
            backup_path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(dest, backup_path)
        manifest.append({"path": str(rel), "existed": existed})
    (backup_dir / "manifest.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False))

    try:
        for dest, new_bytes in changes.items():
            if new_bytes is None:
                if dest.exists(): dest.unlink()
                continue
            dest.parent.mkdir(parents=True, exist_ok=True)
            temp = dest.with_name(dest.name + ".part2.tmp")
            temp.write_bytes(new_bytes)
            temp.replace(dest)
    except Exception:
        for entry in manifest:
            dest = project / entry["path"]
            old = backup_dir / entry["path"]
            if entry["existed"] and old.exists():
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(old, dest)
            elif dest.exists():
                dest.unlink()
        raise

    print("BLACK_HYDRA_PART2_APPLIED")
    print(f"Backup: {backup_dir}")
    print(f"Files changed: {len(changes)}")
    print("App sources, FlutterWebRTC Linux plugin, CMake and test were updated.")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(2)
