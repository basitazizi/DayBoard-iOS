# Smart Scan: implementation plan (for approval)

This plan is for the iOS app only (`ios-native/`). It doesn't touch the web app, Android or the production database. Nothing here has been coded yet.

Status of the code this plan is based on: `main` at `af99f81`. The `abuse_limits` migration is live on the `dayboard` Supabase project (applied 2026-12-19).

---

## 1. The current iOS app

| Area | What exists today | What it means for Smart Scan |
|---|---|---|
| Platform | iOS 26 minimum, SwiftUI, Swift 5 mode, `MainActor` by default, no third-party UI libraries. The only package is Supabase Swift. | We can use the newest Vision APIs, including document and table recognition (new in iOS 26). No new packages are needed. |
| Data | `DataStore` (`@Observable`) holds every table. It shows changes at once, saves in the background, and undoes a change if the save fails. `Backend` writes to Supabase when you're signed in, or to `GuestStore` (a JSON file on the phone) for guests. Every query is filtered by `user_id`. | Smart Scan saves through `DataStore`/`Backend` like the + sheet does. No new sync path is needed, and guests work too. |
| Row shapes | `NewItem` builds rows exactly as the web app does (`events`, `tasks`, …). Events have `repeat_type` (`never/daily/weekdays/weekly/biweekly/monthly/custom`), `repeat_days`, `location`, `category` (`personal, school, work, study, gym, appointment, deadline, social, other`). Classes live in the `courses` table (`code, name, days, start_time, end_time, room`). | Scanned items become ordinary rows that the web app and Android already understand. |
| Text parsing | `QuickParse` already reads dates, times and durations from a typed line (`NSDataDetector` plus regular expressions) and matches class codes. | We reuse its date and time helpers and add a parser that understands rows and columns. |
| "Imported" items | Any row with a non-null `source` is treated as a Canvas import: it gets hidden instead of deleted, and shows an "Imported from Canvas" note. | **Smart Scan must not set `source`**, or scanned items couldn't be deleted normally. See section 8 for how retries are kept safe without it. |
| Design | `DBCard`, `Palette` and the accent colour, `Haptics` (`tap/select/success/warning/error/soft`), toasts and undo bars in `DataStore`, Liquid Glass buttons, the + sheet (`QuickAddSheet`) and the More grid. | Reuse all of these, so the screens look and feel like the rest of the app. |
| Permissions | There's no camera permission string yet. Photos use `PhotosPicker`, which needs no permission. | Add `NSCameraUsageDescription` only. Photo-library access stays permission-free. |
| Server protections (live) | Row-level security on every table. Text-length limits on every column. Per-account row limits (5,000 events, 5,000 tasks, 200 courses, …). Ownership checks on links. Canvas rate limit (web). Turnstile on email auth. | Bulk imports go through the same inserts, so all of these still apply. |

---

## 2. Proposed structure

A new folder, `DayBoard/Scan/`. The parsing logic stays free of UI and Supabase code, so it can be tested with the existing command-line test runner.

```
Scan/
  ScanFlowView.swift        Capture → Review → Done; one sheet with steps
  ImagePrepView.swift       crop, rotate 90°, replace, remove
  ScanReviewView.swift      image at top, "Extracted Schedule Items", cards, bottom button
  ScanItemEditor.swift      edit one item (reuses the Calendar editor fields)
  ScanImporter.swift        validation, duplicate/conflict checks, save, undo   (MainActor, uses DataStore)

Shared/ScanCore/             no UIKit or SwiftUI; tested by Tests/run.sh
  ImageGate.swift           file checks + safe downsampling (ImageIO / CoreGraphics)
  TextLayout.swift          OCR boxes → lines, columns, table cells
  ScheduleParser.swift      cells/lines → candidate items with confidence and warnings
  ScheduleItem.swift        the plain struct the UI edits
  DateTimeReader.swift      12/24h, ranges, overnight, regional dates (wraps QuickParse helpers)
```

