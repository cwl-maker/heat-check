#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Powerlog 解析工具（HeatCheck 配套）

从 iPhone 的加密本地备份里，把 iOS 内部的 Powerlog 数据库抽出来，
解析出「每个 App 实际耗了多少电（mAh）」，输出 JSON 与 HTML 报表。

为什么走这条路：
    iOS 沙盒不允许任何 App 读取别的 App 的能耗，但 Powerlog 是系统自己
    记的账。它随加密备份一起导出，不需要越狱，拿到的是真数据而不是估算。

用法：
    python powerlog_report.py --password 你的备份密码
    python powerlog_report.py --password 你的备份密码 --inspect
    python powerlog_report.py --password 你的备份密码 --hours 24

前置条件：
    1. iTunes（或 Apple 设备 App）里勾选「加密本地备份」，备份一次
    2. pip install iphone-backup-decrypt
"""

import argparse
import json
import os
import sqlite3
import sys
from datetime import datetime, timedelta
from pathlib import Path

try:
    from iphone_backup_decrypt import (
        EncryptedBackup,
        BackupNotEncryptedError,
        IncorrectPassphraseError,
    )
except ImportError:
    print("缺少依赖，先执行：pip install iphone-backup-decrypt")
    sys.exit(1)

BACKUP_DIRS = [
    Path(os.environ.get("APPDATA", "")) / "Apple Computer" / "MobileSync" / "Backup",
    Path(os.environ.get("USERPROFILE", "")) / "Apple" / "MobileSync" / "Backup",
]

WORK_DIR = Path(__file__).resolve().parent / "powerlog_work"


# ---------------------------------------------------------------- 备份定位

def find_backups():
    found = []
    for base in BACKUP_DIRS:
        if not base.exists():
            continue
        for d in base.iterdir():
            if (d / "Manifest.db").exists() and (d / "Info.plist").exists():
                found.append(d)
    found.sort(key=lambda p: (p / "Manifest.db").stat().st_mtime, reverse=True)
    return found


def find_powerlog_rows(backup):
    """在 Manifest 里找所有 Powerlog 数据库文件。"""
    cur = backup.manifest_db_cursor()
    cur.execute(
        "SELECT fileID, domain, relativePath FROM Files "
        "WHERE relativePath LIKE '%BatteryLife%' "
        "ORDER BY relativePath"
    )
    return cur.fetchall()


# ---------------------------------------------------------------- 解密提取

def extract_powerlogs(backup, rows, out_dir):
    out_dir.mkdir(parents=True, exist_ok=True)
    saved = []
    for row in rows:
        file_id, domain, rel_path = row[0], row[1], row[2]
        if not rel_path.lower().endswith((".plsql", ".plsql.gz")):
            continue
        name = Path(rel_path).name
        target = out_dir / name
        if target.exists():
            saved.append(target)
            continue
        try:
            backup.extract_file(relative_path=rel_path, output_filename=str(target))
            if target.exists():
                saved.append(target)
                print(f"  [ok] {name}  {target.stat().st_size:,} bytes")
        except Exception as exc:
            print(f"  [skip] {rel_path}: {exc}")
    return saved


# ---------------------------------------------------------------- 结构探查

def inspect_schema(db_path):
    con = sqlite3.connect(str(db_path))
    cur = con.cursor()
    cur.execute("SELECT name FROM sqlite_master WHERE type='table'")
    tables = [r[0] for r in cur.fetchall()]

    print(f"\n=== {db_path.name} 共 {len(tables)} 张表 ===")
    keywords = ("Accounting", "Battery", "Node", "App")
    for t in tables:
        if any(k.lower() in t.lower() for k in keywords):
            cur.execute(f"PRAGMA table_info({t})")
            cols = [f"{c[1]}:{c[2]}" for c in cur.fetchall()]
            cur.execute(f"SELECT COUNT(*) FROM {t}")
            count = cur.fetchone()[0]
            print(f"\n  {t}  ({count} 行)")
            print("    " + ", ".join(cols))
    con.close()


# ---------------------------------------------------------------- 解析

def table_exists(cur, name):
    cur.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (name,))
    return cur.fetchone() is not None


def columns_of(cur, table):
    cur.execute(f"PRAGMA table_info({table})")
    return [r[1] for r in cur.fetchall()]


def pick(cols, *candidates):
    for c in candidates:
        if c in cols:
            return c
    return None


def parse_powerlog(db_path, hours=24):
    con = sqlite3.connect(str(db_path))
    con.row_factory = sqlite3.Row
    cur = con.cursor()

    cutoff = (datetime.now() - timedelta(hours=hours)).timestamp()
    notes = []

    # 1) NodeID -> 名字
    nodes = {}
    node_table = "PLAccountingOperator_EventNone_Nodes"
    if table_exists(cur, node_table):
        cols = columns_of(cur, node_table)
        id_col = pick(cols, "ID", "NodeID")
        name_col = pick(cols, "Name", "NodeName")
        if id_col and name_col:
            for r in cur.execute(f"SELECT {id_col}, {name_col} FROM {node_table}"):
                nodes[r[id_col]] = r[name_col]
            notes.append(f"Nodes: {len(nodes)} 条")
    else:
        notes.append("缺少 Nodes 表")

    # 2) App 清单（BundleID 映射）
    apps = {}
    app_table = "PLAccountingOperator_EventNone_AllApps"
    if table_exists(cur, app_table):
        cols = columns_of(cur, app_table)
        node_col = pick(cols, "NodeID", "ID")
        bundle_col = pick(cols, "BundleID", "BundleId", "Bundle")
        name_col = pick(cols, "Name", "AppName", "DisplayName")
        if node_col and bundle_col:
            for r in cur.execute(f"SELECT * FROM {app_table}"):
                nid = r[node_col]
                apps[nid] = {
                    "bundle": r[bundle_col],
                    "name": r[name_col] if name_col else r[bundle_col],
                }
            notes.append(f"AllApps: {len(apps)} 条")
    else:
        notes.append("缺少 AllApps 表")

    # 3) 能耗聚合
    energy_table = "PLAccountingOperator_Aggregate_RootNodeEnergy"
    if not table_exists(cur, energy_table):
        print("找不到 RootNodeEnergy 表，现有表：")
        cur.execute("SELECT name FROM sqlite_master WHERE type='table'")
        for r in cur.fetchall():
            print("  ", r[0])
        return None

    cols = columns_of(cur, energy_table)
    node_col = pick(cols, "NodeID", "ID")
    energy_col = pick(cols, "Energy", "Value", "RootEnergy")
    time_col = pick(cols, "timestamp", "Timestamp", "Time")

    if not all([node_col, energy_col]):
        print("RootNodeEnergy 列名不符合预期：", cols)
        return None

    rows = cur.execute(
        f"SELECT {node_col} AS nid, {energy_col} AS e"
        + (f", {time_col} AS t" if time_col else "")
        + f" FROM {energy_table}"
        + (f" WHERE {time_col} >= {cutoff}" if time_col else "")
    ).fetchall()

    bucket = {}
    for r in rows:
        nid = r["nid"]
        value = r["e"] or 0
        bucket[nid] = bucket.get(nid, 0) + value

    con.close()

    # 4) 组装结果
    result = []
    total = sum(bucket.values()) or 1
    for nid, raw in bucket.items():
        app = apps.get(nid)
        label = nodes.get(nid) or (app["name"] if app else None) or f"Node {nid}"
        mah = raw / 1000.0
        result.append({
            "node": nid,
            "bundle": app["bundle"] if app else None,
            "name": label,
            "energy_mah": round(mah, 3),
            "percent": round(mah / (total / 1000.0) * 100, 2),
        })

    result.sort(key=lambda x: x["energy_mah"], reverse=True)
    return {
        "generated_at": datetime.now().isoformat(timespec="seconds"),
        "window_hours": hours,
        "source": db_path.name,
        "total_mah": round(total / 1000.0, 3),
        "apps": result,
        "notes": notes,
    }


# ---------------------------------------------------------------- 输出

def write_json(payload, path):
    path.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"JSON -> {path}")


def write_html(payload, path):
    rows = []
    for i, app in enumerate(payload["apps"][:40], 1):
        pct = app["percent"]
        color = "#e8402a" if pct >= 25 else "#f2801e" if pct >= 12 else "#3fb26e"
        rows.append(
            f"<tr><td class='rank'>{i}</td>"
            f"<td class='name'>{app['name']}</td>"
            f"<td class='bundle'>{app['bundle'] or ''}</td>"
            f"<td class='num'>{app['energy_mah']:.1f}</td>"
            f"<td class='num' style='color:{color};font-weight:600'>{pct:.1f}%</td>"
            f"<td><div class='bar'><span style='width:{min(pct*2,100):.1f}%;background:{color}'></span></div></td>"
            f"</tr>"
        )

    html = f"""<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<title>Powerlog 耗电报告</title>
