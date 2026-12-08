#!/usr/bin/env python3
"""Create a line/function/branch coverage report from LCOV without dependencies."""

from __future__ import annotations

import argparse
import json
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any


@dataclass
class FileRecord:
    source: str
    lines: dict[int, int] = field(default_factory=dict)
    functions: dict[str, int] = field(default_factory=dict)
    branches: dict[tuple[str, str, str], int | None] = field(default_factory=dict)


def parse_lcov(path: Path) -> list[FileRecord]:
    records: dict[str, FileRecord] = {}
    current: FileRecord | None = None

    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if raw.startswith("SF:"):
            source = raw[3:].strip()
            current = records.setdefault(source, FileRecord(source=source))
        elif current is None:
            continue
        elif raw.startswith("DA:"):
            fields = raw[3:].split(",")
            if len(fields) >= 2:
                try:
                    line_number = int(fields[0])
                    hits = int(fields[1])
                except ValueError:
                    continue
                current.lines[line_number] = current.lines.get(line_number, 0) + hits
        elif raw.startswith("FN:"):
            fields = raw[3:].split(",", 1)
            if len(fields) == 2:
                try:
                    int(fields[0])
                except ValueError:
                    continue
                current.functions.setdefault(fields[1], 0)
        elif raw.startswith("FNDA:"):
            fields = raw[5:].split(",", 1)
            if len(fields) == 2:
                try:
                    hits = int(fields[0])
                except ValueError:
                    continue
                name = fields[1]
                current.functions[name] = current.functions.get(name, 0) + hits
        elif raw.startswith("BRDA:"):
            fields = raw[5:].split(",")
            if len(fields) >= 4:
                try:
                    hits = None if fields[3] == "-" else int(fields[3])
                except ValueError:
                    continue
                key = (fields[0], fields[1], fields[2])
                old = current.branches.get(key)
                if old is None:
                    current.branches[key] = hits
                elif hits is not None:
                    current.branches[key] = old + hits

    return list(records.values())


def ranges(numbers: list[int]) -> str:
    if not numbers:
        return "—"
    result: list[str] = []
    start = previous = numbers[0]
    for number in numbers[1:]:
        if number == previous + 1:
            previous = number
            continue
        result.append(str(start) if start == previous else f"{start}-{previous}")
        start = previous = number
    result.append(str(start) if start == previous else f"{start}-{previous}")
    return ", ".join(result)


def source_path(source: str, root: Path) -> Path:
    candidate = Path(source)
    if candidate.is_absolute():
        try:
            candidate.resolve().relative_to(root.resolve())
            return candidate
        except ValueError:
            rooted = root / source.lstrip("/")
            return rooted
    return root / candidate


def percent(covered: int, total: int) -> float | None:
    return (covered / total * 100.0) if total else None


def build_report(records: list[FileRecord], root: Path) -> dict[str, Any]:
    rows: list[dict[str, Any]] = []
    all_lines = all_covered = 0
    all_functions = functions_covered = 0
    all_branches = branches_covered = 0
    has_function_records = False
    has_branch_records = False
    source_files = 0
    source_missing = []

    for record in records:
        total = len(record.lines)
        covered = sum(1 for hits in record.lines.values() if hits > 0)
        missing = sorted(line for line, hits in record.lines.items() if hits <= 0)
        all_lines += total
        all_covered += covered

        fn_total = len(record.functions)
        fn_hit = sum(1 for hits in record.functions.values() if hits > 0)
        br_total = len(record.branches)
        br_hit = sum(1 for hits in record.branches.values() if hits is not None and hits > 0)
        if fn_total:
            has_function_records = True
            all_functions += fn_total
            functions_covered += fn_hit
        if br_total:
            has_branch_records = True
            all_branches += br_total
            branches_covered += br_hit

        local_path = source_path(record.source, root)
        exists = local_path.is_file()
        if exists:
            source_files += 1
        else:
            source_missing.append(record.source)

        rows.append(
            {
                "source": record.source,
                "source_exists": exists,
                "line_covered": covered,
                "line_total": total,
                "line_percent": percent(covered, total),
                "missing_count": len(missing),
                "missing_lines": missing,
                "missing_ranges": ranges(missing),
                "function_covered": fn_hit,
                "function_total": fn_total,
                "branch_covered": br_hit,
                "branch_total": br_total,
            }
        )

    rows.sort(
        key=lambda row: (
            row["line_percent"] if row["line_percent"] is not None else 101.0,
            -row["missing_count"],
            row["source"],
        )
    )

    return {
        "line_covered": all_covered,
        "line_total": all_lines,
        "line_missing": all_lines - all_covered,
        "line_percent": percent(all_covered, all_lines),
        "files_in_lcov": len(records),
        "source_files_found": source_files,
        "source_files_missing": source_missing,
        "function_metrics_available": has_function_records,
        "function_covered": functions_covered if has_function_records else None,
        "function_total": all_functions if has_function_records else None,
        "branch_metrics_available": has_branch_records,
        "branch_covered": branches_covered if has_branch_records else None,
        "branch_total": all_branches if has_branch_records else None,
        "files": rows,
    }


