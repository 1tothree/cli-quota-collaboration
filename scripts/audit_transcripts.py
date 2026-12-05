#!/usr/bin/env python3
"""audit_transcripts.py — 汇总 CLI / 主模型会话 transcript 的 token 与工具调用。

用法示例：
  python scripts/audit_transcripts.py --dir <TRANSCRIPT_DIR> --hours 24
  python scripts/audit_transcripts.py --dir <TRANSCRIPT_DIR> --since 2026-11-01
  python scripts/audit_transcripts.py --dir <TRANSCRIPT_DIR> --hours 24 --json

仅依赖 Python 标准库：os, json, glob, argparse, datetime, collections。
"""

import os
import json
import glob
import argparse
import datetime
import collections

FIELDS = ("input_tokens", "cache_read_tokens", "output_tokens", "tool_calls")


def parse_iso(value):
    """把 ISO 8601 字符串解析为带时区的 datetime；失败返回 None。"""
    if not value or not isinstance(value, str):
        return None
    text = value.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        dt = datetime.datetime.fromisoformat(text)
    except ValueError:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=datetime.timezone.utc)
    return dt


def parse_bound(value):
    """解析 --since：既支持日期，也支持完整 ISO 时间。"""
    dt = parse_iso(value)
    if dt is None:
        raise argparse.ArgumentTypeError("无法解析时间：%s" % value)
    return dt


def as_int(value):
    try:
        return int(value)
    except (TypeError, ValueError):
        return 0


def as_tool_calls(value):
    if isinstance(value, bool):
        return 0
    if isinstance(value, int):
        return value
    if isinstance(value, (list, tuple)):
        return len(value)
    if isinstance(value, dict):
        return as_int(value.get("count", len(value)))
    return 0


def iter_records(directory):
    """递归扫描 **/transcript.jsonl，逐行产出 (文件路径, 记录)。坏行自动跳过。"""
    pattern = os.path.join(directory, "**", "transcript.jsonl")
    for path in sorted(glob.glob(pattern, recursive=True)):
        try:
            with open(path, "r", encoding="utf-8", errors="ignore") as handle:
                for line in handle:
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        record = json.loads(line)
                    except (ValueError, TypeError):
                        continue
                    if isinstance(record, dict):
                        yield path, record
        except OSError:
            continue


def empty_bucket():
    return {
        "records": 0,
        "input_tokens": 0,
        "cache_read_tokens": 0,
        "output_tokens": 0,
        "tool_calls": 0,
    }


def add_to_bucket(bucket, record):
    bucket["records"] += 1
    for name in FIELDS:
        bucket[name] += as_tool_calls(record.get(name)) if name == "tool_calls" else as_int(record.get(name))


def bucket_total(bucket):
    return bucket["input_tokens"] + bucket["cache_read_tokens"] + bucket["output_tokens"]


def collect(directory, lower_bound):
    totals = empty_bucket()
    by_model = collections.defaultdict(empty_bucket)
    by_project = collections.defaultdict(empty_bucket)
    by_hour = collections.defaultdict(empty_bucket)
    by_file = collections.defaultdict(empty_bucket)
    skipped = 0

    for path, record in iter_records(directory):
        created = parse_iso(record.get("created_at") or record.get("timestamp"))
        if created is None:
            skipped += 1
            continue
        if lower_bound is not None and created < lower_bound:
            continue

        model = str(record.get("model") or "unknown")
        project = str(record.get("project") or os.path.basename(os.path.dirname(path)) or "unknown")
        hour = created.astimezone(datetime.timezone.utc).strftime("%Y-%m-%d %H:00")

        for bucket in (totals, by_model[model], by_project[project], by_hour[hour], by_file[path]):
            add_to_bucket(bucket, record)

    return totals, by_model, by_project, by_hour, by_file, skipped


def fmt_int(value):
    return format(value, ",")


def print_table(title, rows, headers):
    print("\n== %s ==" % title)
    widths = [len(h) for h in headers]
    for row in rows:
        for i, cell in enumerate(row):
            widths[i] = max(widths[i], len(str(cell)))
    line = "  ".join(str(h).ljust(widths[i]) for i, h in enumerate(headers))
    print(line)
    print("-" * len(line))
    for row in rows:
        print("  ".join(str(c).ljust(widths[i]) for i, c in enumerate(row)))


