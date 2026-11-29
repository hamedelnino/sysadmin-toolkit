#!/usr/bin/env python3
"""List each participant once, from meeting_participants.csv.

Run it in the folder that contains meeting_participants.csv.
A participant is identified by externalUserId, or by userId when that is empty.
"""
import csv

source = "meeting_participants.csv"
output = "unique_participants.csv"

participants = {}

with open(source, encoding="utf-8-sig", newline="") as f:
    reader = csv.DictReader(f)

    for row in reader:
        name = row["name"].strip()
        external_id = row["externalUserId"].strip()
        user_id = row["userId"].strip()

        unique_id = external_id or user_id

        if not unique_id:
            continue

        if unique_id not in participants:
            participants[unique_id] = {
                "name": name,
                "externalUserId": external_id,
                "userId": user_id
            }

with open(output, "w", encoding="utf-8-sig", newline="") as f:
    writer = csv.writer(f)
    writer.writerow(["No.", "Name", "External User ID", "User ID"])

    for i, (unique_id, data) in enumerate(
        sorted(participants.items()), 1
    ):
        writer.writerow([
            i,
            data["name"],
            data["externalUserId"],
            data["userId"]
        ])

print(f"Unique participants: {len(participants)}")
print(f"Output file: {output}")
