#!/usr/bin/env bash

set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

echo "=========================================="
echo " BLACK HYDRA — FULL COVERAGE ROADMAP"
echo "=========================================="
echo

if [[ ! -f scripts/test-full.sh ]]; then
    echo "ОШИБКА: scripts/test-full.sh не найден"
    exit 1
fi

echo "[1/2] Полная регрессия, анализатор и coverage..."
echo

bash scripts/test-full.sh
TEST_RC=$?

echo
echo "[2/2] Анализ непокрытых строк..."
echo

python3 - <<'PY'
from pathlib import Path

path = Path("coverage/lcov.info")

if not path.is_file():
    print("ОШИБКА: coverage/lcov.info не найден")
    raise SystemExit(2)

files = {}
current = None

for record in path.read_text(encoding="utf-8").splitlines():
    if record.startswith("SF:"):
        current = record[3:]
        files.setdefault(current, {})
    elif current and record.startswith("DA:"):
        fields = record[3:].split(",")
        if len(fields) < 2:
            continue

        try:
            line_number = int(fields[0])
            hits = int(fields[1])
        except ValueError:
            continue

        files[current][line_number] = (
            files[current].get(line_number, 0) + hits
        )

total = sum(len(lines) for lines in files.values())
covered = sum(
    sum(1 for hits in lines.values() if hits > 0)
    for lines in files.values()
)

print("========== ОБЩЕЕ ПОКРЫТИЕ ==========")

if total:
    print(f"Покрыто:      {covered}/{total}")
    print(f"Не покрыто:   {total - covered}")
    print(f"Покрытие:     {covered / total * 100:.2f}%")
else:
    print("В LCOV не найдено исполняемых строк")

print()
print("========== ФАЙЛЫ С ПРОБЕЛАМИ ==========")

def make_ranges(numbers):
    if not numbers:
        return "-"

    result = []
    start = previous = numbers[0]

    for number in numbers[1:]:
        if number == previous + 1:
            previous = number
            continue

        result.append(
            str(start) if start == previous
            else f"{start}-{previous}"
        )

        start = previous = number

    result.append(
        str(start) if start == previous
        else f"{start}-{previous}"
    )

    return ", ".join(result)

report = []

for filename, lines in files.items():
    count = len(lines)
    if not count:
        continue

    hit = sum(1 for value in lines.values() if value > 0)
    missed = sorted(
        number for number, value in lines.items() if value == 0
    )

    if missed:
        percent = hit / count * 100
        report.append((percent, -len(missed), filename, hit, count, missed))

report.sort()

if not report:
    print("Все строки из LCOV покрыты!")
else:
    for percent, _, filename, hit, count, missed in report:
        print()
        print(f"{filename}")
        print(f"  Покрытие: {hit}/{count} ({percent:.2f}%)")
        print(f"  Пропущено строк: {len(missed)}")
        print(f"  Номера: {make_ranges(missed)}")

print()
print("========== ФАЙЛЫ БЕЗ ПРОБЕЛОВ ==========")

for filename, lines in sorted(files.items()):
    if lines and all(value > 0 for value in lines.values()):
        print(filename)

PY

AUDIT_RC=$?

echo
echo "========== ИТОГ =========="

if (( TEST_RC == 0 && AUDIT_RC == 0 )); then
    echo "Полная регрессия прошла. Отчёт покрытия построен."
else
    echo "Регрессия или аудит завершились с ошибкой."
    echo "Код регрессии: $TEST_RC"
    echo "Код аудита: $AUDIT_RC"
fi

if (( TEST_RC != 0 )); then
    exit "$TEST_RC"
fi

exit "$AUDIT_RC"