The OCR step (`Recognizer.swift`, Vision) is a thin adapter. It turns Vision's results into plain `TextBox { text, rect, confidence }` values. Everything after it is pure Swift and can be tested on recorded boxes, so the tests need no real photos.

Concurrency:
- Decoding, OCR and parsing run in a detached `Task` off the main thread.
- One scan at a time, enforced by a single `ScanSession` actor.
- Cancelling uses normal Swift task cancellation. Vision requests are checked between steps.

---

## 3. Screens and flow

**Where you start.** A "Scan a schedule" row at the top of the + (Add anything) sheet, which is where people already go to add things. Optionally, a tile in More too (your call). No unrelated screens change.

1. **Capture.** A sheet with two big choices:
   - **Take Photo:** VisionKit's document camera. It finds the page edges, straightens the page and lets you crop.
   - **Choose from Photos:** the system `PhotosPicker`, filtered to still images. It needs no library permission.
2. **Prepare.** The image with crop handles, Rotate (90°), Replace and Remove. Then "Find schedule".
3. **Analyzing.** A subtle progress view over the image ("Reading the image…", then "Finding times and dates…"), with a Cancel button. The screen stays responsive throughout.
4. **Review.**
   - The image sits at the top. It's collapsible and pinch-to-zoom.
   - Below it, **Extracted Schedule Items** and a line like *"We found 5 potential schedule items. Review and select the ones you would like to add."*
   - Each card has a checkbox, title, date (or the days, for classes), start and end time, category chip, an Edit button, and warnings in orange (*"Date not found"*, *"Looks like a duplicate of Biology, Mon 10 AM"*, *"Overlaps Gym 7–8 AM"*, *"Ends after midnight, check the date"*).
   - Uncertain, incomplete and possible-duplicate items start **unselected**.
   - Swiping a card left removes it.
   - The toolbar has **Select all valid** and **Deselect all**.
   - The bottom Liquid Glass button reads **Add 3 Items to Schedule**. It's disabled at 0 and while saving.
