# BBB attendance export

Builds an attendance list for a finished BigBlueButton (BBB) meeting from the server's raw recording data (`events.xml`), then a second list where each person appears once.

- `bbb_meeting_report.py` reads `events.xml` and writes `meeting_participants.csv` (one row per visit: name, role, join and leave time, duration) and prints a short summary.
- `bbb_unique_participants.py` reads that CSV and writes `unique_participants.csv` (each participant once).

Both use only the Python standard library. In my case the meetings were Greenlight sessions linked from Moodle.

## Requirements

- A BBB server where raw recording data is kept (`/var/bigbluebutton/recording/raw/`)
- Python 3 and `sudo` (the raw folders are not readable by normal users)
- Tested on: BigBlueButton 3.0.16 on Ubuntu 22.04.5 LTS

## Usage

### 1. Find the meeting ID

```bash
sudo bbb-record --list          # or: sudo bbb-record --list-recent
```

Check the `Time`, `Internal MeetingID` and `Ext. Meeting ID` columns and note the long internal ID of the meeting.

### 2. Check that the raw data exists

```bash
sudo ls -lah /var/bigbluebutton/recording/raw/MEETING_ID/
```

If `events.xml` is there, see which events your BBB version records:

```bash
sudo grep -o 'eventname="[^"]*"' /var/bigbluebutton/recording/raw/MEETING_ID/events.xml | sort | uniq -c | sort -nr
```

Look for `ParticipantJoinEvent` and `ParticipantLeftEvent`. The script counts exactly these two.

### 3. Build the participant report

```bash
cd /var/bigbluebutton/recording/raw/MEETING_ID
sudo python3 /path/to/bbb_meeting_report.py events.xml
```

This creates `meeting_participants.csv` in the same folder.

### 4. List each person once

Run it in the folder that holds `meeting_participants.csv`:

```bash
python3 /path/to/bbb_unique_participants.py
```

A person is identified by `externalUserId`, or by `userId` when that is empty. Copy the result off the server and fix ownership if needed:

```bash
sudo cp unique_participants.csv /home/youruser/
sudo chown youruser:youruser /home/youruser/unique_participants.csv
```

## Output columns (`meeting_participants.csv`)

| Column | Meaning |
|---|---|
| `name` | Participant name |
| `role` | `MODERATOR` or `VIEWER` |
| `externalUserId` | ID from the connecting system (Moodle user ID, or `gl-guest-...` for Greenlight guests) |
| `userId` | BBB's internal ID for this visit |
| `join_time`, `leave_time` | From the recorded events |
| `duration_seconds` | Leave minus join |
| `status` | `observed_exit`, or `no_exit_event` when no leave event was recorded |

## Try it without a server

The `sample/` folder has a **synthetic** `events.xml` (fake names; written to match the fields the scripts read, not a capture from a real server).

```bash
cd sample
python3 ../bbb_meeting_report.py events.xml
python3 ../bbb_unique_participants.py
```

Output of the first script:

```
Participant join events: 8
Distinct recorded names: 6
Distinct names marked as Greenlight guests: 1
Maximum simultaneous active userIds: 6
Sessions without an observed exit event: 1
```

and of the second: `Unique participants: 6`. The sample shows the main cases: a reconnect (Student C appears twice in the first CSV and once in the second), a duplicate join event, and a guest with no leave event.

## Limitations

- **Results depend on what BBB recorded.** Some BBB versions may also write other join events (for example `ParticipantJoinedEvent`). The scripts only read `ParticipantJoinEvent` and `ParticipantLeftEvent`, so check step 2 and do not treat the numbers as final without it.
- **Missing leave events and reconnects** change durations and the peak count. The peak is an approximation from recorded events.
- **Guests are hard to de-duplicate.** Greenlight guests get a generated `gl-guest-...` ID, so one person can appear more than once.
- **The CSV is written into the meeting's raw folder.** Copy it out and delete it when you are done.
- `bbb_unique_participants.py` has fixed file names and must run in the same folder as `meeting_participants.csv`.

## Privacy

Attendance lists contain real people's names. Do not commit them (`.gitignore` blocks `*.csv` outside `sample/`) and follow your institution's data rules.

## How it was written

AI-assisted and tested by me.