<style>
 body{{font:14px/1.6 -apple-system,"Segoe UI","PingFang SC",sans-serif;background:#f5f5f7;color:#1d1d1f;margin:0;padding:32px}}
 .wrap{{max-width:900px;margin:0 auto}}
 h1{{font-size:26px;font-weight:700;margin:0 0 4px}}
 .meta{{color:#86868b;font-size:13px;margin-bottom:24px}}
 .card{{background:#fff;border-radius:18px;padding:24px;box-shadow:0 2px 16px rgba(0,0,0,.06)}}
 table{{width:100%;border-collapse:collapse}}
 th{{text-align:left;font-size:11px;text-transform:uppercase;letter-spacing:.06em;color:#86868b;font-weight:600;padding:0 8px 10px}}
 td{{padding:9px 8px;border-top:1px solid #f0f0f2;vertical-align:middle}}
 .rank{{color:#c7c7cc;font-weight:600;width:28px}}
 .name{{font-weight:500}}
 .bundle{{color:#a1a1a6;font-size:11px;font-family:ui-monospace,monospace}}
 .num{{text-align:right;font-variant-numeric:tabular-nums;width:72px}}
 .bar{{background:#f0f0f2;border-radius:4px;height:6px;width:120px;overflow:hidden}}
 .bar span{{display:block;height:100%;border-radius:4px}}
 .foot{{color:#a1a1a6;font-size:12px;margin-top:18px;line-height:1.7}}
</style></head><body><div class="wrap">
<h1>Powerlog 耗电报告</h1>
<div class="meta">统计窗口 {payload['window_hours']} 小时 · 合计 {payload['total_mah']:.1f} mAh · 生成于 {payload['generated_at']}</div>
<div class="card"><table>
<thead><tr><th>#</th><th>App</th><th>Bundle ID</th><th class="num">mAh</th><th class="num">占比</th><th>分布</th></tr></thead>
<tbody>{''.join(rows)}</tbody></table></div>
<div class="foot">
数据来自 iOS 内部 Powerlog 数据库（PLAccountingOperator_Aggregate_RootNodeEnergy），单位已换算为毫安时。<br>
这是系统自己记的账，比电池页那张百分比列表精确，属于实测而非估算。
</div>
</div></body></html>"""
    path.write_text(html, encoding="utf-8")
    print(f"HTML -> {path}")


# ---------------------------------------------------------------- 主流程

def main():
    parser = argparse.ArgumentParser(description="从 iPhone 加密备份解析 Powerlog 耗电数据")
    parser.add_argument("--password", required=True, help="iTunes 加密备份的密码")
    parser.add_argument("--backup", help="指定备份目录，默认取最新的")
    parser.add_argument("--hours", type=int, default=24, help="统计最近多少小时，默认 24")
    parser.add_argument("--inspect", action="store_true", help="只打印数据库结构，不做解析")
    args = parser.parse_args()

    backups = find_backups()
    if not backups:
        print("没有找到 iTunes 备份。")
        print("请先在 iTunes 里勾选「加密本地备份」，连接手机备份一次。")
        for d in BACKUP_DIRS:
            print(f"  查找过：{d}")
        return 1

    backup_dir = Path(args.backup) if args.backup else backups[0]
    print(f"使用备份：{backup_dir}")

    try:
        backup = EncryptedBackup(backup_directory=str(backup_dir), passphrase=args.password)
    except BackupNotEncryptedError:
        print("这个备份没有加密。Powerlog 只存在于加密备份中，")
        print("请在 iTunes 里勾选「加密本地备份」，重新备份一次。")
        return 2
    except IncorrectPassphraseError:
        print("备份密码不对，再试一次。")
        return 3

    rows = find_powerlog_rows(backup)
    print(f"清单里找到 {len(rows)} 个 BatteryLife 文件")

    extracted = extract_powerlogs(backup, rows, WORK_DIR)
    if not extracted:
        print("没有抽出任何 Powerlog 数据库。可能是备份里不含 BatteryLife，")
        print("确认备份是加密的，并且是完整备份。")
        return 4

    latest = max(extracted, key=lambda p: p.stat().st_mtime)
    print(f"使用：{latest.name}")

    if args.inspect:
        inspect_schema(latest)
        return 0

    payload = parse_powerlog(latest, hours=args.hours)
    if not payload:
        return 5

    stamp = datetime.now().strftime("%Y%m%d_%H%M")
    write_json(payload, WORK_DIR / f"powerlog_{stamp}.json")
    write_html(payload, WORK_DIR / f"powerlog_{stamp}.html")

    print(f"\n前 10 名（{args.hours} 小时）：")
    for app in payload["apps"][:10]:
        print(f"  {app['percent']:5.1f}%  {app['energy_mah']:8.2f} mAh  {app['name']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
