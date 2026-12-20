# Smart Scan: Phase 0 recognition trial

**Question:** is Apple's on-device recognition good enough to build Smart Scan on, and where do we need our own logic?

**Answer: yes.** iOS 26's document recognition read every table in the trial correctly. Our own work goes into turning cells into schedule items, plus a few safety checks listed below.

Setup:
- `RecognizeDocumentsRequest` (tables, lists, paragraphs, detected dates) and `RecognizeTextRequest` (accurate mode).
- Run on the Mac (macOS 27, which has the same Vision framework as iOS 26).
- Seven **made-up** sample images; no real schedules or personal data.
- Images were decoded with the same safe downsampling planned for the app: ImageIO thumbnail, at most 2,560 px.

The samples and tools are in `ios-native/Tests/ScanTrial/` (`make-samples.swift`, `recognize.swift`, `samples/`). Nothing in the app changed.

## Results

| Sample | Table found? | What came back | Notes |
|---|---|---|---|
| 01 Staff rota (lined grid, 24h, overnight shifts) | ✅ 4 × 8 | Every cell correct: names down the side, `Mon 14 … Sun 20` across the top, `9:00-17:00`, `22:00-06:00`, `OFF` | Ideal input for the weekly-grid parser |
| 02 University timetable (lined, 12h) | ✅ 5 × 6 | Times down the side, weekdays across, cells like `CS 210 / Data Structures / Hall B` with line breaks kept | One cell joined two lines: `Lecture Sci 120` |
| 04 Same timetable **without lines** | ✅ 5 × 6 | Same as 02 | Tables are found from the layout alone, not only from drawn lines. |
| 05 Rota, **rotated 4° and blurred** | ✅ 4 × 8 | Every cell right except one `13:00~21:00` (`~` instead of `-`), and the title `Kiverside` | Small character errors appear; the parser must be forgiving about range dashes. |
| 03 Phone shift list (cards) | ❌ (correctly) | Paragraphs in reading order: date line, time line, place line | Needs the "list of shifts" parser. One card's date and time came back joined on one line (`Tue, Dec 29 12 PM - 8 PM`). |
| 06 Appointment + exam, regional dates | ❌ (correctly) | `21/12/2026 14:30-15:15`, an address, and `CHEM 110 Final 03/04 09:00-11:00` | `21/12` can only be day-first. `03/04` is ambiguous and **must be flagged**, as planned. |
| 07 Grocery list (no schedule) | ⚠️ a 7 × 2 "table" plus a list | Vision called a bullet list a table | **A table alone doesn't mean a schedule.** Items need a recognised date or time, otherwise we show "No schedule information was found…". |

Text recognition mistakes seen: `Calculus Il` (a lowercase L instead of a capital I), `Kiverside` for `Riverside`, `~` for `-`. These are why every card can be edited, and why low-confidence text starts unselected.

## Speed

- **Very first run on the machine: 57 seconds.** The system was loading its document model for the first time. After that it was cached.
- Each run of the tool after that: about 1.3 s for the first image (loading the model into memory), then **0.07–0.65 s per image**. Plain text recognition took about 0.06 s.
- **What this means for the app:**
  - The first scan on a phone may be slow while iOS gets its model ready. The progress screen needs a calm "Getting ready, this can take a moment the first time" message, and Cancel must keep working.
  - We should test on a real iPhone: the simulator and Mac aren't representative of the slowest iOS 26 phones.

## Apple's built-in date detector: helpful but not trusted for grids

- Vision also returns detected dates and events.
- In the rota it read `9:00-17:00` as **today** at 9–5, not as Monday 14 from the column header.
- So we use it only as a hint for free text (appointments, flyers). For tables, dates come from **our** combination of the header date and the cell's times.

## What this changes in the plan

Nothing big. These five points are confirmed or added for Phase 1:

1. **Document recognition first, plain text as the fallback.** Confirmed. We also need the fallback for text around tables (titles like "Week of 14 December 2026", which gives the month and year for `Mon 14`).
2. **Table sanity check.** A table becomes a schedule only if enough cells hold times, dates or weekday headers.
3. **Forgiving time-range reading:** `-`, `–`, `—`, `~`, `to`, `until`, and spaces around them.
4. **List parser** for card-style screenshots. It groups a date line with the time and place lines that follow it, and also handles them joined on one line.
5. **First-run warm-up message** on the progress screen. Measure on a real device during Phase 1.

## Recommendation

Go ahead with **Phase 1: work rotas and university timetables**, as approved:
- Start in the + sheet.
- Timetable classes become classes in School.
- No database changes.
