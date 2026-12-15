# Publishing Solvio on Google Play

The app is set up as a real Android app: app ID `app.solvio.campus`, icons, splash screen, permissions, release signing, a shrunk release build, and the privacy and account-deletion pages that Google requires. This guide covers what only you can do: creating your signing key, your Play Console account and the store listing.

> **The application ID `app.solvio.campus` is permanent** once you upload the first build. Change it now if you want something else: in `app/android/app/build.gradle.kts` (`applicationId` and `namespace`) and in the folder path of `MainActivity.kt`.

---

## 1. Decide how people reach a server

Solvio has no central server. Each institution runs its own (see SETUP.md). Pick one of two models:

| | **One app for many institutions** (default) | **One institution's own app** |
|---|---|---|
| Build | `flutter build appbundle --release` | `flutter build appbundle --release --dart-define=API_BASE_URL=https://solvio.your-college.edu` |
| First launch | People type their institution's Solvio address (e.g. `https://solvio.your-college.edu`) | Goes straight to sign-in |
| Good for | Publishing Solvio as a product | A college publishing its own campus app |

**`localhost` never ships.** `http://localhost:8080` is only the address debug builds use on your own PC. A release build has no address built in unless you pass `API_BASE_URL`. With it, the app never shows or asks for a server address. Without it, people enter one once on the first screen, and a small "Use a different server" link stays there for switching; the address itself is never displayed in the app.

Either way, the **server must use `https://`**. Release builds refuse plain `http://` (debug builds still allow it, for testing on your PC).

**Google's reviewers need to sign in.** Run a server that's reachable from the internet over HTTPS, either with your real institution set up or a separate review server started with the test-only `demo` profile, and give its address and a demo login in Play Console → *App content → App access*. Any small VPS with a domain and Caddy or nginx works (SETUP.md → Production).

---

## 2. Create your upload key (once, and keep it safe)

Google signs the app that users download (Play App Signing). You sign each upload with your own **upload key**. If you lose it, Google can reset it, but that takes time, so back it up.

Run this in PowerShell. It asks you to choose a password; pick a strong one and don't share it.

```powershell
& "C:\Program Files\Java\jdk-21.0.10\bin\keytool.exe" -genkey -v -keystore "$env:USERPROFILE\solvio-upload-key.jks" -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

Then create `app/android/key.properties` (it's in `.gitignore`, so it's never committed):

```properties
storePassword=<the password you chose>
keyPassword=<the password you chose>
keyAlias=upload
storeFile=C:/Users/<you>/solvio-upload-key.jks
```

Back up `solvio-upload-key.jks` and the password somewhere outside this project, for example a password manager. Without `key.properties` the release build is signed with a debug key. That's fine for installing on your own phone, but Play rejects it.

---

## 3. Build the bundle

1. Bump `version:` in `app/pubspec.yaml` for every upload. The number after `+` is the version code and must go up each time, e.g. `2.0.0+2` → `2.0.1+3`.
2. Build:

```powershell
cd app
$env:TMP='C:\src\tmp'; $env:TEMP='C:\src\tmp'   # Windows: Java can't use a temp folder whose path has a space
flutter build appbundle --release
```

The file to upload is `app/build/app/outputs/bundle/release/app-release.aab`.

To try the release build on your own Android phone first: turn on USB debugging, plug the phone in, and run `flutter run --release`. Or run `flutter build apk --release` and install `app-release.apk`.

> **OneDrive:** this project lives in a OneDrive folder, and OneDrive locks files Flutter needs to delete. On this PC, `app\build` is now a link to `C:\src\quad-build\app-build`, outside OneDrive, so builds work; the bundle ends up in `C:\src\quad-build\app-build\app\outputs\bundle\release\`. On another PC, either move the project out of OneDrive or create the same link: delete `app\build`, then run `New-Item -ItemType Junction -Path app\build -Target C:\src\quad-build\app-build`.
>
> **Personal accounts need a server too.** People who pick *For personal use* still sign in to a Solvio server. For a store release, run one public server (with `--dart-define=API_BASE_URL=https://...` built in) that hosts personal accounts, or tell people which address to enter.

---

## 4. Play Console

1. Create a developer account at play.google.com/console. There's a one-time fee of US $25 and an identity check.
   - **New personal accounts** must run a **closed test with at least 12 testers for 14 days** before Google allows a production release. Organisation accounts are exempt. Recruit testers early, for example your classmates.
2. **Create app**: name "Solvio: Campus Companion", app (not game), free.
3. **Store listing**: paste from `app/store/listing.md` and upload:
   - App icon: `app/store/icon-512.png`
   - Feature graphic: `app/store/feature-graphic-1024x500.png`
   - **Phone screenshots (at least 2, you need to take these).** Run the app on a phone or emulator signed in to the demo campus, and capture Home, Map with a route, Academics, Planner and Community. Clean 1080×1920 (portrait) shots work.
4. **App content** (answers below).
5. **Testing → Closed testing**: upload the `.aab`, add testers, and roll out. Later, **Production**.

### App content answers