5. **Done.** A success state: *"Added 3 items"* with **View schedule** (opens Today on the first item's day), **Undo import** and **Done**. If anything failed, it says exactly which items, keeps them on the review screen, and offers **Try again**.

Accessibility:
- Every card is one VoiceOver element: "Biology, Monday 10 to 11:15 AM, selected, 1 warning".
- Checkboxes use `.accessibilityAddTraits(.isToggle)`.
- Layouts scale with Dynamic Type, using the same field-box approach as the birthday picker fix.
- Light and dark mode come from the existing `Palette`.
- Haptics: `select` when ticking, `success` on import, `warning` on partial failure.

---

## 4. Text and table recognition

All of it runs on the iPhone.

1. **Image in.** See section 6. One downsampled `CGImage`, at most 2,560 px on the long side, with the orientation applied.
2. **Vision, first choice: `RecognizeDocumentsRequest` (iOS 26).** It returns the document's structure: paragraphs, lists and **tables with rows and cells**, each with text and positions. That's close to what timetables and rota screenshots need.
3. **Vision, fallback: `RecognizeTextRequest`.** Accurate mode, language correction on, and recognition languages from the phone's locale. It gives text lines with bounding boxes. We use it when no table is found, and for the text around a table (titles, "Week of Dec 14").
4. **Our own layout pass (`TextLayout`) on the boxes:**
   - Group boxes into **lines** by vertical overlap.
   - Find **columns** by clustering the left and centre x positions.
   - Detect a **header row** (weekday names or dates across the top) and a **header column** (times or names down the side).
   - Rebuild a grid where Vision didn't give one. Merged cells become cells that span several rows.
5. **Caps.** Stop after 10,000 recognised characters or 2,000 boxes, and tell the person the image has too much text.

Phase 0 (below) is a short trial of steps 2–4 on 20–30 sample images before the real build. It confirms the iOS 26 table output is good enough, and that the fallback works on older-looking screenshots.

---

## 5. Turning text into schedule items

`ScheduleParser` tries layouts in order and keeps the result that explains the most cells:

| Layout | How it's recognised | Becomes |
|---|---|---|
| **Weekly grid** (rota, timetable) | Weekday or date headers across the top, time ranges in the cells (or times down the side with titles in the cells) | One item per filled cell. For a timetable, the same title, time and room on several weekdays merges into **one class with several days**. |
| **List of shifts** | Each line has a date or weekday plus a time range | One event per line |
| **Assignment list / LMS screenshot** | The words "Due", "Deadline", "Submit" plus a date, sometimes a time | A task (or assignment, in phase 2) with a due date. Without a time it stays a date-only deadline. |
| **Exam table** | "Exam / Midterm / Final" plus a date, time and room | An event with the `school` category (an exam row in phase 2) |
| **Single appointment / flyer** | One date, one time, optionally a place | One event |

Date and time reading (`DateTimeReader`):
- **Times:** `9`, `9am`, `9:30 a.m.`, `21:30`, `0930`, ranges `9–5`, `9:00 - 17:30`, `10a–2p`.
- **Ambiguous ranges** like `9–5` are read as 9 AM–5 PM only when that's the only sensible reading. Otherwise the item gets a warning.
- **Overnight:** an end time earlier than the start (`22:00–06:00`) ends the next day. The card is flagged so you can confirm it.
- **Dates:** `Dec 14`, `14 Dec`, `12/14`, `14/12`, `2026-12-14`, `Mon 14`.
- **Day and month order** follows the phone's region setting. When a date could be read either way (`03/04`), the item is flagged instead of guessed.
- **Missing year:** we use the year that puts the date nearest to today, within the next 11 months, and flag it if it's more than 6 months away.
- **Weekday only** (timetables): the class repeats weekly from the next matching day. No end date is invented.
- **Time zones:** saved as local wall-clock times, the same as the rest of DayBoard. If the image names a zone different from the phone's (`EST`), the item gets a warning and isn't converted.

Never invent anything:
- Each field records whether it was **found** or **missing**. Missing fields stay empty.
- An item missing a date (and with no weekday) or a start time (for events) is **incomplete**. It starts unselected, and the button won't count it until it's fixed.
- Confidence comes from Vision's text confidence plus how well the item fits the layout. Low confidence starts unselected with a "Check this" warning.
- **Repeats** are only suggested when the grid shows the same item on several weekdays. The card shows "Every Mon & Wed" as a choice you can switch off. An image of a single week stays one-off unless you turn on Repeat weekly.

Categories:
- Shift or work words → `work`
- Class or course codes (`CS 210`, `BIO 101`) → `school` (or a class in School)
- Appointment, doctor or dentist → `appointment`
- Due or deadline → `deadline`
- Anything else → `other`, and you can always change it.

---

## 6. Security threat model

| Threat | Protection |
|---|---|
| Images or text leaving the phone | No upload code exists in this feature. The image only ever lives in memory as a `CGImage`. Nothing is written to disk or the photo library. No storage bucket, no new endpoint, no analytics or crash-report fields. Only the rows you approve are sent, through the existing inserts. |
| Malicious or oversized files (decompression bombs, malformed metadata, disguised videos, animated or vector images, archives, PDFs) | `ImageGate` runs these checks before anything is fully decoded: ① the file is at most 10 MB; ② the **file signature** is JPEG (`FF D8 FF`), PNG (`89 50 4E 47…`) or HEIC (`ftyp` box with `heic/heix/mif1`), and anything else is rejected; ③ `CGImageSourceGetType` agrees with the signature; ④ `CGImageSourceGetCount == 1`, which rejects animations; ⑤ width × height is at most 20 MP, read from the image properties **without decoding**; ⑥ the image is decoded only through `CGImageSourceCreateThumbnailAtIndex` with a 2,560 px maximum, so it never sits in memory at full size. Any failure gives a friendly "This image can't be used" message. |
| Memory exhaustion, freezes, repeated scanning | Single scan session; the work runs off the main thread with a 30-second time limit; the text cap; a new scan starts only after the last one finished or was cancelled; image buffers are released on finish, cancel or dismiss; tested under Instruments on the oldest iOS 26 iPhone we can get. |
| Text in the image treated as instructions (prompt injection, script injection) | No AI model reads the text, so instructions in it have no effect. Text is only ever shown in SwiftUI `Text` (never a web view or HTML); links aren't detected or opened; nothing is run. |
| Bad values saved | Validation before saving: title 1–200 characters after trimming (the server allows 500), location ≤ 200, description ≤ 2,000; control and invisible characters removed; real calendar dates only; times 00:00–23:59; end after start (or overnight, confirmed); length between 5 minutes and 24 hours; at most 50 items per import. The server limits stay the real backstop. |
| Writing to another person's account | Rows never carry a `user_id` from the UI. `Backend.insert` adds your own, and row-level security plus the ownership triggers enforce it on the server. |
| Duplicates from double taps or network retries | The button locks while saving. Each item gets an id made on the phone (a UUID) before the first try. A retry sends **the same ids**, so the database's primary key turns a repeat into "already saved" instead of a second copy. |
| Getting around limits with bulk imports | Imports are ordinary inserts, so the existing per-account row limits, text limits and row-level security all apply. See section 8 for one small, known gap. |
| Private details in logs | No `print`/`os_log` of recognised text or item contents; only counts and error types. |
| Inappropriate images | Nothing is stored or shared, so the feature can't spread an image. We **don't** claim to detect inappropriate images. A picture with no schedule just gets *"No schedule information was found. Please try a clearer picture of a schedule, timetable, or appointment."* |

---

## 7. Frameworks and dependencies

Apple only, and nothing new to install:
- SwiftUI, PhotosUI (`PhotosPicker`), VisionKit (`VNDocumentCameraViewController`), Vision (`RecognizeDocumentsRequest`, `RecognizeTextRequest`), ImageIO and CoreGraphics, Foundation (`NSDataDetector`, `Regex`, `Calendar`).
- One new Info.plist key: `NSCameraUsageDescription` = "DayBoard uses the camera to scan a schedule. The photo stays on your iPhone."
- No AI or cloud services.
- Apple's on-device Foundation Models (iOS 26, Apple Intelligence iPhones only) could later help name items or read messy flyers. It's left out of this plan. If you want it, it would come later, off by default, and only as a suggestion you review.

---

## 8. Database changes

**None are needed for phases 0–2.** Everything goes through the existing tables, row-level security and limits.

Things to know:
- **Ids made on the phone.** Inserts would include an `id` made on the phone. Postgres accepts that today, and row-level security still checks `user_id`. This is how retries avoid duplicates. Guest mode needs a one-line change so `GuestStore` keeps a given id.
- **Saving in one request.** Each table's items go in **one insert request** (one transaction), so a table's batch is saved completely or not at all. If events save and classes fail, the screen says exactly that.
- **Small known gap.** The per-account row-limit check counts rows and then inserts, so two imports running at the very same moment could each go up to 50 rows past a 5,000-row limit. The app only allows one import at a time, so this needs a modified client and only adds 50 rows. Closing it fully would need a database lock in `enforce_row_limit`. I **don't** recommend changing it now. I can prepare it as a separate migration if you want, and wouldn't apply it without your approval.
- **No new rate limit.** Normal + sheet inserts don't have one either, and the row limits already cap the total. Adding one would affect web and Android too.
- **Not using `source`.** As noted in section 1, that column makes items Canvas-style "hidden instead of deleted".

---

## 9. Running costs

About **$0**:
- Recognition runs on the phone.
- No servers, storage or paid APIs.
- Supabase only sees the same small inserts as adding items by hand (up to 50 rows per import).

---

## 10. Known limitations

- Handwriting, low light, glare, heavy blur and very small text will recognise poorly. The review screen is the safety net.
- Complicated layouts (merged cells across several days, colour-coded rotas where the colour carries the meaning, legends like "E = early shift") need follow-up work. Colour isn't read in phase 1.
- Images of a single week can't tell whether a schedule repeats. The person decides.
- The year and time zone are guessed only within the rules above, and are flagged when unsure.
- PDFs and multi-page scans aren't supported in the first release.
- Recognition quality depends on the language; it's best for English and other Latin-script languages first.
- Saving needs a connection when signed in. You can scan and review offline. If saving fails, the items stay on screen to retry. There's no background queue, so the data isn't stored on the phone.

---

## 11. Performance

- Downsampling to 2,560 px keeps memory around 25 MB for the image, whatever the original size.
- Vision runs on the Neural Engine. The goal is under 2 seconds for a typical screenshot on a recent iPhone and under 5 seconds on the oldest iOS 26 phones, measured in Phase 0.
- Parsing is fast and simple: hundreds of boxes, not thousands.
- One scan at a time, with no background work and no repeated processing. Results are kept until you leave the review screen.

---

## 12. Testing

**Logic tests** (extend `Tests/run.sh`; no device or network needed):
- Parser tests run on **recorded text boxes** (small JSON files with made-up content, no personal data). They cover rotas, timetables, assignment lists, exams, appointments, 12/24h, regional dates, overnight shifts, missing dates and times, repeats, ambiguous dates, and too much text.
- `ImageGate` tests on generated files: an oversized file, 20 MP+ dimensions, a fake signature (an MP4 renamed `.jpg`), an animated GIF, SVG, ZIP, PDF, a truncated JPEG, and huge metadata.

**Recognition tests** (simulator): a folder of made-up sample images (rota, timetable, LMS-style list, appointment email, flyer, blurry, rotated, no schedule). We check how many items are found, against an expected list.

**UI tests** (simulator, guest mode with made-up data, like the widget test):
- Select and deselect, select all and deselect all, edit, remove, cancel during analysis.
- Duplicate and conflict warnings, the button count, a successful import, undo.
- Network loss during save, and a double-tap on Add.

**Security tests:**
- **No network during the scan:** checked with a network log (only the final inserts appear).
- **Nothing written to disk:** checked in the app folder.
- **No text in logs.**
- **Server-side tests** (ownership manipulation, limit bypass, concurrent imports, overlong values) run against a **Supabase branch or local Supabase, never production**. A branch has a small hourly cost; local Supabase is free but needs Docker. You choose.

---

## 13. Effort

| Part | Size |
|---|---|
| Phase 0: recognition trial | Small, 1–2 sessions |
| Image capture, prepare, `ImageGate` | Medium |
| Layout and parser for rotas and timetables | **Large**: this is the core and needs the most tests |
| Review screen, editing, warnings | Medium–large |
| Import, duplicates, conflicts, undo, retries | Medium |
| Tests and polish | Medium |

Overall: a large feature. Rotas and timetables first.

---

## 14. Phases

| Phase | Includes | Ends with |
|---|---|---|
| **0. Trial** | Vision document and table recognition on made-up sample rotas and timetables, timing on the simulator | A short report: what Vision gets right, where the fallback is needed. **No app changes merged.** |
| **1. Rotas and timetables** | Entry in the + sheet, camera and Photos, crop and rotate, `ImageGate`, recognition, weekly-grid and shift-list parsing, review cards, edit, select, Add N Items, duplicates and conflicts, undo, retries, guest support; events, plus classes in the School `courses` table | A full test pass, then you approve before commit and push. |
| **2. More kinds of documents** | Assignment lists (tasks or assignments), exam tables (exams), appointment confirmations, flyers, printed month calendars | Tests, then approval. |
| **3. Polish (optional)** | Colour-coded rotas, shift-code legends, Foundation Models suggestions (off by default), More tile | Only if you want it. |

---

## Decisions for you

1. **Entry point:** + sheet only (recommended), or also a More tile?
2. **Timetable classes:** save them as **classes in School** (`courses` table, recommended, since that's how Today already shows classes), or as weekly repeating **events**?
3. **Deadlines in phase 1:** keep phase 1 to rotas and timetables (recommended), or include assignment deadlines (as tasks) now?
4. **Server-side testing:** a Supabase branch (small hourly cost) or local Supabase (free, needs Docker)?
5. **Row-limit lock:** leave it as is (recommended), or prepare a separate migration for you to review?
