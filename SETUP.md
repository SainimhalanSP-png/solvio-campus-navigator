# Solvio: setup

Solvio has two parts, and both are yours to host:

- `backend/` is a Spring Boot 3.5 server. It is the API, the auth, the realtime socket and the file store, with its own database. It uses no Firebase, Supabase or other hosted backend.
- `app/` is the Flutter app (package `solvio`). It runs on web, Android and iOS and talks only to your server.

## Requirements

- JDK 21 or newer.
- Flutter 3.38 or newer. This was built and tested with Flutter 3.50.3 / Dart 3.14.3.
- Python 3, only if you want to run the smoke test.

## 1. Run the server

```bash
cd backend
./mvnw -q -DskipTests package
java -jar target/navigator-backend-1.0.0.jar
```

- The server listens on `http://localhost:8080`. The API is under `/api/v1` and the WebSocket is at `/ws`.
- **Development** uses an H2 file database in `backend/data/` (`quad.mv.db`). Data survives restarts. Delete `backend/data/` to start from scratch.
- **Real institutions, no sample data.** On first start the server loads 91,722 real universities and colleges in 212 countries into its own database (about 10 seconds, once). Each has its country, its state or province where known (76,064 of them), its website, its campus location and its email domains where known. People, courses and campus content come only from each institution's own admin. Nothing is fictional.
  - The list comes from **Wikidata** (CC0), the **Hipo university domains list** (MIT) and **Natural Earth** boundaries (public domain). It is stored in `backend/src/main/resources/catalog/institutions.json.gz`.
  - To refresh it, run `python -I scripts/import_universities.py <empty work folder>` (two queries; about a minute), then rebuild. On the next start, new institutions are added, and listed ones that nobody has set up yet are updated.
  - A listed institution shows as **Not on Solvio yet** until someone from it sets it up (see section 4). Nobody can sign in to it before then.
- **Test data is separate.** The fictional Northfield campus that the automated checks use exists only with the `demo` profile, in its own database (`backend/data-demo/`):
  ```bash
  java -jar target/navigator-backend-1.0.0.jar --spring.profiles.active=demo
  ```
  A normal or production start never creates it.
- **Token secret.** Session tokens are signed with `CAMPUS_JWT_SECRET`. If you don't set it, a random secret is created once and kept in `backend/data/token.secret`.
- **Windows.** If your user folder has a space in it, the server moves Java's Unix-socket temp folder somewhere safe on its own (see `CampusApplication`). You don't need to do anything.

### Production

Run the server with PostgreSQL:

```bash
export DB_HOST=... DB_NAME=solvio DB_USER=... DB_PASSWORD=... CAMPUS_JWT_SECRET=<long random string>
java -jar target/navigator-backend-1.0.0.jar --spring.profiles.active=prod
```

- The `prod` profile loads the same real institution list and never creates test data.
- Put the server behind HTTPS, for example a reverse proxy such as Caddy or nginx. Forward `/ws` as a WebSocket.

## 2. Run the app

```bash
cd app
flutter pub get
flutter run -d chrome                     # web
flutter run                               # Android emulator: reaches your PC at 10.0.2.2:8080 by default
flutter run --dart-define=API_BASE_URL=https://solvio.your-college.edu   # point at a real server
```

- People can also change the server address on the first screen ("Server address").
- `flutter build web` produces `app/build/web`. You can serve that folder from any static host or from the same reverse proxy.

## 3. Test accounts (`demo` profile only)

These exist only when the server runs with `--spring.profiles.active=demo`, in the separate `data-demo` database. All of them use the password `demo1234`.

On the first screen, choose **With my institution** and then **Demo → Demo Region → Northfield Institute of Technology** for the first five accounts. Choose **For personal use** for the last one.