| Section | Answer |
|---|---|
| Privacy policy | `https://<your demo server>/privacy.html`. Fill in the two `[Publisher …]` placeholders in `backend/src/main/resources/static/privacy.html` first. |
| App access | Restricted. Give the server address plus a demo student and teacher login (SETUP.md §3). |
| Ads | No ads |
| Content rating | Questionnaire: reference/education. Users can interact and share content (feed, groups, chat); no violence and no gambling. |
| Target audience | 13 and over (or 18+ if only universities will use it). Not designed for children. |
| News app | No |
| Government app | No |
| Financial features | None |
| Health | None |
| Account deletion | In app: Profile → Delete my account. Web: `https://<your demo server>/account/delete.html` |

### Data safety form

Data is sent to the institution's server, which the developer doesn't control. Google still asks what the app collects. Answer it this way:

- **Is data encrypted in transit?** Yes (HTTPS required).
- **Can users request deletion?** Yes (in app and on the web page above).
- **Data collected**, all used for *App functionality* and *Account management*, not shared with third parties, not optional unless noted:

| Data type | Collected | Notes |
|---|---|---|
| Personal info → Name, Email address, User IDs | Yes | Account |
| Personal info → Other info | Yes | Department, year, student/staff ID number |
| Messages → Other in-app messages | Yes | Group chat, lost & found claim chats |
| Photos and videos → Photos | Yes, optional | Lost & found photos, shared images |
| Files and docs | Yes, optional | File locker |
| App activity → Other user-generated content | Yes | Posts, comments, notes, tasks, habits |
| App activity → In-app search history | Yes | Recent searches (deletable) |
| App info and performance → Diagnostics | Yes | Google ML Kit (the QR scanner) may send usage diagnostics to Google. Mark this one as *shared* with Google, for *Analytics*. |
| Device or other IDs | Yes | A push address (UnifiedPush) or Apple device token, only so the institution's server can send notifications. Deleted at sign-out. |
| Location | **Collected: No** (processed on device only) | Precise location is used while the app is open, for the live map and walking directions. It never leaves the device, so under Play's definitions it isn't "collected". Optional "how busy" check-ins are anonymous. Declare *ACCESS_FINE_LOCATION* use as "app functionality". |

---

## 5. Things to know before you submit

- **User-generated content policy.** Play requires a way to report objectionable content and users, and to block users in apps with user-to-user chat. Solvio has all three:
  - **Report** from the ⋯ menu (or a long-press) on any post, reply, group message, private conversation or lost & found listing, with a reason. Reports go to the institution's admins and teachers (*Reports about people*), and the reporter hears back when it's handled. Three reports hide a post until a moderator looks.
  - **Block** from the same menus. Blocking works both ways: neither person sees the other's posts, replies, messages or listings, and they can't message each other. Anonymous authors can be blocked without their name being revealed. Staff accounts can be reported but not blocked, because they post class and safety notices.
  - **Blocked people** in Settings lists everyone you've blocked, with Unblock.
  In the Play Console content questionnaire, answer that users can interact, that there's reporting and blocking, and that content is moderated.
- **Camera and notification permissions** are requested only when needed, with an explanation screen first (onboarding → Permissions).
- **Exact alarms:** not requested. Reminders use inexact scheduling, which Play allows without a special declaration. They can arrive a few minutes late.
- **Backups:** Android's automatic backup is turned off on purpose (the app stores a sign-in token). People sign in again on a new phone. Personal accounts can make their own encrypted backups in the app, kept on the institution's or their own server or saved as a file (SETUP.md §8c-2). These are encrypted on the device, never sent to us or to Google, and don't change the data-safety answers.

## 6. iOS (App Store)

The `ios/` project is ready: bundle ID `app.solvio.campus`, icons and permission texts. Building and uploading it needs macOS with Xcode and an Apple Developer account (US $99 a year).

- **You don't have to own a Mac.** Apple's tools only run on macOS, but a rented cloud Mac works: Codemagic or GitHub Actions macOS runners (build and upload automatically from this project), or a remote Mac from MacinCloud and similar.
- On the Mac: open `ios/Runner.xcworkspace`, set your team under *Signing & Capabilities*, add the **Push Notifications** capability, then run `flutter build ipa` and upload the result with Transporter.
- For notifications, create an APNs key and configure the server (SETUP.md §6).

## Being found on Google Play

The listing title is **Solvio: Campus Map & Planner** (28 of 30 characters): the brand plus what the app does, so it matches both "Solvio" and searches like "campus map", "college planner" or "attendance tracker". Searching the exact name "Solvio" should show it near the top once it's live, because the title starts with it.

No app can be guaranteed the top spot for general words. Google ranks by how well the title and descriptions match, installs, ratings and how many people keep the app. What helps:
- Keep the words people search for in the title, short description and the first lines of the full description (already done in `app/store/listing.md`).
- Ask early users for honest ratings, and answer reviews.
- Use clear screenshots of the map, timetable and attendance screens.
- Check whether "Solvio" is already used by another app or trademark before launch, and pick a variant if it is.



## Camera navigation (ARCore)

- The app declares ARCore as **optional**, so it installs on every phone. Phones that support ARCore are offered Google Play Services for AR the first time someone opens the camera view.
- **Required disclosure.** Google's ARCore terms require this sentence in your privacy policy, and the app shows it on the camera navigation screen: "This application runs on Google Play Services for AR (ARCore), which is provided by Google LLC and governed by the Google Privacy Policy."
- **Data safety form.** The camera is used on the phone only, for navigation and QR signs. No images leave the phone; only the scanned sign's code is sent to your server.