def build_summary(totals, by_model, by_project, by_hour, by_file, skipped):
    return {
        "grand_total": dict(totals, total_tokens=bucket_total(totals)),
        "by_model": {k: dict(v, total_tokens=bucket_total(v)) for k, v in by_model.items()},
        "by_project": {k: dict(v, total_tokens=bucket_total(v)) for k, v in by_project.items()},
        "by_hour": {k: dict(v, total_tokens=bucket_total(v)) for k, v in by_hour.items()},
        "top_files": [
            {"file": k, **dict(v, total_tokens=bucket_total(v))}
            for k, v in sorted(by_file.items(), key=lambda kv: bucket_total(kv[1]), reverse=True)[:10]
        ],
        "skipped_records": skipped,
    }


def main():
    parser = argparse.ArgumentParser(description="汇总 transcript.jsonl 的 token 消耗与工具调用。")
    parser.add_argument("--dir", default=".", help="扫描根目录（默认当前目录）")
    parser.add_argument("--since", type=parse_bound, default=None, help="起始时间，ISO 格式，如 2026-11-01")
    parser.add_argument("--hours", type=int, default=None, help="最近 N 小时（与 --since 二选一）")
    parser.add_argument("--top", type=int, default=10, help="Top 数量（默认 10）")
    parser.add_argument("--json", action="store_true", help="以 JSON 输出结构化结果")
    args = parser.parse_args()

    if not os.path.isdir(args.dir):
        parser.error("目录不存在：%s" % args.dir)

    lower_bound = args.since
    if lower_bound is None and args.hours is not None:
        lower_bound = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=args.hours)

    totals, by_model, by_project, by_hour, by_file, skipped = collect(args.dir, lower_bound)

    if args.json:
        print(json.dumps(build_summary(totals, by_model, by_project, by_hour, by_file, skipped),
                         ensure_ascii=False, indent=2))
        return

    scope = "全部"
    if lower_bound is not None:
        scope = lower_bound.astimezone(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M UTC 起")

    print("transcript 审计 —— 范围：%s" % scope)
    print("目录：%s" % os.path.abspath(args.dir))
    print("命中文件：%d    记录数：%d    无效时间：%d"
          % (len(by_file), totals["records"], skipped))

    print_table("总体", [[
        fmt_int(totals["records"]),
        fmt_int(totals["input_tokens"]),
        fmt_int(totals["cache_read_tokens"]),
        fmt_int(totals["output_tokens"]),
        fmt_int(totals["tool_calls"]),
        fmt_int(bucket_total(totals)),
    ]], ["records", "input", "cache_read", "output", "tool_calls", "total"])

    model_rows = [
        [k, fmt_int(v["records"]), fmt_int(v["input_tokens"]),
         fmt_int(v["cache_read_tokens"]), fmt_int(v["output_tokens"]), fmt_int(bucket_total(v))]
        for k, v in sorted(by_model.items(), key=lambda kv: bucket_total(kv[1]), reverse=True)
    ]
    print_table("按模型（Token 降序）", model_rows,
                ["model", "records", "input", "cache_read", "output", "total"])

    project_rows = [
        [k, fmt_int(v["records"]), fmt_int(v["output_tokens"]), fmt_int(bucket_total(v))]
        for k, v in sorted(by_project.items(), key=lambda kv: bucket_total(kv[1]), reverse=True)
    ]
    print_table("按项目（Token 降序）", project_rows, ["project", "records", "output", "total"])

    hour_rows = [
        [k, fmt_int(v["records"]), fmt_int(bucket_total(v))]
        for k, v in sorted(by_hour.items())
    ]
    print_table("按小时（UTC）", hour_rows, ["hour", "records", "total"])

    top_rows = [
        [os.path.basename(k), fmt_int(v["records"]), fmt_int(bucket_total(v))]
        for k, v in sorted(by_file.items(), key=lambda kv: bucket_total(kv[1]), reverse=True)[: args.top]
    ]
    print_table("Top %d 会话（按 Token）" % args.top, top_rows, ["session", "records", "total"])


if __name__ == "__main__":
    main()
