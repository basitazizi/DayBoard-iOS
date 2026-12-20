# Smart Scan: matching engine (design, for approval)

Smart Scan compares what it read against what's already on your board before showing anything. It runs on the phone, uses only your own data, and changes nothing until you confirm.

## 1. Where it sits

```
picture → Vision → ScheduleParser → ScanMatcher → review (4 groups) → you confirm → save / update
                                       ↑
                              BoardSnapshot (your data, read locally)
                              + your saved course aliases
```

- **`ScanMatcher`** is a new file in `Scan/Core/`. It is plain Swift with no UI and no network, so it can be tested on its own like the parser.
- **`BoardSnapshot`** is a copy of what `DataStore` already has in memory: courses, assignments (Canvas ones too, hidden ones included), exams, events (with repeats), and tasks. Building it sends no requests and reads nothing the app couldn't already show you.

## 2. Getting text ready to compare

| Step | Example |
|---|---|
| Lower case, strip accents, fold whitespace and punctuation | `"Comp. Org — Lab #2"` → `"comp org lab 2"` |
| One canonical course code | `CS250`, `CS 250`, `cs-250`, `CS_250` → `CS250` |
| OCR fixes, **only in the number part of a code** | `CS 25O` → `CS250`; `MATH 22l` → `MATH221` |
| Drop filler words | "the", "intro to" → "introduction", "&" → "and" |
| Keep numbers as their own tokens | `Quiz 3` keeps the `3` (see §4) |

## 3. Recognising courses

Each candidate course gets the **strongest** signal that applies:

| Signal | Strength |
|---|---|
| A course name you confirmed before (your alias) | Certain |
| Same canonical code (`CS250` = `CS 250`) | Strong |
| Same full name, after the clean-up above | Strong |
| Abbreviation: each word is the start of a course word, in order (`Comp Org` → Computer Organization), or initials (`CO`) only when the page also shows the code | Medium |
| Fuzzy: word-set similarity (Jaro–Winkler) ≥ 0.88 | Medium |
| Position on the page: items under a course heading, or in that course's row or column of a grid, take that course | Adds to the above; never matches on its own |

**How a decision is made:**
- **Confident:** one course is Strong or Certain, and no other course comes close. The item is linked and shows that course's colour.
- **Ambiguous:** two or more courses are close (two "Calculus" courses, say), or the code points one way and the name the other. It goes to **Needs Review** with a "Which course?" picker. It is never guessed.
- **No match:** for a timetable class, it's offered as a new course. For an assignment or exam, it's offered unlinked or with a course you pick. A course is never created silently.

## 4. Spotting duplicates

**What has to agree depends on the kind of item. A matching title alone is never enough.**

| Kind | Counts as already added when… |
|---|---|
| Assignment | Same course (or both have none), similar title (≥ 0.85) and the same due date |
| Exam | Same course, same exam type (midterm, final, quiz N) and the same date |
| Event | Same date, start time within 10 minutes, and a similar title or the same end time. Repeating events are checked on the day they actually fall on. |
| Class | Same course, an overlapping weekday and the same start time |

**Rules that keep look-alikes apart:**
- **Different numbers never match:** `Quiz 3` ≠ `Quiz 4`, `Lab 2` ≠ `Lab 3`, `Part 1` ≠ `Part 2`.
- **Different kinds never match:** an exam is never a duplicate of an assignment, even with the same name.
- **Canvas:** a scanned assignment is compared with Canvas imports too, **including ones you hid**. A hidden Canvas item counts as Already Added, so a scan won't bring back something you hid.
- **One scan:** the same item read twice in one scan is shown once.

## 5. Spotting changes

Sometimes an item clearly matches an existing one (same course, same kind, same number, similar title) but one detail differs: the date, time, room or location. It then becomes a **Possible Update**, shown side by side:

```
Lab 3 · CS 250                         Possible update
  Due     Fri, Mar 6 11:59 PM   →   Mon, Mar 9 11:59 PM
  [Update existing]  [Keep existing]  [Skip]  [Add as separate]
```

- **Keep existing** is the default. Nothing changes unless you pick **Update existing** and press the bottom button.
- **Update existing** goes through the app's existing update path. For a Canvas item, that path marks the field as edited by you (`edited_fields`, the same rule as the web app). The next Canvas sync then keeps your change instead of reverting it. The Canvas source columns (`source`, `external_id`, …) are never touched.
- **Undo import** also undoes updates, by putting back the old values it saved.

## 6. Groups, confidence and the bottom button

Each item gets four separate ratings, each **high, medium or low**: reading (OCR), parsing, course link and duplicate check. These drive the grouping. They are shown in plain words ("Course guessed from the heading", "Hard to read"), never as percentages, so nothing looks more certain than it is.

| Group | Ticked by default | What pressing the button does |
|---|---|---|
| **New Items** (everything high) | Yes | Adds them |
| **Possible Updates** | No; choose an action | Applies only the actions you chose |
| **Needs Review** (any rating low, a course to pick, a missing field) | No, and it can't be ticked until fixed | Adds it once you've fixed and ticked it |
| **Already Added** | No, and it can't be ticked | Nothing. "Add as separate" is there if it really is a different item. |

The button says exactly what will happen, for example **"Add 4 · Update 1"**. It is disabled when nothing is chosen.

## 7. Learning from your corrections

- **When an alias is saved:** you pick a course for a name it couldn't match ("Comp Org" → CS 250 Computer Organization), or you change a course it linked. Smart Scan then remembers that name for that course.
- **Where it's kept:** on the phone only, in a file per account (`scan-aliases-<user>.json`, or a separate one for guest mode). It is never uploaded or shared, and it isn't used to train anything.
- **Changing them:** a **Settings → Smart Scan → Course names** list shows each saved name, where you can delete it or link it to a different course.
- **Trade-off:** aliases don't follow you to another device. Syncing them would need a new database table, which I'd only add with your approval. Phones-only is the recommended start.

## 8. Phase 2 kinds, built on this engine

- **Assignment lists:** "Due" or "Deadline" plus a date. These save to `assignments` with `course_id` (no `source`), using the same reminder defaults as adding one by hand.
- **Exam tables:** midterm, final or quiz rows. These save to `exams` with `course_id`.
- **Course headings:** items under "CS 250 — Computer Organization" all take that course.
- **Appointments, flyers, month calendars:** these save as events.

## 9. How accuracy is tested

- **A made-up board:** about 12 courses, including two Calculus courses, CS250 with a "Comp Org" alias, Canvas assignments (one hidden), exams and repeating events.
- **About 50 labelled scan cases**, each stating the expected group and course. They include:
  - `CS250`, `CS 250`, `Computer Organization` and `Comp Org`, which are all the same course
  - `Quiz 3` against an existing `Quiz 4`, which is new and not a duplicate
  - a Canvas deadline that moved, which should be a Possible Update
  - a hidden Canvas item, which should be Already Added
  - two courses named "Calculus", which should go to Needs Review
  - the same name used as an exam and as an assignment, which are kept apart
  - OCR mistakes in codes
- **Targets, run on every test pass:**
  - **"Already Added" must be right every time** in the labelled set, because a wrong one would hide a real item.
  - **Course links marked confident must be right every time.** When unsure, the engine should choose Needs Review over a wrong match.
  - The script reports the counts for every group, so changes can be compared.
- **Live check** in the simulator, in guest mode, with made-up pictures, as in Phase 1.

## 10. What doesn't change

- **No database changes.**
- **Your data stays in your account:** row-level security, ownership checks and row limits stay exactly as they are.
- **Nothing reaches an outside service:** no network calls, no AI services, no image uploads.
- **Nothing is created, changed or deleted without the bottom button.**