| Role | Email | What to look at |
|---|---|---|
| Student | `student@demo.edu` (Alex Morgan) | Student home, Academics (CGPA, attendance what-if, grade planner), Planner, Community |
| Student | `student2@demo.edu` | A second student, to check that private data stays private |
| Teacher | `teacher@demo.edu` (Dr. Maya Okafor) | Teacher home, Classes, taking attendance, entering marks, room changes |
| Teacher | `arjun.mehta@demo.edu` | A teacher who does not teach Maya's courses |
| Admin | `admin@demo.edu` | Institution settings (incl. sign-in rules), Add people, courses, map (lifts, QR checkpoints), alerts |
| Personal | `personal@demo.edu` (Sam Rivera) | The personal side: own courses over three semesters, marks, GPA/CGPA, attendance, weekly classes, tools. No institution content |

Northfield only accepts `@demo.edu` emails. An admin can switch it to sign-in by student/staff ID under *Institution settings*.

Join codes for creating new accounts on the demo campus:

- Students: `S-NORTH-2026`. Optional, because student sign-up is open.
- Teachers: `T-NORTH-STAFF`. Always required.

An admin can rotate both codes from the Overview tab.

These credentials exist only in the demo seed. Don't use the demo campus for real people.

## 4. Set up your own institution

1. On the first screen, pick **With my institution**, then your country and state, and find your institution. It shows **Not on Solvio yet**. Tap it and choose **I manage IT or administration here**. What the public record knows (name, country, state, website, location, email domains) is filled in.
   - **Every detail is required**, for listed and unlisted institutions alike: type, full and short name, website, country, state, city, street address, time zone, campus location (coordinates, or *Use where I'm standing*) and map size, sign-in method, email domains, whether students can join with a code, profile picture style, grading scale (4, 5 or 10 points), minimum attendance, credits for a degree, current term with start and end dates, and your admin details. The server checks all of it, not just the app.
   - If your institution isn't listed, use **Not listed?** at the top of the picker and enter all of it by hand. A name that's already listed in the same country, or an email domain another institution already uses on Solvio, is refused.
   - The admin email must be on one of the institution's email domains.
   - The campus map (paths, buildings, doors) loads from OpenStreetMap in the background straight after set-up.
   - **Proving it's yours.** A new institution is locked to everyone but its admins until the admin proves they run it: under *Overview → Verify*, add the shown `solvio-verification=…` value as a DNS TXT record on the email domain, **or** publish it at `https://<website>/.well-known/solvio-verification.txt`, then tap *Check now*. Until then students and teachers can't join or sign in. People who create their own accounts confirm their email with a 6-digit code, which needs email set up (see *Email for verification codes* below).
   - **Sign-in rule:** either *institution email*, limited to your email domains (e.g. `example.edu`), or *student/staff ID*. Admins can always sign in with their own email.
   - Students find you by choosing your country, then your state or region, so fill those in.
2. **People.** Under *Add people*, the admin enters students and teachers one by one, or pastes a list (name, email, ID, department, year). Each gets a temporary password to hand over privately; they must choose their own at first sign-in. Join codes still work for people creating their own accounts, but only with an institution email.
3. **Map.** Go to *Campus map → Real map from OpenStreetMap*. Check the campus location, or tap *Use where I'm standing*. Pick the area to cover (700 m by default), then tap **Import campus map**.
   - The server downloads from OpenStreetMap once, through the Overpass API, and stores in your database:
     - footpaths, steps and campus roads, as the walking graph;
     - **every building's exact outline**, with its height (from `height`, or floors × 3.2 m, or an estimate by building type, which the 3D view shows paler);
     - **real doors** (`entrance=*` nodes). Routes to a building end at whichever of its doors is quickest to reach. A building with no mapped door gets the side nearest a path, and its page says so;
     - amenities: a café or toilet *inside* a building is reached through that building's door, not through a wall;
     - mapped indoor rooms (`indoor=room` with `ref`/`level`), searchable by room number and floor.
   - Students' phones never talk to Overpass. If one Overpass server is busy, the next one in `campus.map.overpass-url` (comma-separated) is tried.
   - Students then get a real street map with their live GPS position, walking directions, distance and arrival time, and automatic re-routing.
   - If paths, buildings, doors (`entrance=main`, `entrance=yes`) or heights (`building:levels`) are missing, add them on openstreetmap.org (they're then there for everyone) and import again. Re-importing replaces only the earlier import. How exact the map is depends on how well your campus is mapped there: in a test on one large campus, OSM had 212 building outlines, but doors for only one building and heights for 15.
   - **Map pictures (tiles)** come from OpenStreetMap's public tile servers by default. Their usage policy allows light use; for a large deployment, run your own tile server or use a tile provider and set `campus.map.tile-url` (and `campus.map.tile-attribution`). Set `campus.map.overpass-url` to use another Overpass server.
   - Indoor rooms, floors and lifts aren't in OpenStreetMap for most campuses. Add them with the admin API, as the admin account (`x` = metres east, `y` = metres south of the campus location):

   | Call | Body |
   |---|---|
   | `POST /api/v1/admin/nodes` | `{id, kind: place\|elevator\|stairs\|entrance\|ramp, label, building, floor, x, y}` (`x`/`y` in metres on your site plan) |
   | `POST /api/v1/admin/edges` | `{fromId, toId, type: corridor\|stairs\|elevator\|ramp\|outdoor, distanceMeters, wheelchairAccessible, steep}` |
   | `POST /api/v1/admin/pois` | `{id, name, category, building, buildingCode, floor, roomNumber, nodeId, accessibleRestroom, capacity, openingHours}` |

   - Categories are: classroom, lab, block, food, restroom, atm, firstAid, library, printing, parking, busStop, amenity, water, studySpace, office, auditorium, sports, shop.
   - `DemoSeeder.java` (test data) is a worked example of an indoor graph.
4. **Positioning.** In the app, go to *Campus map → QR checkpoints* and add a checkpoint at each entrance, lift lobby and stair landing. Print each code as a QR sign. Scanning one puts a person on the map, floor included, to within a few metres.
5. **Courses and timetables.** Teachers are added under *Add people*, or sign up with the teacher code. Then go to *Courses & people*: create courses, assign a teacher, enrol students and add weekly classes. Teachers handle attendance, marks, coursework, announcements and room changes themselves.
6. Add transport routes and emergency contacts with `POST /api/v1/admin/transport/routes` and `POST /api/v1/admin/emergency/contacts`. Post notices and safety alerts from the app.

## 5. Admin security

- **The server, not the app, decides who is an admin.** `/admin/**` answers 403 to anyone else, whatever the app shows.
- **Proof of ownership** before anyone else can join (see §4).
- **2-step sign-in** (Manage → *2-step sign-in*) with any authenticator app (TOTP, RFC 6238). Once it's on, the password alone isn't enough; a code can't be used twice. Turning it on signs out every other session; turning it off needs both the password and a code. Admins without it see a reminder on their Overview.
- **Shorter admin sessions:** admin sign-ins last 12 hours (`campus.auth.admin-token-hours`); other accounts 30 days.
- **Lock-outs:** 8 wrong passwords or codes for one account, or 30 from one network address, block further tries for 15 minutes.
- **Admin activity log** (Manage → *Admin activity*): every change in the admin area, with who, what, when and from which address.

## 6. Notifications while the app is closed

No Firebase or other push company is involved.

- **Android, always on:** a background job asks your server about every 15 minutes (`GET /api/v1/me/notifications/new`) and shows anything new as a normal notification. Android picks the exact time to save battery. The job is plain Android code (`InboxWorker.kt`) and doesn't start Flutter, so it can never freeze the open app. It checks whichever space (institution or personal) is open on the phone and never repeats a notification.
- **Android, instant (optional):** under *Settings → When Solvio is closed*, people with a UnifiedPush app such as **ntfy** turn on instant alerts. The server then POSTs a content-free "check your inbox" signal to the phone's push address the moment something arrives, and the phone fetches the details from your server. Push addresses must be public `https://` addresses (the server refuses its own network). For full independence, run your own ntfy server and point the ntfy app at it.
- **iPhone:** only Apple's push service can wake an iPhone. Create an APNs key (.p8) in your Apple Developer account and set:
  ```yaml
  campus.push.apns.key-file: /path/AuthKey_XXXXXXXXXX.p8
  campus.push.apns.key-id: XXXXXXXXXX
  campus.push.apns.team-id: YYYYYYYYYY
  campus.push.apns.topic: app.solvio.campus      # the app's bundle ID
  campus.push.apns.production: true                # false for Xcode development builds
  ```
  In Xcode, turn on *Signing & Capabilities → Push Notifications* (it uses `ios/Runner/Runner.entitlements`). The server sends to Apple directly over HTTP/2.
- **Web:** browsers can't do this for a closed tab; the inbox and live updates cover it while it's open.

## 7. Profile pictures, email codes and two spaces

**Profile pictures.** Everyone appears as the first two letters of their name until they add a photo of their own (*Profile → Add a photo*). Photos are JPEG, PNG or WebP, at most 1.5 MB (the app compresses them first), stored in your database, and shown only to the person and to others at the same institution. Personal-space photos are seen only by their owner. *Remove photo* deletes it. Clubs, groups and institutions always use initials.

**Email codes.** A new account (institution sign-up or personal space) must enter a 6-digit code sent to its email before it can use anything. Codes last 10 minutes, allow 5 tries, and can be resent every 45 seconds. Accounts created by an admin import aren't asked. The server sends the mail itself over SMTP (no email company SDK). Set these on the server:

```bash
export SOLVIO_MAIL_HOST=smtp.yourprovider.com   # any SMTP server: your institution's, Gmail with an app password, etc.
export SOLVIO_MAIL_PORT=587                      # 587 = STARTTLS, 465 = TLS
export SOLVIO_MAIL_USERNAME=...
export SOLVIO_MAIL_PASSWORD=...
export SOLVIO_MAIL_FROM="Solvio <no-reply@yourdomain>"
```

Until these are set, the real server refuses new sign-ups with "This server can't send email yet", so nobody gets in unverified. The `demo` profile doesn't send mail: it writes each code to the server log as `[test mailbox]`.

**Two spaces on one phone.** Someone with an institution account and a personal space can sign in to both. The side menu and Profile then show *Switch to …*, and each space keeps its own data, theme and notifications. Signing out of one opens the other. With only one, the same place offers *Add your institution account* or *Add your personal space*.

## 8. Who can see what

- **Institution and personal are two separate worlds.**
  - An institution account signs in to one institution (chosen by country → region → institution) with that institution's email or ID. It sees only what that institution publishes.
  - A personal account signs in with any email, institution or not, and belongs to no institution. It reaches only `/personal/**` (its own courses, marks, attendance, timetable) and its own tools (`/me/**`). Every campus, community, student, teacher and admin area answers 403.
  - Institution accounts get 403 on `/personal/**`. The same email can have both kinds of account; they share nothing, not even the password.
  - Personal accounts never appear in the institution directory or search.
  - Set `campus.personal-accounts=false` to turn off personal sign-up on a server.
- **The server enforces separation, not the app.**
  - `/student/**` is open only to students and `/teacher/**` only to teachers. `/admin/**` is only for admins.
  - Every record is scoped to one institution.
- **Students**
  - A student sees only their own marks, attendance, coursework progress and predictions. Never another student's.
  - Anonymous posts hide the author from other students. Moderators (staff) can still see who wrote them.
- **Teachers**
  - A teacher sees rosters, attendance and marks only for the courses they teach.
  - A teacher has no access to student-only tools, such as another student's grade predictions or what-if planning.
- **Private to each person:** notes, tasks, files, habits, focus history and saved places.
  - Files shared into a group can be opened only by that group's members.
- **Lost & found:** claims and the private chat between finder and claimant are visible only to those two people.
- **Student IDs** are masked everywhere and shown only when the owner taps to reveal them.

## 8a. Blocking and reporting

- Anyone in the community can **report** or **block** another person from the ⋯ menu (or a long-press) on a post, reply, group message, private conversation or lost & found listing.
- Blocking works both ways: neither sees the other's posts, replies, group messages, conversations or listings, and neither can message the other. Anonymous authors can be blocked without their name being shown. Staff can be reported but not blocked.
- *Settings › Blocked people* lists blocks, with Unblock. Admins and teachers review reports under *Reports about people*.

## 8b. Personal attendance

On the personal side, attendance is marked **by day**: pick the date, and for each subject set how many classes were held and how many you attended (a double lab counts as 2). Saving a date again replaces it, so it never double counts. Subjects with weekly class times are filled in for their days. Classes from before you started can be typed once in the course editor.

## 8c. Personal space records

Courses, marks, classes, attendance days, tasks, notes, habits, focus sessions and files each have their own relational table. Everything else in the personal space is stored in one owner-only table, `personal_record` (`/api/v1/personal/records`). That includes journal entries, expenses, budgets, goals, challenges, flashcard decks and cards, practice questions and attempts, library items, reading sessions and highlights, formulas, vocabulary, mistakes, coding problems, certificates, online courses, syllabus units, time blocks, projects, knowledge-graph concepts and links, weekly reviews, vault entries and server-backup pointers.

Each record has a `kind`, a title, JSON details (up to 60 KB), tags, an optional parent (`refId`) and an optional due date. Only personal accounts can reach these records: another account gets 404 and an institution account gets 403. Deleting the account deletes them all.

The table has safeguards so it stays queryable and consistent:

- **Each kind has its own schema** (`RecordSchemas.java`). Required fields, types, number ranges, dates (`yyyy-MM-dd`) and times (`HH:mm`) are checked on every write, and the first problem is returned as a 400. Extra fields are allowed, so a newer app can add some without a server change.
- **Links are checked.** A `refId` must point at something the same person owns, of a type that kind may hang off: for example a card → a deck record, a syllabus unit → a course, a time block → a record, course or task. Kinds that can't have a parent refuse one. A record can't be its own parent.
- **Deletes cascade at any depth**, for example exam → question → attempt, or book → highlights and reading sessions. Deleting a course also removes its syllabus units and grade targets.
- **Indexed columns for reporting.** `dayOn` (the item's date) and `num` (its main number, such as an expense amount, a mood, a test score or reading minutes) are copied out of the JSON into real columns, indexed by owner + kind + date. Date ranges (`?kind=expense&from=2026-12-01&to=2026-12-31`) and totals (`/personal/records/summary?kind=expense&group=month|day|<field>`) query those columns, never the JSON. Older rows are filled in once at start-up.
- **Schema evolution.** Every record stores the `schemaVersion` of its kind's field layout (currently 1). When a layout changes, the version goes up and the app upgrades older items as it reads them.

## 8c-1. Document vault encryption

Everything is encrypted on the device. The server stores only ciphertext and never sees the passphrase, the key, file names or file contents. Vault files are uploaded as `solvio-vault-<random>.bin` (no real name) and hidden in the Files screen. Names, categories and notes are encrypted inside each vault record.

| Part | Choice |
|---|---|
| Library | `webcrypto` (Google): BoringSSL on Android, iOS and desktop; the browser's Web Crypto on the web. No custom crypto primitives. |
| Key derivation | PBKDF2-HMAC-SHA256, 600,000 iterations (OWASP 2023), 16-byte random salt per vault → 256-bit key. The salt and iteration count are stored with the vault (they aren't secret). |
| Cipher | AES-256-GCM (authenticated encryption), 128-bit tag. |
| Nonce | A fresh 96-bit random nonce for every item (never reused; the tests check 1,000 seals for duplicates). |
| Layout | `"SV2"` (3 bytes) ‖ nonce (12) ‖ ciphertext ‖ tag (16). The header is authenticated as additional data. |
| Passphrase check | A small encrypted marker. A wrong passphrase fails the GCM tag check; nothing is decrypted. |
| Tampering | Any changed byte (header, nonce, ciphertext or tag) fails the tag check, and the item isn't opened. |

Vaults from the first version (v1: PBKDF2 150,000 rounds + HMAC-SHA256 counter-mode stream + encrypt-then-MAC) still open. On the first unlock, every item and file is re-encrypted to v2 with a new salt, and the old files are deleted only after their new copies are saved.

**If the passphrase is lost, the vault can't be opened by anyone: not the person, not the server owner, not us.** The vault screen says this before a vault is created, and the backup screen says the same about backup passphrases.

To check the design, see `app/lib/personal/vault_crypto.dart` and `test/personal_logic_test.dart`. The tests include the published PBKDF2-HMAC-SHA256 test vectors (1 and 4,096 iterations), round trips, unique nonces, 3 MB files, tampering at the header, body and tag, a wrong passphrase, a wrong salt, and reading v1 items.

## 8c-2. Backups and moving to another device

Profile → **Backup and restore**. A backup (format `solvio-personal-backup`, version 2) holds the whole personal space:

- grading settings, courses with marks and weekly classes, and day-by-day attendance;
- tasks, notes, habits with every ticked day, and focus sessions (up to 10 years);
- every personal record of every kind, with its parent links;
- the files themselves: journal attachments, documents, and the vault's encrypted files (still encrypted with the vault passphrase).

Backups can be kept in three ways:

- **On your own server, encrypted:** for restoring on another phone or the web app. They are uploaded in parts of 12 MB or less (under the 15 MB upload limit) as `solvio-backup-*.bin`. The Files screen hides them, and a backup never includes older backups.
- **As an encrypted `.solvio` file:** `"SVB"` 0x02 ‖ salt (16) ‖ PBKDF2 iterations (4 bytes) ‖ an AES-256-GCM sealed document, the same scheme as the vault, with its own passphrase of at least 10 characters.
- **As a plain `.json` file:** the screen warns that anyone who gets the file can read it.

Restoring adds to the account; nothing is deleted. Records are restored parents first, at any depth, and cycle-safe. Every id is remapped to the new copy: courses, tasks, notes, habits, files (journal attachments, vault files), challenge habits, project courses and knowledge-graph links. A vault is restored only into an account that has none yet. One bad item is reported and skipped rather than stopping the restore. Version 1 backups (the older JSON files) are upgraded on import, and backups from a newer app version are refused rather than half-restored.

The format logic is tested in `test/backup_test.dart`. The full cycle was also run against a live demo server: collect account A → encrypt → decrypt → restore into an empty account B, then compare record counts per kind, parent links, attachment bytes, notes, tasks, attendance, focus sessions and settings. The server-kept path (two parts, download, decrypt) was checked the same way.

## 8d. Camera navigation (ARCore) and offline status

**How accurate it is.**
- ARCore tracks the phone's movement to within centimetres.
- Accuracy against the map depends on your signs:
  - one sign with its facing set: about ±10–30 cm near the sign, and about 35 cm at 10 m per 2° of error in the wall measurement;
  - two or more signs on a floor: better than one, and needs no facing;
  - drift: about 1–2% of the distance walked, corrected at every sign.
- Put signs at entrances, at each stair and lift landing, and every 30–40 m along long corridors.

**Setting up signs (admins).**
- Add a checkpoint: Admin → Campus map → QR checkpoints → Add a checkpoint. Print its code as a QR sign at least 10 cm wide.
- Mount the sign upright, at chest height, flat on a wall, at the place the checkpoint marks on the map.
- Tap the checkpoint and set **which way it faces**: stand with your back against the sign and read the bearing from any compass app. Within 5° is plenty.
- Without a facing, the app asks people to walk a few steps first, or uses two signs to set the direction.

**On phones.**
- ARCore needs a supported Android phone and Google Play Services for AR. The app offers to install it, and never requires it.
- Without ARCore, and on iPhone (ARKit support is not built yet), the camera view shows simpler arrows that follow the route's turns.
- It works best in decent light and with some texture in view (floors and walls, not a blank white wall). The screen says what to do when tracking struggles.

**Privacy.** Camera frames are processed on the phone (ARCore tracking and ML Kit QR reading). Only the scanned sign's code goes to your server, the same as a normal QR scan.

**Offline status.** The app notices on its own when the server stops answering (nothing is polled) and shows the offline strip. With "Keep campus map offline" turned on, the last map is kept with the time it was saved.

**Building on Windows.** `android/gradle.properties` turns off Gradle's file watcher and the separate Kotlin daemon. Both held build folders open, which made repeat builds fail with "Unable to delete directory".

## 9. Checks

```bash
cd app && flutter analyze lib && flutter test        # 57 tests: route planner, A* vs Dijkstra, GPS smoothing, fuzzy search + did-you-mean, AR arrows and ARCore map alignment, spaced repetition, day planner, vault encryption (AES-GCM, KDF vectors, tamper), backup format, rescheduling, weekly review, personal search, linked notes, reading pace
# start the server with --spring.profiles.active=demo first
cd backend && python scripts/smoke_test.py           # 31 end-to-end checks, incl. role separation
cd backend && python scripts/separation_test.py      # 124 checks: real catalogue, full manual set-up, ownership proof, 2-step sign-in, audit log, push registration, sign-in rules, the institution/personal wall, record validation, link integrity, deep cascades, date ranges and totals
```

## 10. Honest limits

- **Live position** outdoors is the phone's GPS, usually within 3–10 m in the open, and shown with its real accuracy circle. Navigation follows it: steps advance on their own, distance and arrival time count down, and a new route is planned if you leave the path for a few seconds.
- **Indoors, GPS is unreliable** (often 20–50 m off, or nothing at all), and no phone can tell which floor you're on from GPS. A weak fix doesn't override a QR scan. Inside buildings, use QR checkpoints (about ±3 m, floor included) or pick your spot; there's no guessed position, and if none is known, the app asks.
- Location is only used while the app is open (no background tracking), and GPS fixes never leave the phone.
  - BLE beacon or Wi-Fi positioning would need hardware installed on campus, and a native plugin per platform. The position code is written so a new source can be added later.
- **Buses** run from the published timetable. Live vehicle positions would need a GPS feed from the operator.
- **The 3D map** raises every building's real OpenStreetMap outline to its height, with paths, your route, your position and the destination. Turn it with one finger, zoom and move with two. Roofs are flat and walls plain (no textures or interiors), and heights are estimated where OSM has none. Campuses without imported buildings get the stacked-floor view instead.
- **Routing** uses A* (exactly as good as Dijkstra, checked in tests, but faster), picks the quickest door of the destination building, and starts from your exact spot on the path you're on. GPS fixes are smoothed with a Kalman filter that ignores impossible jumps; during navigation your dot is snapped onto the route.
- **The study helper** summarises PDFs and text files on your own server. It pulls out the key sentences and terms; it doesn't call any outside AI. It works well on lecture notes, but it doesn't write new text.
- **The crowd map** counts anonymous check-ins and reports from people who opt in. It isn't sensor data.
- **Reminders** are scheduled on the device (Android and iOS). Notifications from the server reach closed apps as described in §6; the 15-minute Android check can arrive later when the phone is saving battery, and iPhones need the APNs key.
- **Calendar sync** is a private iCal feed link (Planner → calendar icon). You subscribe to it from Google Calendar, Outlook or Apple Calendar; it is read-only.
- **Android and iOS builds** need the usual platform setup:
  - camera permission for QR scanning;
  - `POST_NOTIFICATIONS` and core library desugaring for flutter_local_notifications.
  - Only the web build was compiled here.

## Email for verification codes

New accounts confirm their email with a 6-digit code. The server sends it through a mailbox you choose; until one is set, nobody receives the code.

1. Copy `backend/config/application.properties.example` to `backend/config/application.properties` (if it isn't there yet), then fill in `campus.mail.host`, `campus.mail.port`, `campus.mail.username` and `campus.mail.password`. The file explains how to get a Gmail app password, or use your school's mail server.
2. Restart the server. Its log no longer shows "Email isn't set up".
3. Keep that file private: it holds a password.

The test server (`demo` profile) also sends real email once this is filled in; with it empty, codes are written to the test server's log instead.

