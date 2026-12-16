#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""0-Token 协同派单自动体检（只读）

一键完成：台账 vs Trace 幽灵单对账、三池分布、真实失败率、
长尾超时单、免费误计费、今日各账号 DeepSeek 水位与总池余量。

严格只读：仅读取台账 CSV 与 trace_*.jsonl（及其 payload 引用），
不创建、不修改、不删除任何文件。

Trace 覆盖：acc1 = USERPROFILE/.codebuddy/traces；
acc2/acc3 = USERPROFILE/.codebuddy_profiles/acc*/.codebuddy/traces。

用法：
    python audit_dispatch.py --days 5
    python audit_dispatch.py --days 0 --json
"""

from __future__ import annotations

import argparse
import csv
import json
import os
import re
import sys
from collections import Counter
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Iterable

# Windows 控制台 UTF-8 输出
try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:  # pragma: no cover
    pass

DEFAULT_CSV = str(Path(__file__).resolve().parent.parent / "dispatch_log.csv")
ACCOUNT_CREDITS_JSON = str(Path.home() / ".codebuddy_profiles" / "account_credits.json")
GHOST_FLOOR = date(2026, 12, 8)  # 全量模式下幽灵扫描的起点（台账/Trace 对齐纪元）
CST = timezone(timedelta(hours=8))

DEFAULT_ACC = "acc1"           # 未标注账号时的归属
ACC_RE = re.compile(r"acc\d+", re.I)
ACC_NOTE_RE = re.compile(r"\bacc\s*=\s*(acc\d+)\b", re.I)
POOL_CAP = 100.0               # 每账号单日 DeepSeek 配给基线（三号总池 300）

# 计价（每 1k tokens）
RATE_UNCACHED = 0.03372 / 1000.0
RATE_CACHE = 0.003372 / 1000.0
RATE_OUT = 0.09 / 1000.0

MODEL_RE = re.compile(
    r"(deepseek[\w.-]*|hy4flash[\w.-]*|gemini[\w.-]*|[\w-]*free[\w-]*)", re.I
)
STATUS_TOKENS = {
    "ok": "ok", "success": "ok", "true": "ok", "yes": "ok", "done": "ok", "1": "ok",
    "error": "error", "false": "error", "no": "error", "fail": "error", "failed": "error",
    "timeout": "timeout", "time_out": "timeout", "timedout": "timeout",
    "stalled": "stalled",
}
BAD_TASK_TYPES = {"cli_task", "script"}


# --------------------------------------------------------------------------- #
# 通用工具
# --------------------------------------------------------------------------- #
def parse_iso(value: Any) -> datetime | None:
    if not isinstance(value, str) or not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except Exception:
        return None


def local_date(dt: datetime | None, fallback: date | None = None) -> date | None:
    if dt is None:
        return fallback
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(CST).date()


def local_stamp(dt: datetime | None) -> str:
    if dt is None:
        return "未知时间"
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(CST).strftime("%Y-%m-%d %H:%M")


def dstr(d: date | None) -> str:
    return d.isoformat() if d else "未知"


def cutoff_for(days: int, today: date) -> tuple[date | None, date | None]:
    """返回 (台账 cutoff, Trace cutoff)。days=0 时台账全量、Trace 自 GHOST_FLOOR 起。"""
    if days > 0:
        c = today - timedelta(days=days - 1)
        return c, c
    return None, GHOST_FLOOR


def discover_trace_dirs(home: Path | None = None) -> dict[str, Path]:
    """发现所有账号的 Trace 目录：acc1 为主目录，acc2/acc3 来自 .codebuddy_profiles。

    只读探测；不存在或不可读的目录直接跳过，不影响其余账号。
    """
    if home is None:
        home = Path(os.environ.get("USERPROFILE", str(Path.home())))
    dirs: dict[str, Path] = {DEFAULT_ACC: home / ".codebuddy" / "traces"}
    profiles = home / ".codebuddy_profiles"
    try:
        candidates = sorted(p for p in profiles.glob("acc*") if p.is_dir())
    except OSError:
        candidates = []
    for cand in candidates:
        if not ACC_RE.fullmatch(cand.name):
            continue
        trace_dir = cand / ".codebuddy" / "traces"
        try:
            if trace_dir.is_dir():
                dirs.setdefault(cand.name.lower(), trace_dir)
        except OSError:
            continue
    return dirs


# --------------------------------------------------------------------------- #
# 账号积分池快照（只读）
# --------------------------------------------------------------------------- #
def parse_date_only(value: Any) -> date | None:
    """把 ISO 日期/时间字符串解析为 date，失败返回 None。"""
    dt = parse_iso(value)
    if dt is not None:
        return dt.date()
    if isinstance(value, str):
        try:
            return date.fromisoformat(value.strip()[:10])
        except ValueError:
            return None
    return None


def read_account_credits(path: Path, today: date) -> dict:
    """只读读取账号积分快照，按自然日增量预览各账号当日有效余额。

    有效余额 = 快照 balance + max(0, today - last_grant_date).days * daily_grant。
    文件不存在或不可解析时优雅降级（available=False），跳过该区块而不影响其余体检项。
    绝不创建或修改该文件。
    """
    result: dict[str, Any] = {
        "available": False,
        "path": str(path),
        "mode": "unknown",
        "daily_grant": 0.0,
        "last_grant_date": "",
        "equalize_threshold": 0.0,
        "min_balance_block": 0.0,
        "grant_days": 0,
        "accrued_per_account": 0.0,
        "accounts": {},
        "spread": 0.0,
        "min_balance": 0.0,
        "max_balance": 0.0,
        "total_remaining": 0.0,
        "equalized": False,
        "gap_to_equalize": 0.0,
    }
    try:
        if not path.exists():
            return result
        with path.open("r", encoding="utf-8-sig", errors="replace") as fh:
            data = json.load(fh)
    except (OSError, ValueError):
        return result
    if not isinstance(data, dict):
        return result

    def as_float(value: Any) -> float:
        try:
            return float(value or 0.0)
        except (TypeError, ValueError):
            return 0.0

    daily_grant = as_float(data.get("daily_grant"))
    threshold = as_float(data.get("equalize_threshold"))
    min_block = as_float(data.get("min_balance_block"))
    last_grant = parse_date_only(data.get("last_grant_date"))
    grant_days = max(0, (today - last_grant).days) if last_grant else 0
    accrued = grant_days * daily_grant

    accounts: dict[str, dict[str, float]] = {}
    raw_accounts = data.get("accounts")
    if isinstance(raw_accounts, dict):
        for acc in sorted(raw_accounts):
            info = raw_accounts[acc]
            if not isinstance(info, dict):
                continue
            stored = as_float(info.get("balance"))
            spent = as_float(info.get("spent_today"))
            accounts[str(acc).lower()] = {
                "stored_balance": round(stored, 2),
                "spent_today": round(spent, 2),
                "effective_balance": round(stored + accrued, 2),
            }

    balances = [a["effective_balance"] for a in accounts.values()]
    spread = max(balances) - min(balances) if balances else 0.0
    result.update({
        "available": True,
        "mode": str(data.get("mode") or "unknown"),
        "daily_grant": round(daily_grant, 2),
        "last_grant_date": dstr(last_grant),
        "equalize_threshold": round(threshold, 2),
        "min_balance_block": round(min_block, 2),
        "grant_days": grant_days,
        "accrued_per_account": round(accrued, 2),
        "accounts": accounts,
        "spread": round(spread, 2),
        "min_balance": round(min(balances), 2) if balances else 0.0,
        "max_balance": round(max(balances), 2) if balances else 0.0,
        "total_remaining": round(sum(balances), 2),
        "equalized": bool(balances) and spread <= threshold,
        "gap_to_equalize": round(max(0.0, spread - threshold), 2),
    })
    return result


# --------------------------------------------------------------------------- #
# 台账解析
# --------------------------------------------------------------------------- #
@dataclass
class LedgerRow:
    day: date | None
    project: str
    task_type: str
    model: str
    pool: str
    status: str
    credit: float
    duration: float | None
    misbilled: bool
    bad_naming: bool
    account: str = DEFAULT_ACC
    timestamp_raw: str = ""
    timestamp: datetime | None = None
    in_tok: int = 0
    out_tok: int = 0


def pool_of(model: str) -> str:
    low = model.lower()
    if "deepseek" in low:
        return "deepseek"
    if "free" in low or "hy4flash" in low:
        return "free"
    if "gemini" in low:
        return "gemini"
    return "other"


def detect_model(fields: list[str], text: str) -> str:
    for idx in (3, 1, 2):
        if idx < len(fields):
            m = MODEL_RE.search(fields[idx] or "")
            if m:
                return m.group(1)
    m = MODEL_RE.search(text)
    return m.group(1) if m else ""


def detect_status(fields: list[str]) -> str:
    for idx in (4, len(fields) - 1):
        if 0 <= idx < len(fields):
            tok = (fields[idx] or "").strip().lower()
            if tok in STATUS_TOKENS:
                return STATUS_TOKENS[tok]
    for f in fields:
        tok = (f or "").strip().lower()
        if tok in STATUS_TOKENS:
            return STATUS_TOKENS[tok]
    return "other"


def detect_account(text: str) -> str:
    """notes 中 acc=(acc\\d+) 决定归属账号，缺省 acc1。"""
    m = ACC_NOTE_RE.search(text)
    return m.group(1).lower() if m else DEFAULT_ACC


def extract_credit(fields: list[str], text: str) -> float:
    # 账号标注前缀：acc=acc2; 12.34; dur=... 或 acc=acc2; est_credit≈12.34; dur=...
    m = re.search(
        r"acc\s*=\s*acc\d+\s*;\s*(?:est_credit\s*[≈~=:]?\s*)?(\d+(?:\.\d+)?)\s*(?:;|\s|$)",
        text, re.I,
    )
    if m:
        return float(m.group(1))
    m = re.search(r"total\s*[=:]\s*(\d+(?:\.\d+)?)", text, re.I)
    if m:
        return float(m.group(1))
    m = re.search(r"est_credit\s*[≈~=:]?\s*(\d+(?:\.\d+)?)", text, re.I)
    if m:
        return float(m.group(1))
    m = re.search(r"(?:^|\s)(\d+(?:\.\d+)?)\s*;\s*dur=", text, re.I)
    if m:
        return float(m.group(1))
    for f in reversed(fields):
        s = (f or "").strip()
        if re.fullmatch(r"\d+\.\d{1,4}", s):
            v = float(s)
            if 0.0 <= v < 1000.0:
                return v
    return 0.0


def parse_row(fields: list[str]) -> LedgerRow | None:
    text = " ".join(f or "" for f in fields)
    m = re.search(r"(\d{4})-(\d{2})-(\d{2})", fields[0] if fields else "")
    if not m:
        m = re.search(r"(\d{4})-(\d{2})-(\d{2})", text)
    if not m:
        return None
    try:
        day = date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
    except ValueError:
        return None

    model = detect_model(fields, text)
    pool = pool_of(model)
    status = detect_status(fields)
    credit = extract_credit(fields, text)
    account = detect_account(text)

    dur_m = re.search(r"dur\s*=\s*(\d+(?:\.\d+)?)\s*s?", text, re.I)
    duration = float(dur_m.group(1)) if dur_m else None

    project, task_type = "", ""
    if (
        len(fields) >= 7
        and re.fullmatch(r"[A-Za-z0-9_.\-]+", fields[2] or "")
        and re.fullmatch(r"[A-Za-z0-9_.\-]+", fields[3] or "")
    ):
        project = (fields[1] or "").strip()
        task_type = (fields[2] or "").strip()
    bad_naming = (
        not project
        or project.lower() == "scratch"
        or task_type.lower() in BAD_TASK_TYPES
    )

    misbilled = pool == "free" and bool(re.search(r"est_credit", text, re.I)) and credit > 0

    ts_re = r"(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d+))?)?"
    ts_m = re.search(ts_re, fields[0] if fields else "")
    if not ts_m:
        ts_m = re.search(ts_re, text)
    timestamp_raw = ts_m.group(0) if ts_m else ""
    timestamp = None
    if ts_m:
        try:
            micro = int((ts_m.group(7) or "0")[:6].ljust(6, "0"))
            timestamp = datetime(
                int(ts_m.group(1)), int(ts_m.group(2)), int(ts_m.group(3)),
                int(ts_m.group(4)), int(ts_m.group(5)), int(ts_m.group(6) or 0),
                micro,
            )
        except ValueError:
            timestamp = None

    tok_m = re.search(r"in=(\d+).*?out=(\d+)", text, re.I)
    in_tok = int(tok_m.group(1)) if tok_m else 0
    out_tok = int(tok_m.group(2)) if tok_m else 0

    return LedgerRow(
        day=day, project=project, task_type=task_type, model=model, pool=pool,
        status=status, credit=credit, duration=duration,
        misbilled=misbilled, bad_naming=bad_naming, account=account,
        timestamp_raw=timestamp_raw, timestamp=timestamp,
        in_tok=in_tok, out_tok=out_tok,
    )


@dataclass
class LedgerStats:
    total_rows: int = 0
    window_rows: int = 0
    pools: Counter = field(default_factory=Counter)
    statuses: Counter = field(default_factory=Counter)
    by_day: dict = field(default_factory=dict)  # date -> {"count":int,"credit":float}
    deepseek_credit: float = 0.0
    long_tail: list = field(default_factory=list)
    big_orders: list = field(default_factory=list)
    misbilled: list = field(default_factory=list)
    bad_naming: list = field(default_factory=list)
    today_credit: float = 0.0
    today_rows: int = 0
    today_by_account: Counter = field(default_factory=Counter)
    duplicate_suspects: list = field(default_factory=list)

    @property
    def fail_rate(self) -> float:
        bad = (
            self.statuses.get("error", 0)
            + self.statuses.get("timeout", 0)
            + self.statuses.get("stalled", 0)
        )
        return 100.0 * bad / self.window_rows if self.window_rows else 0.0


def detect_duplicate_traces(candidates: list[dict]) -> list[dict]:
    """按账号与时间排序，聚类相邻 ≤5s 且 in/out token 完全一致的疑似重复计费记录。"""
    by_account: dict[str, list[dict]] = {}
    for item in candidates:
        by_account.setdefault(item["account"], []).append(item)

    def make_group(account: str, cluster: list[dict]) -> dict:
        first, last = cluster[0], cluster[-1]
        return {
            "account": account,
            "time": first["timestamp"].strftime("%Y-%m-%d %H:%M:%S"),
            "rows": len(cluster),
            "span_s": round(
                (last["timestamp"] - first["timestamp"]).total_seconds(), 1
            ),
            "in_tok": first["in_tok"],
            "out_tok": first["out_tok"],
            "credit_each": round(first["credit"], 2),
            "credit_total": round(sum(x["credit"] for x in cluster), 2),
            "projects": [
                f"{x['project'] or '(空)'}/{x['task_type'] or '(空)'}"
                for x in cluster
            ],
        }

    groups: list[dict] = []
    for account, items in sorted(by_account.items()):
        items.sort(key=lambda x: x["timestamp"])
        cluster: list[dict] = []
        for item in items:
            if (
                cluster
                and item["in_tok"] == cluster[-1]["in_tok"]
                and item["out_tok"] == cluster[-1]["out_tok"]
                and (item["timestamp"] - cluster[-1]["timestamp"]).total_seconds() <= 5
            ):
                cluster.append(item)
            else:
                if len(cluster) >= 2:
                    groups.append(make_group(account, cluster))
                cluster = [item]
        if len(cluster) >= 2:
            groups.append(make_group(account, cluster))
    groups.sort(key=lambda g: g["time"])
    return groups


def read_ledger(csv_path: Path, cutoff: date | None, today: date) -> LedgerStats:
    st = LedgerStats()
    if not csv_path.exists():
        return st
    dup_candidates: list[dict] = []
    with csv_path.open("r", encoding="utf-8-sig", errors="replace", newline="") as fh:
        for raw in csv.reader(fh):
            if not raw or not any((c or "").strip() for c in raw):
                continue
            fields = [c.strip() for c in raw]
            if fields[0].lower() == "date":
                continue
            st.total_rows += 1
            row = parse_row(fields)
            if row is None:
                continue
            if cutoff is not None and (row.day is None or row.day < cutoff):
                continue
            st.window_rows += 1
            st.pools[row.pool] += 1
            st.statuses[row.status] += 1

            day_key = row.day or date.min
            bucket = st.by_day.setdefault(day_key, {"count": 0, "credit": 0.0})
            bucket["count"] += 1
            if row.pool == "deepseek":
                credit = row.credit
                bucket["credit"] += credit
                st.deepseek_credit += credit
                if row.day == today:
                    st.today_credit += credit
                    st.today_rows += 1
                    st.today_by_account[row.account] += credit

            label = dstr(row.day)
            if row.duration is not None and row.duration >= 180:
                st.long_tail.append((row.duration, label, row.project, row.task_type))
            if row.pool == "deepseek" and row.credit >= 15:
                st.big_orders.append((row.credit, label, row.project, row.task_type))
            if row.misbilled:
                st.misbilled.append((label, row.project, row.task_type, row.model, row.credit))
            if row.bad_naming:
                st.bad_naming.append((label, row.project, row.task_type, row.model))
            if (
                row.timestamp is not None
                and row.in_tok > 0
                and row.out_tok > 0
                and row.credit > 0
            ):
                dup_candidates.append({
                    "account": row.account,
                    "timestamp": row.timestamp,
                    "in_tok": row.in_tok,
                    "out_tok": row.out_tok,
                    "credit": row.credit,
                    "project": row.project,
                    "task_type": row.task_type,
                })
    st.long_tail.sort(key=lambda x: x[0], reverse=True)
    st.big_orders.sort(key=lambda x: x[0], reverse=True)
    st.duplicate_suspects = detect_duplicate_traces(dup_candidates)
    return st


# --------------------------------------------------------------------------- #
# Trace 幽灵单扫描
# --------------------------------------------------------------------------- #
@dataclass
class Ghost:
    trace_id: str
    started: str
    credits: float
    gens: int
    day: date | None
    prompt: str
    account: str = DEFAULT_ACC


@dataclass
class TraceStats:
    files: int = 0
    ended: int = 0
    statuses: Counter = field(default_factory=Counter)
    ghosts: list = field(default_factory=list)
    ghost_credits: float = 0.0
    today_ghost_credits: float = 0.0
    today_ghost_count: int = 0
    files_by_account: Counter = field(default_factory=Counter)
    ghosts_by_account: Counter = field(default_factory=Counter)
    today_ghost_by_account: Counter = field(default_factory=Counter)

    @property
    def fail_rate(self) -> float:
        bad = self.statuses.get("error", 0) + self.statuses.get("timeout", 0)
        return 100.0 * bad / self.ended if self.ended else 0.0


def extract_usage(obj: Any) -> dict | None:
    if isinstance(obj, str):
        try:
            obj = json.loads(obj)
        except Exception:
            return None
    if isinstance(obj, list):
        for item in obj:
            u = extract_usage(item)
            if u:
                return u
        return None
    if isinstance(obj, dict):
        u = obj.get("usage")
        if isinstance(u, dict):
            return u
        if "prompt_tokens" in obj:
            return obj
        for key in ("choices", "data", "response", "messages"):
            if key in obj:
                u = extract_usage(obj[key])
                if u:
                    return u
    return None


def usage_credits(u: dict | None) -> float:
    if not u:
        return 0.0
    try:
        pt = float(u.get("prompt_tokens") or 0)
        out = float(u.get("completion_tokens") or 0)
        cached = float((u.get("prompt_tokens_details") or {}).get("cached_tokens") or 0)
    except (TypeError, ValueError):
        return 0.0
    uncached = max(0.0, pt - cached)
    return uncached * RATE_UNCACHED + cached * RATE_CACHE + out * RATE_OUT


def resolve_payload(raw: Any, trace_dir: Path) -> Any:
    if isinstance(raw, str) and raw.startswith("__WBTPREF1__:"):
        parts = raw.split(":")
        if len(parts) >= 2:
            payload = trace_dir / "payloads" / parts[1]
            try:
                if payload.exists():
                    return payload.read_text(encoding="utf-8", errors="replace")
            except OSError:
                pass
    return raw


def scan_traces(traces_dirs: dict[str, Path], cutoff: date | None, today: date) -> TraceStats:
    st = TraceStats()
    for account, traces_dir in traces_dirs.items():
        try:
            if not traces_dir.exists():
                continue
            files = sorted(traces_dir.rglob("trace_*.jsonl"))
        except OSError:
            continue
        for path in files:
            trace_id = path.stem[6:] if path.stem.startswith("trace_") else path.stem
            started_dt = None
            has_end = False
            end_status = None
            prompt = ""
            gens = 0
            credits = 0.0
            try:
                handle = path.open("r", encoding="utf-8", errors="replace")
            except OSError:
                continue
            with handle:
                for line in handle:
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        ev = json.loads(line)
                    except Exception:
                        continue
                    etype = ev.get("type")
                    if etype == "trace_start":
                        tr = ev.get("trace") or {}
                        trace_id = tr.get("traceId") or trace_id
                        started_dt = parse_iso(tr.get("startedAt"))
                        prompt = (tr.get("prompt") or "")[:120]
                    elif etype == "trace_end":
                        has_end = True
                        end_status = (ev.get("trace") or {}).get("status") or (
                            ev.get("summary") or {}
                        ).get("status")
                    elif etype == "span_end":
                        span = ev.get("span") or {}
                        if span.get("type") == "generation":
                            gens += 1
                            u = extract_usage(span.get("usage"))
                            if not u:
                                raw = resolve_payload(span.get("toolOutput"), path.parent)
                                u = extract_usage(raw)
                            credits += usage_credits(u)

            mtime_fallback = local_date(datetime.fromtimestamp(path.stat().st_mtime, tz=timezone.utc))
            day = local_date(started_dt, mtime_fallback)
            if cutoff is not None and (day is None or day < cutoff):
                continue

            st.files += 1
            st.files_by_account[account] += 1
            if has_end:
                st.ended += 1
                st.statuses[end_status or "unknown"] += 1
            else:
                g = Ghost(trace_id, local_stamp(started_dt), credits, gens, day, prompt, account)
                st.ghosts.append(g)
                st.ghosts_by_account[account] += 1
                st.ghost_credits += credits
                if day == today:
                    st.today_ghost_credits += credits
                    st.today_ghost_count += 1
                    st.today_ghost_by_account[account] += credits
    st.ghosts.sort(key=lambda g: g.started, reverse=True)
    return st


# --------------------------------------------------------------------------- #
# 报告渲染
# --------------------------------------------------------------------------- #
def mask_prompt(text: str) -> str:
    text = re.sub(r"\\+", "", text).replace("\n", " ").strip()
    return text[:60]


def build_report(
    days: int, today: date, csv_path: Path, traces_dirs: dict[str, Path],
    ledger: LedgerStats, traces: TraceStats, credits: dict,
) -> dict:
    csv_cutoff, trace_cutoff = cutoff_for(days, today)
    if days > 0:
        window = f"最近 {days} 天（自 {dstr(csv_cutoff)} 起）"
    else:
        window = f"全量（台账全部；幽灵扫描自 {dstr(trace_cutoff)} 起）"

    accounts = sorted(
        set(traces_dirs) | set(ledger.today_by_account) | set(traces.today_ghost_by_account)
    )
    acc_used = {
        acc: ledger.today_by_account.get(acc, 0.0) + traces.today_ghost_by_account.get(acc, 0.0)
        for acc in accounts
    }
    water = sum(acc_used.values())
    peak = max(acc_used.values(), default=0.0)
    peak_account = max(acc_used, key=acc_used.get) if acc_used else DEFAULT_ACC
    if peak < 60:
        band = "常规 (<60)"
    elif peak < 85:
        band = "警戒 (60~84)"
    else:
        band = "见底 (>=85)"

    by_day_list = [
        {"date": dstr(d), "count": v["count"], "deepseek_credit": round(v["credit"], 2)}
        for d, v in sorted(ledger.by_day.items())
    ]
    return {
        "meta": {
            "generated_at": datetime.now(CST).strftime("%Y-%m-%d %H:%M:%S"),
            "window": window,
            "days": days,
            "csv": str(csv_path),
            "traces_dir": str(traces_dirs.get(DEFAULT_ACC, "")),
            "traces_dirs": {acc: str(p) for acc, p in sorted(traces_dirs.items())},
        },
        "ledger": {
            "total_rows": ledger.total_rows,
            "window_rows": ledger.window_rows,
            "pools": dict(ledger.pools),
            "statuses": dict(ledger.statuses),
            "real_fail_rate_pct": round(ledger.fail_rate, 2),
            "deepseek_credit_total": round(ledger.deepseek_credit, 2),
            "by_day": by_day_list,
            "today_by_account": {
                acc: round(ledger.today_by_account.get(acc, 0.0), 2) for acc in accounts
            },
        },
        "ghosts": {
            "trace_files_scanned": traces.files,
            "trace_ended": traces.ended,
            "trace_statuses": dict(traces.statuses),
            "trace_fail_rate_pct": round(traces.fail_rate, 2),
            "ghost_count": len(traces.ghosts),
            "ghost_credit_total": round(traces.ghost_credits, 2),
            "by_account": {
                acc: {
                    "files": traces.files_by_account.get(acc, 0),
                    "ghosts": traces.ghosts_by_account.get(acc, 0),
                    "today_ghost_credit": round(traces.today_ghost_by_account.get(acc, 0.0), 2),
                }
                for acc in sorted(set(traces_dirs) | set(traces.files_by_account))
            },
            "items": [
                {
                    "time": g.started, "account": g.account, "trace_id": g.trace_id,
                    "credit": round(g.credits, 2), "generations": g.gens,
                    "prompt": mask_prompt(g.prompt),
                }
                for g in traces.ghosts
            ],
        },
        "health": {
            "long_tail_ge_180s": {
                "count": len(ledger.long_tail),
                "top5": [
                    {"duration_s": round(x[0], 1), "date": x[1],
                     "project": x[2], "task_type": x[3]}
                    for x in ledger.long_tail[:5]
                ],
            },
            "big_order_ge_15_credit": {
                "count": len(ledger.big_orders),
                "top5": [
                    {"credit": round(x[0], 2), "date": x[1],
                     "project": x[2], "task_type": x[3]}
                    for x in ledger.big_orders[:5]
                ],
            },
            "free_misbilled": {
                "count": len(ledger.misbilled),
                "items": [
                    {"date": x[0], "project": x[1], "task_type": x[2],
                     "model": x[3], "credit": round(x[4], 2)}
                    for x in ledger.misbilled[:20]
                ],
            },
            "bad_naming": {
                "count": len(ledger.bad_naming),
                "items": [
                    {"date": x[0], "project": x[1], "task_type": x[2], "model": x[3]}
                    for x in ledger.bad_naming[:20]
                ],
            },
            "duplicate_trace_suspects": {
                "count": sum(g["rows"] for g in ledger.duplicate_suspects),
                "items": ledger.duplicate_suspects[:20],
            },
            "today_water": {
                "ledger_deepseek_credit": round(ledger.today_credit, 2),
                "ghost_invisible_credit": round(traces.today_ghost_credits, 2),
                "total": round(water, 2),
                "band": band,
                "by_account": {acc: round(v, 2) for acc, v in acc_used.items()},
                "pool_cap_per_account": POOL_CAP,
                "total_pool": round(len(accounts) * POOL_CAP, 2),
                "total_remaining": round(len(accounts) * POOL_CAP - water, 2),
                "peak_account": peak_account,
            },
        },
        "credits": credits,
    }


def render_md(r: dict) -> str:
    L: list[str] = []
    a = L.append
    m, led, gh, h = r["meta"], r["ledger"], r["ghosts"], r["health"]
    tw = h["today_water"]

    a("# 0-Token 协同派单自动体检")
    a("")
    a(f"> 窗口：{m['window']} ｜ 生成：{m['generated_at']}")
    a("")

    a("## 一、台账基础统计")
    a("")
    a(f"- 总笔数 **{led['total_rows']}**，窗口内 **{led['window_rows']}** 笔")
    a(f"- 三池分布：" + " / ".join(
        f"{k} {led['pools'].get(k, 0)}" for k in ("deepseek", "free", "gemini", "other")
    ))
    a(f"- 状态分布：" + " / ".join(
        f"{k} {led['statuses'].get(k, 0)}"
        for k in ("ok", "error", "timeout", "stalled", "other")
    ))
    a(f"- 真实失败率（台账）：**{led['real_fail_rate_pct']:.2f}%**"
      f"（error+timeout+stalled / 窗口内笔数）")
    a(f"- DeepSeek 记账积分合计：**{led['deepseek_credit_total']:.2f}**")
    if led["today_by_account"]:
        a("- 今日台账 DeepSeek（分账号）：" + " / ".join(
            f"{acc} {credit:.2f}" for acc, credit in led["today_by_account"].items()
        ))
    a("")
    a("| 日期 | 笔数 | DeepSeek 积分 |")
    a("| --- | ---: | ---: |")
    for d in led["by_day"]:
        a(f"| {d['date']} | {d['count']} | {d['deepseek_credit']:.2f} |")
    a("")

    a("## 二、幽灵单对账（Trace vs 台账）")
    a("")
    acc_scan = " / ".join(
        f"{acc} {v['files']}" for acc, v in gh["by_account"].items()
    )
    a(f"- 扫描 Trace **{gh['trace_files_scanned']}** 个"
      + (f"（{acc_scan}）" if acc_scan else "")
      + f"，正常收尾 {gh['trace_ended']} 个，Trace 失败率 {gh['trace_fail_rate_pct']:.2f}%")
    a(f"- 幽灵单（缺 `trace_end`）**{gh['ghost_count']}** 个，隐形蒸发积分 "
      f"**{gh['ghost_credit_total']:.2f}**")
    if gh["items"]:
        for g in gh["items"][:12]:
            a(f"  - {g['time']} | {g['account']} | `{g['trace_id']}` | {g['credit']:.2f} 分 | "
              f"{g['generations']} gens | {g['prompt']}")
        if len(gh["items"]) > 12:
            a(f"  - …… 其余 {len(gh['items']) - 12} 个（JSON 模式可见完整清单）")
    a("")

    a("## 三、健康度门禁")
    a("")
    lt = h["long_tail_ge_180s"]
    a(f"- 长尾单 ≥180s：**{lt['count']}** 笔" + ("；Top5："
      + "；".join(f"{x['duration_s']:.1f}s @{x['date']} {x['project']}/{x['task_type']}"
                 for x in lt["top5"]) if lt["top5"] else ""))
    bo = h["big_order_ge_15_credit"]
    a(f"- 积分巨单 ≥15：**{bo['count']}** 笔" + ("；Top5："
      + "；".join(f"{x['credit']:.2f} @{x['date']} {x['project']}/{x['task_type']}"
                 for x in bo["top5"]) if bo["top5"] else ""))
    mb = h["free_misbilled"]
    a(f"- 免费模型误计费：**{mb['count']}** 笔" + ("；"
      + "；".join(f"{x['date']} {x['project']}/{x['task_type']} {x['credit']:.2f}"
                 for x in mb["items"][:5]) if mb["items"] else ""))
    bn = h["bad_naming"]
    a(f"- 不规范命名：**{bn['count']}** 笔" + ("；"
      + "；".join(f"{x['date']} {x['project'] or '(空)'}/{x['task_type'] or '(空)'}"
                 for x in bn["items"][:5]) if bn["items"] else ""))
    dup = h["duplicate_trace_suspects"]
    a(f"- 疑似重复 Trace 计费：**{dup['count']}** 笔" + ("；"
      + "；".join(
          f"{g['time']} {g['account']} ×{g['rows']} "
          f"in={g['in_tok']}/out={g['out_tok']} {g['credit_total']:.2f}"
          for g in dup["items"][:3]
      ) if dup["items"] else ""))
    a("")
    acc_parts = [f"{acc}: {credit:.2f}/{POOL_CAP:.0f}"
                 for acc, credit in tw["by_account"].items()]
    if acc_parts:
        a(f"- **今日各账号 DeepSeek 水位**：{' | '.join(acc_parts)}")
    a(f"- **今日真实 DeepSeek 水位（合计）：{tw['total']:.2f}** "
      f"= 台账 {tw['ledger_deepseek_credit']:.2f} + 今日幽灵 {tw['ghost_invisible_credit']:.2f}")
    a(f"- **总池水位：{tw['total']:.2f}/{tw['total_pool']:.0f}**，余量 "
      f"**{tw['total_remaining']:.2f}** → 区间 **{tw['band']}**"
      f"（按水位最高账号 {tw['peak_account']} 判定）")
    a("")

    cp = r["credits"]
    a("## 四、账号积分池与动态均衡状态")
    a("")
    if not cp["available"]:
        a(f"- 未读取到账号积分快照（{cp['path']}），本区块跳过。")
    else:
        mode_label = {
            "equalize": "削峰拉平 (equalize)",
            "daily_even": "当日均分 (daily_even)",
        }.get(cp["mode"], cp["mode"])
        a(f"- 调度阶段：**{mode_label}**")
        a(f"- 快照基准日：{cp['last_grant_date']} ｜ 自增天数：{cp['grant_days']} 天 "
          f"｜ 每日配给：{cp['daily_grant']:.2f} ｜ 每账号本次自增：{cp['accrued_per_account']:.2f}")
        if cp["accounts"]:
            a("- 三账号当日有效余额（快照余额 + 自然日自增）：")
            for acc, info in cp["accounts"].items():
                a(f"  - `{acc}`：有效余额 **{info['effective_balance']:.2f}** "
                  f"（快照 {info['stored_balance']:.2f} + 自增 {cp['accrued_per_account']:.2f}）"
                  f"｜今日已花 {info['spent_today']:.2f}")
        eq_label = "已拉平" if cp["equalized"] else "拉平中（未达阈值）"
        a(f"- 余额极差：**{cp['spread']:.2f}**（最高 {cp['max_balance']:.2f} / "
          f"最低 {cp['min_balance']:.2f}）｜总余量：**{cp['total_remaining']:.2f}**")
        a(f"- 拉平阈值：{cp['equalize_threshold']:.2f} ｜ 当前状态：**{eq_label}**"
          + (f"｜距离拉平还需缩小 **{cp['gap_to_equalize']:.2f}**"
             if not cp["equalized"] else ""))
    a("")
    a("---")
    a("*只读审计：未修改 CSV、派单脚本或任何 Trace 文件。*")
    return "\n".join(L)


# --------------------------------------------------------------------------- #
# CLI
# --------------------------------------------------------------------------- #
def main(argv: Iterable[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="0-Token 协同派单自动体检（只读）")
    ap.add_argument("--days", type=int, default=5,
                    help="统计最近 N 天；0 表示全量（默认 5）")
    ap.add_argument("--csv", default=DEFAULT_CSV, help="台账 CSV 路径")
    ap.add_argument("--credits", default=ACCOUNT_CREDITS_JSON, help="账号积分快照 JSON 路径（只读）")
    ap.add_argument("--json", action="store_true", help="输出 JSON 结构（默认中文 Markdown）")
    args = ap.parse_args(list(argv) if argv is not None else None)

    days = max(0, args.days)
    csv_path = Path(os.path.expandvars(os.path.expanduser(args.csv)))
    credits_path = Path(os.path.expandvars(os.path.expanduser(args.credits)))
    traces_dirs = discover_trace_dirs()
    today = datetime.now(CST).date()

    csv_cutoff, trace_cutoff = cutoff_for(days, today)
    ledger = read_ledger(csv_path, csv_cutoff, today)
    traces = scan_traces(traces_dirs, trace_cutoff, today)
    credits = read_account_credits(credits_path, today)
    report = build_report(days, today, csv_path, traces_dirs, ledger, traces, credits)

    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        print(render_md(report))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
