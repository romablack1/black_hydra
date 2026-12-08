# Известные ограничения и следующий этап

1. Unified Portal fallback (RemoteDesktop + ScreenCast с общей session handle) отсутствует. Сейчас KDE путь использует KWin native capture + отдельную RemoteDesktop/EIS session; generic ScreenCast fallback из Part 1 остаётся собственным `getDisplayMedia()` Portal-путём.
2. KDE persistent authorization требует, чтобы backend распознавал точный app ID и его `.desktop` entry. `kde-authorized` — специфичная возможность KDE, не общий API всех DE.
3. `persist_mode=2` — запрос на постоянное разрешение, но окончательное решение остаётся у Portal/backend и пользователя. Restore token одноразовый; после успешного Start его нужно заменить новым токеном из ответа Start.
4. Если PIN vault закрыт, Part 2 не запрашивает persistent RemoteDesktop session: сначала требуется разблокировать vault, иначе новый одноразовый token нельзя безопасно сохранить.
5. Touch требует EIS virtual device с regions; абсолютная мышь требует matching absolute region/device. Не все compositor/seat публикуют все capability.
6. После установления EIS ввод отправляется только через libei. Portal Notify* не вызывается; при отсутствии capability действие возвращает отказ.
7. Первая native build/debug/release и runtime проверка должны быть выполнены в настоящей KDE Wayland сессии пользователя. Скрипт отдельно проверяет object-файлы, чтобы не выдать стандартную Flutter сборку за сборку native backend.
