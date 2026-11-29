#!/usr/bin/env python3
"""Build a participant report (CSV) from a BigBlueButton raw events.xml.

Usage: python3 bbb_meeting_report.py /path/to/events.xml
Writes meeting_participants.csv next to the events.xml file.
"""
import sys
import csv
import xml.etree.ElementTree as ET
from collections import Counter
from pathlib import Path
from datetime import datetime

if len(sys.argv) != 2:
    print("Usage: python3 bbb_meeting_report.py /path/to/events.xml")
    sys.exit(1)

source = Path(sys.argv[1])
if not source.is_file():
    sys.exit(f"File not found: {source}")

events = []
last_timestamp = 0

for _, elem in ET.iterparse(source, events=("end",)):
    if elem.tag != "event":
        continue

    kind = elem.get("eventname", "")
    if kind not in ("ParticipantJoinEvent", "ParticipantLeftEvent"):
        elem.clear()
        continue

    data = {
        child.tag.lower(): (child.text or "").strip()
        for child in elem
    }
    ts = data.get("timestamputc", "")
    uid = data.get("userid", data.get("userId".lower(), ""))

    if not ts or not uid:
        elem.clear()
        continue

    try:
        ts = int(ts)
    except ValueError:
        elem.clear()
        continue

    last_timestamp = max(last_timestamp, ts)
    events.append({
        "ts": ts,
        "kind": kind,
        "uid": uid,
        "name": data.get("name", ""),
        "role": data.get("role", ""),
        "external": data.get("externaluserid", ""),
        "date": data.get("date", ""),
    })
    elem.clear()

if not events:
    sys.exit("No usable participant join/leave events found.")

# At equal timestamps, process exits before entries.
events.sort(key=lambda e: (e["ts"], 0 if e["kind"] == "ParticipantLeftEvent" else 1))

active = {}
sessions = []
peak = 0
peak_times = []
all_names = {}
guest_names = set()
join_counts = Counter()

for e in events:
    uid = e["uid"]

    if e["kind"] == "ParticipantJoinEvent":
        name = e["name"] or all_names.get(uid, "(no name recorded)")
        all_names[uid] = name
        join_counts[name] += 1

        if e["external"].startswith("gl-guest-"):
            guest_names.add(name)

        # Avoid counting duplicate join events for an already-active userId.
        if uid in active:
            continue

        active[uid] = {
            "name": name,
            "role": e["role"],
            "external": e["external"],
            "join_ts": e["ts"],
            "join_date": e["date"],
        }

        count = len(active)
        if count > peak:
            peak = count
            peak_times = [e]
        elif count == peak:
            peak_times.append(e)

    else:
        if uid not in active:
            continue

        p = active.pop(uid)
        sessions.append({
            "name": p["name"],
            "role": p["role"],
            "externalUserId": p["external"],
            "userId": uid,
            "join_time": p["join_date"],
            "leave_time": e["date"],
            "duration_seconds": max(0, (e["ts"] - p["join_ts"]) // 1000),
            "status": "observed_exit",
        })

# Sessions without an observed exit are reported as incomplete.
for uid, p in active.items():
    sessions.append({
        "name": p["name"],
        "role": p["role"],
        "externalUserId": p["external"],
        "userId": uid,
        "join_time": p["join_date"],
        "leave_time": "",
        "duration_seconds": "",
        "status": "no_exit_event",
    })

out = source.parent / "meeting_participants.csv"
with out.open("w", newline="", encoding="utf-8-sig") as f:
    fields = [
        "name", "role", "externalUserId", "userId",
        "join_time", "leave_time", "duration_seconds", "status"
    ]
    writer = csv.DictWriter(f, fieldnames=fields)
    writer.writeheader()
    writer.writerows(sorted(sessions, key=lambda s: s["join_time"]))

print(f"Event file: {source}")
print(f"Participant join events: {sum(join_counts.values())}")
print(f"Distinct recorded names: {len(join_counts)}")
print(f"Distinct names marked as Greenlight guests: {len(guest_names)}")
print(f"Maximum simultaneous active userIds: {peak}")
print("Peak timestamp(s):")
for e in peak_times:
    print(f"  {e['date']} | {peak} active userIds")
print(f"Sessions without an observed exit event: {len(active)}")
print(f"CSV report: {out}")
print("\nGuest names:")
for name in sorted(guest_names):
    print(f"  {name}")
print("\nNote: The peak is based on recorded join/leave events.")
print("Missing leave events or reconnects can affect the result.")
