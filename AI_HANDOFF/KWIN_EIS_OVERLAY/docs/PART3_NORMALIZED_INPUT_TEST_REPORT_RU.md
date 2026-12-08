# Part 3 — normalized EIS input (08.12.2026)

## Что изменено

- Введён отдельный API `moveAbsoluteNormalized()` с координатами 0..1 000 000; существующий `moveAbsolute()` оставлен legacy-путём для прежних клиентов.
- HOST передаёт `normalizedX`/`normalizedY` для абсолютного движения и клика.
- EIS преобразует normalized coordinate в logical desktop coordinate единственной подходящей region с учётом origin `ei_region_get_x/y()` и проверяет точку через `ei_region_contains()`.
- Если абсолютный pointer/touch видит более одной подходящей region, native path отказывает вместо выбора дисплея наугад.
- Touch использует тот же desktop-wide logical coordinate contract.
- Обновлён Part 2 patcher: повторное применение Part 2 сохраняет более позднюю Phase 3 версию plugin и HostServer.

## Выполненные проверки

| Проверка | Результат |
|---|---|
| `test_native_uses_normalized_coordinates_and_fails_closed` | PASS |
| `test_touch_requires_unique_region_and_uses_desktop_wide_coords` | PASS |
| `test_ui_sends_normalized_fields_for_both_direct_move_and_click` | PASS |
| `test_dart_api_distinguishes_new_and_legacy_coordinate_units` | PASS |
| `test_patcher_is_idempotent_and_creates_backup` | PASS |
| `test_part2_native_contract.py` после Phase 3 | PASS |
| `test_part2_patcher.py` после изменения rerun guards | PASS |

Итого: 5 Phase 3 тестов PASS, Part 2 contract/patcher regression PASS.

## Ограничение

KWin direct screencast в текущей реализации не предоставляет XDG ScreenCast `mapping_id`, который связывает конкретный video stream с конкретной EIS region. Поэтому эта версия намеренно поддерживает normalized absolute/touch только при одной подходящей region. Multi-monitor path не объявляется готовым. Полный native C++ compile/link и runtime EIS ещё требуется выполнить на CachyOS.