def markdown_report(report: dict[str, Any], lcov: Path, root: Path) -> str:
    lines = [
        "# BLACK HYDRA — LCOV audit",
        "",
        f"- LCOV: `{lcov}`",
        f"- Source root: `{root}`",
        f"- Source records: {report['files_in_lcov']}",
        f"- Matching source files: {report['source_files_found']}",
        "",
        "## Overall",
        "",
        f"- **Line coverage:** {report['line_covered']}/{report['line_total']} "
        f"({report['line_percent']:.2f}%)" if report["line_percent"] is not None else "- **Line coverage:** unavailable",
        f"- **Uncovered lines:** {report['line_missing']}",
    ]

    if report["function_metrics_available"]:
        fn_pct = percent(report["function_covered"], report["function_total"])
        lines.append(
            f"- **Function coverage:** {report['function_covered']}/{report['function_total']} "
            f"({fn_pct:.2f}%)"
        )
    else:
        lines.append("- **Function coverage:** unavailable — LCOV has no FN/FNDA records")

    if report["branch_metrics_available"]:
        br_pct = percent(report["branch_covered"], report["branch_total"])
        lines.append(
            f"- **Branch coverage:** {report['branch_covered']}/{report['branch_total']} "
            f"({br_pct:.2f}%)"
        )
    else:
        lines.append("- **Branch coverage:** unavailable — LCOV has no BRDA records")

    lines += [
        "",
        "## Per-file line coverage",
        "",
        "| File | Covered | Total | Coverage | Missing |",
        "|---|---:|---:|---:|---:|",
    ]
    for row in report["files"]:
        pct = "—" if row["line_percent"] is None else f"{row['line_percent']:.2f}%"
        lines.append(
            f"| `{row['source']}` | {row['line_covered']} | {row['line_total']} "
            f"| {pct} | {row['missing_count']} |"
        )

    lines += ["", "## Uncovered executable lines", ""]
    for row in report["files"]:
        if row["missing_count"]:
            lines.append(f"### `{row['source']}` — {row['line_percent']:.2f}%")
            lines.append("")
            lines.append(f"`{row['missing_ranges']}`")
            lines.append("")

    if report["source_files_missing"]:
        lines += ["## LCOV records without a matching source file", ""]
        lines.extend(f"- `{name}`" for name in report["source_files_missing"])
        lines.append("")

    lines += [
        "## Interpretation",
        "",
        "This is an LCOV line-coverage report. If function/branch records are absent, "
        "they are reported as unavailable rather than inferred from line coverage.",
        "A covered line does not prove all conditional outcomes or native platform behavior were tested.",
        "",
    ]
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lcov", type=Path, default=Path("coverage/lcov.info"))
    parser.add_argument("--source-root", type=Path, default=Path("."))
    parser.add_argument("--out-dir", type=Path, default=Path("audit_reports/coverage_audit"))
    parser.add_argument("--min-line-coverage", type=float, default=None)
    args = parser.parse_args()

    if not args.lcov.is_file():
        print(f"ERROR: LCOV file not found: {args.lcov}", file=sys.stderr)
        return 2

    root = args.source_root.resolve()
    records = parse_lcov(args.lcov)
    if not records:
        print("ERROR: no SF records found in LCOV", file=sys.stderr)
        return 2

    report = build_report(records, root)
    out_dir = args.out_dir
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "coverage-audit.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    (out_dir / "coverage-audit.md").write_text(
        markdown_report(report, args.lcov, root), encoding="utf-8"
    )

    print("BLACK HYDRA — LCOV AUDIT")
    print(f"Line coverage: {report['line_covered']}/{report['line_total']} ({report['line_percent']:.2f}%)")
    print(f"Uncovered lines: {report['line_missing']}")
    print(f"Files: {report['files_in_lcov']} LCOV records, {report['source_files_found']} sources found")
    print("Function coverage: available" if report["function_metrics_available"] else "Function coverage: N/A (FN/FNDA absent)")
    print("Branch coverage: available" if report["branch_metrics_available"] else "Branch coverage: N/A (BRDA absent)")
    print(f"Markdown: {out_dir / 'coverage-audit.md'}")
    print(f"JSON:     {out_dir / 'coverage-audit.json'}")

    if args.min_line_coverage is not None and report["line_percent"] < args.min_line_coverage:
        print(
            f"FAIL: line coverage {report['line_percent']:.2f}% is below "
            f"the requested {args.min_line_coverage:.2f}%",
            file=sys.stderr,
        )
        return 3
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
