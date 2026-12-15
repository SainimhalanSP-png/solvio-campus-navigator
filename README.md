# Solvio

A self-hosted campus app for any school, college or university. It covers maps and indoor directions, timetables, academics, community and study tools. Your institution runs both the server and the database. It uses no third-party backend.

## What's in it

- **Getting around**
  - Turn-by-turn walking directions across buildings and floors, with route alternatives (fastest, step-free, least outdoor).
  - A real street map (OpenStreetMap) with your live GPS position, walking directions, distance and arrival time, and automatic re-routing. The campus paths and places are imported once into your own database.
  - Every building's exact outline, real doors, places inside buildings and mapped rooms. Tap a building to pick it.
  - A real 3D campus: buildings raised to their heights, with your route and position. Turn, tilt and zoom.
  - A* routing to the nearest door, starting from your exact spot, with Kalman-smoothed GPS.
  - QR checkpoints for exact position indoors, where GPS can't be trusted.
  - 91,722 real universities and colleges, found by country and state. Each one appears on Solvio once its own admin sets it up.
  - Nearby places and empty rooms.
  - Favourites, recent places and saved routes.
  - Live reports of blocked paths and broken lifts.
- **Students**: their own dashboard with the next class and room changes, plus:
  - SGPA/CGPA and credits;
  - attendance with a what-if planner, and grade prediction;
  - exam countdown, coursework and a timetable (day, week and month views).
- **Teachers**: their own dashboard with today's classes and pending attendance, plus:
  - one-tap attendance and marks entry;
  - assessments and coursework;
  - announcements, room changes, cancellations and extra classes.
- **Admins**: institution settings, join codes, courses and enrolment, lift maintenance, QR checkpoints, safety alerts and transport notices.
  - Protected by proof of ownership (DNS or website), 2-step sign-in, shorter sessions, lock-outs and an activity log.
  - Any institution, listed or not, can be set up; every detail is required.
- **Community**:
  - a moderated feed with polls and anonymous posts;
  - class, department, project and club groups with chat and file sharing;
  - events with RSVP and directions;
  - clubs;
  - lost & found with photos, verification questions and private claim chats.
- **Campus**: a crowd heatmap, campus buses from the timetable, and an emergency and safety centre.
- **Productivity**:
  - tasks, notes and a file locker with on-server summaries;
  - a focus timer (Pomodoro, focus mode and stats) and habits;
  - a daily briefing, reminders and a calendar feed.
- **Notifications while the app is closed**, with no Firebase: a background check on Android, instant alerts through ntfy (UnifiedPush), and Apple's push service on iPhone, all sent by your own server.
- **Profile pictures** are generated (professional portraits) or initials, as each institution chooses. Nobody uploads photos.
- **Universal search** for rooms ("Room 302"), buildings and codes ("Block 2", "SCI"), "nearest ATM", "places to eat", "my next class" and app sections.
  - Copes with typos and synonyms ("libary", "loo", "canteen") and offers "Did you mean …?".
  - Recent searches, suggestions, and filters for floor, category and step-free access.
  - Results show walking time and distance.
  - When nothing matches it suggests alternatives and offers to clear filters.
- **Camera navigation (AR)** with Google ARCore, on the phone only (no cloud).
  - The route is drawn on the real floor and stays pinned in place as you walk: a path, moving chevrons, up/down markers at stairs and lifts, and the destination pin.
  - ARCore tracks the phone's movement to within centimetres. Pointing the camera at a Solvio QR sign locks that movement onto the campus map: ARCore measures the sign on the wall, and the server knows where the sign is and which way it faces. Each further sign corrects drift.
  - Steps advance on their own as you walk, and it tells you if you've left the route.
  - Phones without ARCore (and iPhones, for now) get simpler camera arrows that follow the route's turns.
- **Meaningful states**: every empty, loading and error screen says why and what to do. Examples:
  - no route explains closures, step-free settings or a missing walkway;
  - an empty inbox checks the notification permission;
  - an empty timetable or attendance explains how it gets filled.
  - When the server can't be reached, a strip says the map is a copy saved on this phone and from when. "Where your data comes from" explains live, saved on this phone and nothing saved.
- **Accessibility**:
  - the phone's text size times the in-app size;
  - high contrast (also follows the phone's setting);
  - larger touch targets;
  - status shown by icon as well as colour;
  - screen-reader labels on every icon button, progress ring and meter;
  - keyboard shortcuts (Ctrl+K search, Alt+1…5 tabs; Tab moves in reading order);
  - times follow the phone's 12/24-hour setting.
  - The app is in English only.
- **Personal space** (accounts not tied to an institution) has its own look and five sections:
  - **Home**: daily goals, focus time, today's priorities, and widgets you choose and reorder.
  - **Learn**:
    - academic command centre (SGPA/CGPA, credits towards the degree, exams, coursework);
    - what-if GPA simulator, progress timeline with targets, syllabus mastery (Not started → Mastered), revision scheduler;
    - assignments, backlogs, 4/5/10-point or custom grading;
    - flashcards with spaced repetition (SM-2), practice exams with timer, flags and review, mistake notebook;
    - library with bookmarks, formulas, vocabulary, coding practice, certificates and online courses.
  - **Plan**:
    - suggested day plan (time blocking around classes, meals and breaks);
    - tasks and calendar, focus timer, habits with 7/30/90-day challenges, life goals with milestones;
    - journal with mood, tags, search and private attachments;
    - expenses with budgets and monthly reports;
    - productivity insights.
  - **Workspace**:
    - notes and files;
    - projects;
    - a knowledge graph linking subjects, notes, concepts, books and projects;
    - an encrypted document vault: files and their names are encrypted on the phone (AES-256-GCM, PBKDF2-SHA256 600k, via BoringSSL) before upload, so the server can't read them (spec in SETUP.md §8c-1);
    - notes with `[[links]]` to other notes, backlinks, and links kept when a note is renamed;
    - a reading tracker: reading sessions, pace, an estimated finish date, and highlights with page and note;
    - one search across notes, tasks, files, courses, projects, flashcards, journal, library, goals and more.
  - **Plan** extras: smart rescheduling (missed blocks and overdue tasks get the earliest free time this week, around classes) and a weekly review (the week's numbers, four questions, a rating, and next week's priorities as tasks).
  - **Profile**: grading, preferences, privacy, analytics, and complete encrypted backups (on your own server or as a file) to restore on another device (SETUP.md §8c-2).

Students and teachers get separate dashboards, and the server keeps their data apart. See SETUP.md §8.

## Layout

```
backend/   Spring Boot 3.5 · Java 21 · H2 (dev) / PostgreSQL (prod) · JWT · WebSocket
app/       Flutter · Riverpod · runs on web, Android, iOS
```

Start with **[SETUP.md](SETUP.md)**. It covers running both parts, the real institution list, the test-only demo profile, setting up your own campus and its real map and the known limits.

## License

Released under the [MIT License](LICENSE).
