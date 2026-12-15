package edu.campus.navigator.api;

import edu.campus.navigator.domain.Academic.Course;
import edu.campus.navigator.domain.Academic.CourseWork;
import edu.campus.navigator.domain.Community.CampusEvent;
import edu.campus.navigator.domain.Community.EventRsvp;
import edu.campus.navigator.domain.Enums.Priority;
import edu.campus.navigator.domain.Institution;
import edu.campus.navigator.domain.Personal.*;
import edu.campus.navigator.domain.PoiEntity;
import edu.campus.navigator.domain.UserAccount;
import edu.campus.navigator.repo.Repositories.*;
import edu.campus.navigator.security.AuthUser;
import edu.campus.navigator.service.AcademicService;
import edu.campus.navigator.service.SummaryService;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.io.IOException;
import java.time.*;
import java.util.*;
import java.util.function.Function;
import java.util.stream.Collectors;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.ContentDisposition;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.multipart.MultipartFile;

/** Personal productivity data. Every row is owner-only: other users (students or teachers) can never read it. */
@RestController
@RequestMapping("/api/v1/me")
public class MeController {
    private final AcademicService academics; private final SummaryService summaries;
    private final TaskRepo tasks; private final NoteRepo notes; private final FileRepo files; private final StudySessionRepo study;
    private final HabitRepo habits; private final HabitLogRepo habitLogs; private final SavedPlaceRepo places;
    private final SavedRouteRepo routes; private final SearchEntryRepo searches; private final InboxRepo inbox;
    private final CourseRepo courses; private final CourseWorkRepo work; private final WorkStateRepo workStates;
    private final EventRepo events; private final RsvpRepo rsvps; private final PoiRepo pois;
    private final GroupMemberRepo groupMembers;
    private final long maxFileBytes;

    public MeController(AcademicService academics, SummaryService summaries, TaskRepo tasks, NoteRepo notes, FileRepo files,
                        StudySessionRepo study, HabitRepo habits, HabitLogRepo habitLogs, SavedPlaceRepo places, SavedRouteRepo routes,
                        SearchEntryRepo searches, InboxRepo inbox, CourseRepo courses, CourseWorkRepo work, WorkStateRepo workStates,
                        EventRepo events, RsvpRepo rsvps, PoiRepo pois, GroupMemberRepo groupMembers, ThreadRepo threadRepo,
                        @Value("${campus.uploads.max-file-bytes}") long maxFileBytes,
                        @org.springframework.context.annotation.Lazy PersonalController personal) {
        this.personal = personal;
        this.threadRepo = threadRepo;
        this.academics = academics; this.summaries = summaries; this.tasks = tasks; this.notes = notes; this.files = files;
        this.study = study; this.habits = habits; this.habitLogs = habitLogs; this.places = places; this.routes = routes;
        this.searches = searches; this.inbox = inbox; this.courses = courses; this.work = work; this.workStates = workStates;
        this.events = events; this.rsvps = rsvps; this.pois = pois; this.groupMembers = groupMembers; this.maxFileBytes = maxFileBytes;
    }

    private final PersonalController personal;

    // ---- Tasks -------------------------------------------------------------------------

    public record TaskBody(String title, String notes, String dueAt, Priority priority, Boolean done, String courseId) {}

    @GetMapping("/tasks")
    public List<PersonalTask> listTasks(AuthUser user) { return tasks.findByOwnerIdOrderByDueAt(user.id()); }

    @PostMapping("/tasks")
    @Transactional
    public PersonalTask createTask(AuthUser user, @RequestBody TaskBody b) {
        PersonalTask t = new PersonalTask();
        t.institutionId = user.institutionId();
        t.ownerId = user.id();
        applyTask(t, b);
        if (t.title == null) throw Http.bad("title is required");
        return tasks.save(t);
    }

    @PutMapping("/tasks/{id}")
    @Transactional
    public PersonalTask updateTask(AuthUser user, @PathVariable String id, @RequestBody TaskBody b) {
        PersonalTask t = owned(tasks.findById(id), user, "Task", x -> x.ownerId);
        applyTask(t, b);
        return tasks.save(t);
    }

    @DeleteMapping("/tasks/{id}")
    @Transactional
    public void deleteTask(AuthUser user, @PathVariable String id) { tasks.delete(owned(tasks.findById(id), user, "Task", x -> x.ownerId)); }

    private void applyTask(PersonalTask t, TaskBody b) {
        if (b.title() != null) t.title = Http.required(Http.clip(b.title(), 160), "title");
        if (b.notes() != null) t.notes = Http.clip(b.notes(), 1000);
        if (b.dueAt() != null) t.dueAt = b.dueAt().isBlank() ? null : Instant.parse(b.dueAt());
        if (b.priority() != null) t.priority = b.priority();
        if (b.courseId() != null) t.courseId = b.courseId().isBlank() ? null : b.courseId();
        if (b.done() != null) {
            t.done = b.done();
            t.doneAt = t.done ? Instant.now() : null;
        }
    }

    // ---- Notes ------------------------------------------------------------------------

    public record NoteBody(String title, String body, String courseId, Boolean pinned) {}

    @GetMapping("/notes")
    public List<NoteEntry> listNotes(AuthUser user) { return notes.findByOwnerIdOrderByUpdatedAtDesc(user.id()); }

    @PostMapping("/notes")
    @Transactional
    public NoteEntry createNote(AuthUser user, @RequestBody NoteBody b) {
        NoteEntry n = new NoteEntry();
        n.institutionId = user.institutionId();
        n.ownerId = user.id();
        applyNote(n, b);
        return notes.save(n);
    }

    @PutMapping("/notes/{id}")
    @Transactional
    public NoteEntry updateNote(AuthUser user, @PathVariable String id, @RequestBody NoteBody b) {
        NoteEntry n = owned(notes.findById(id), user, "Note", x -> x.ownerId);
        applyNote(n, b);
        return notes.save(n);
    }

    @DeleteMapping("/notes/{id}")
    @Transactional
    public void deleteNote(AuthUser user, @PathVariable String id) { notes.delete(owned(notes.findById(id), user, "Note", x -> x.ownerId)); }

    private void applyNote(NoteEntry n, NoteBody b) {
        if (b.title() != null) n.title = Http.clip(b.title(), 160);
        if (b.body() != null) {
            if (b.body().length() > 100_000) throw Http.bad("Note is too long");
            n.body = b.body();
        }
        if (b.courseId() != null) n.courseId = b.courseId().isBlank() ? null : b.courseId();
        if (b.pinned() != null) n.pinned = b.pinned();
        if (n.title == null || n.title.isBlank()) n.title = "Untitled note";
        n.updatedAt = Instant.now();
    }

    // ---- File locker -------------------------------------------------------------------

    @GetMapping("/files")
    public List<StoredFile> listFiles(AuthUser user) {
        return files.findByOwnerIdOrderByCreatedAtDesc(user.id()).stream().filter(f -> !Boolean.TRUE.equals(f.chatOnly)).toList();
    }

    @PostMapping(value = "/files", consumes = MediaType.MULTIPART_FORM_DATA_VALUE)
    @Transactional
    public StoredFile upload(AuthUser user, @RequestParam("file") MultipartFile file,
                             @RequestParam(value = "courseId", required = false) String courseId,
                             @RequestParam(value = "purpose", required = false) String purpose) throws IOException {
        if (file.isEmpty()) throw Http.bad("The file is empty");
        if (file.getSize() > maxFileBytes) throw Http.bad("Files can be up to " + (maxFileBytes / 1_048_576) + " MB");
        StoredFile f = new StoredFile();
        f.institutionId = user.institutionId();
        f.ownerId = user.id();
        f.courseId = courseId == null || courseId.isBlank() ? null : courseId;
        f.fileName = Http.clip(Optional.ofNullable(file.getOriginalFilename()).orElse("file"), 200);
        f.contentType = file.getContentType() == null ? "application/octet-stream" : file.getContentType();
        f.sizeBytes = file.getSize();
        f.content = file.getBytes();
        if ("chat".equals(purpose)) f.chatOnly = true;
        return files.save(f);
    }

    private final ThreadRepo threadRepo;

    @GetMapping("/files/{id}/content")
    @Transactional(readOnly = true)
    public ResponseEntity<byte[]> download(AuthUser user, @PathVariable String id) {
        StoredFile f = files.findById(id).orElseThrow(() -> Http.notFound("File"));
        boolean shared = (f.sharedGroupId != null && groupMembers.existsByGroupIdAndUserId(f.sharedGroupId, user.id()))
                || (f.sharedThreadId != null && threadRepo.findById(f.sharedThreadId)
                        .filter(t -> user.id().equals(t.userA) || user.id().equals(t.userB)).isPresent());
        if (!f.ownerId.equals(user.id()) && !shared) throw Http.notFound("File");
        return ResponseEntity.ok()
                .header(HttpHeaders.CONTENT_DISPOSITION, ContentDisposition.attachment().filename(f.fileName).build().toString())
                .contentType(MediaType.parseMediaType(f.contentType))
                .body(f.content);
    }

    @DeleteMapping("/files/{id}")
    @Transactional
    public void deleteFile(AuthUser user, @PathVariable String id) { files.delete(owned(files.findById(id), user, "File", x -> x.ownerId)); }

    /** On-server extractive summary of a PDF / text file (study helper). */
    @PostMapping("/files/{id}/summary")
    @Transactional
    public Obj summarise(AuthUser user, @PathVariable String id) {
        StoredFile f = owned(files.findById(id), user, "File", x -> x.ownerId);
        try {
            String text = summaries.extractText(f.content, f.contentType, f.fileName);
            if (text == null || text.isBlank()) throw Http.bad("No readable text found (is it a scanned image?)");
            SummaryService.Summary s = summaries.summarise(text, 7);
            f.summary = String.join("\n", s.keyPoints());
            files.save(f);
            return Obj.of().with("keyPoints", s.keyPoints()).with("keyTerms", s.keyTerms())
                    .with("wordCount", s.wordCount()).with("readingMinutes", s.readingMinutes());
        } catch (IOException e) {
            throw Http.bad(e.getMessage());
        }
    }

    // ---- Study timer -------------------------------------------------------------------

    public record StudyBody(String startedAt, int minutes, String courseId, String label) {}

    @PostMapping("/study-sessions")
    @Transactional
    public StudySession logStudy(AuthUser user, @RequestBody StudyBody b) {
        if (b.minutes() <= 0 || b.minutes() > 600) throw Http.bad("minutes must be between 1 and 600");
        StudySession s = new StudySession();
        s.institutionId = user.institutionId();
        s.ownerId = user.id();
        s.startedAt = b.startedAt() == null ? Instant.now().minus(Duration.ofMinutes(b.minutes())) : Instant.parse(b.startedAt());
        s.minutes = b.minutes();
        s.courseId = b.courseId();
        s.label = Http.clip(b.label(), 80);
        return study.save(s);
    }

    /** Raw focus sessions (up to 10 years), for personal analytics like the most productive hours, and backups. */
    @GetMapping("/study-sessions")
    public List<Obj> studySessions(AuthUser user, @RequestParam(defaultValue = "90") int days) {
        Instant since = Instant.now().minus(Duration.ofDays(Math.max(1, Math.min(3660, days)))); // up to 10 years, for backups
        return study.findByOwnerIdAndStartedAtAfterOrderByStartedAtDesc(user.id(), since).stream()
                .map(s -> Obj.of().with("startedAt", s.startedAt.toString()).with("minutes", s.minutes)
                        .with("courseId", s.courseId).with("label", s.label)).toList();
    }

    @GetMapping("/study-sessions/stats")
    public Obj studyStats(AuthUser user) {
        Institution inst = academics.institution(user.institutionId());
        ZoneId zone = academics.zone(inst);
        LocalDate today = LocalDate.now(zone);
        List<StudySession> recent = study.findByOwnerIdAndStartedAtAfterOrderByStartedAtDesc(user.id(),
                today.minusDays(27).atStartOfDay(zone).toInstant());
        Map<LocalDate, Integer> perDay = new TreeMap<>();
        for (int i = 27; i >= 0; i--) perDay.put(today.minusDays(i), 0);
        for (StudySession s : recent) perDay.merge(s.startedAt.atZone(zone).toLocalDate(), s.minutes, Integer::sum);
        int streak = 0;
        for (LocalDate d = today; perDay.getOrDefault(d, 0) > 0; d = d.minusDays(1)) streak++;
        Map<String, Integer> byCourse = recent.stream().filter(s -> s.courseId != null)
                .collect(Collectors.groupingBy(s -> s.courseId, Collectors.summingInt(s -> s.minutes)));
        Map<String, String> courseCodes = courses.findByIdIn(byCourse.keySet()).stream().collect(Collectors.toMap(c -> c.id, c -> c.code));
        int week = perDay.entrySet().stream().filter(e -> !e.getKey().isBefore(today.minusDays(6))).mapToInt(Map.Entry::getValue).sum();
        return Obj.of()
                .with("today", perDay.getOrDefault(today, 0)).with("week", week).with("streak", streak)
                .with("sessions", recent.size())
                .with("days", perDay.entrySet().stream().map(e -> Obj.of().with("date", e.getKey().toString()).with("minutes", e.getValue())).toList())
                .with("byCourse", byCourse.entrySet().stream().map(e -> Obj.of().with("code", courseCodes.getOrDefault(e.getKey(), "Other"))
                        .with("minutes", e.getValue())).toList());
    }

    // ---- Habits ------------------------------------------------------------------------

    @GetMapping("/habits")
    public List<Obj> listHabits(AuthUser user, @RequestParam(defaultValue = "35") int days) {
        LocalDate since = academics.today(academics.institution(user.institutionId())).minusDays(Math.max(7, Math.min(3660, days))); // up to 10 years, for backups
        Map<String, List<String>> logs = habitLogs.findByOwnerIdAndDayAfter(user.id(), since).stream()
                .collect(Collectors.groupingBy(l -> l.habitId, Collectors.mapping(l -> l.day.toString(), Collectors.toList())));
        return habits.findByOwnerIdAndArchivedFalse(user.id()).stream()
                .map(h -> Obj.of().with("id", h.id).with("name", h.name).with("icon", h.icon).with("targetPerWeek", h.targetPerWeek)
                        .with("days", logs.getOrDefault(h.id, List.of()))).toList();
    }

    @PostMapping("/habits")
    @Transactional
    public Habit createHabit(AuthUser user, @RequestBody Map<String, Object> b) {
        Habit h = new Habit();
        h.institutionId = user.institutionId();
        h.ownerId = user.id();
        h.name = Http.required(Http.clip((String) b.get("name"), 60), "name");
        h.icon = Http.clip((String) b.get("icon"), 30);
        if (b.get("targetPerWeek") instanceof Number n) h.targetPerWeek = Math.max(1, Math.min(7, n.intValue()));
        return habits.save(h);
    }

    @DeleteMapping("/habits/{id}")
    @Transactional
    public void archiveHabit(AuthUser user, @PathVariable String id) {
        Habit h = owned(habits.findById(id), user, "Habit", x -> x.ownerId);
        h.archived = true;
        habits.save(h);
    }

    /** Toggle a habit for a day (default today). */
    @PostMapping("/habits/{id}/toggle")
    @Transactional
    public Obj toggleHabit(AuthUser user, @PathVariable String id, @RequestBody(required = false) Map<String, String> b) {
        Habit h = owned(habits.findById(id), user, "Habit", x -> x.ownerId);
        LocalDate day = b != null && b.get("day") != null ? LocalDate.parse(b.get("day"))
                : academics.today(academics.institution(user.institutionId()));
        Optional<HabitLog> existing = habitLogs.findByHabitIdAndDay(h.id, day);
        if (existing.isPresent()) {
            habitLogs.delete(existing.get());
            return Obj.of().with("day", day.toString()).with("done", false);
        }
        HabitLog l = new HabitLog();
        l.institutionId = user.institutionId();
        l.habitId = h.id;
        l.ownerId = user.id();
        l.day = day;
        habitLogs.save(l);
        return Obj.of().with("day", day.toString()).with("done", true);
    }

    // ---- Places: favourites, recents, saved routes, search history ------------------------

    @GetMapping("/places")
    public Obj places(AuthUser user) {
        return Obj.of()
                .with("favorites", places.findByOwnerIdAndKindOrderByLastUsedAtDesc(user.id(), "favorite").stream().map(p -> p.poiId).toList())
                .with("recents", places.findByOwnerIdAndKindOrderByLastUsedAtDesc(user.id(), "recent").stream().limit(15)
                        .map(p -> Obj.of().with("poiId", p.poiId).with("visits", p.visits).with("lastUsedAt", p.lastUsedAt.toString())).toList())
                .with("routes", routes.findByOwnerIdOrderByCreatedAtDesc(user.id()))
                .with("searches", searches.findByOwnerIdOrderByCreatedAtDesc(user.id()).stream().limit(12).map(s -> s.query).toList());
    }

    @PutMapping("/places/favorites/{poiId}")
    @Transactional
    public void setFavorite(AuthUser user, @PathVariable String poiId, @RequestBody Map<String, Boolean> b) {
        requirePoi(user, poiId);
        Optional<SavedPlace> existing = places.findByOwnerIdAndKindAndPoiId(user.id(), "favorite", poiId);
        if (Boolean.TRUE.equals(b.get("favorite"))) {
            if (existing.isEmpty()) places.save(place(user, "favorite", poiId));
        } else {
            existing.ifPresent(places::delete);
        }
    }

    /** Records a visit/navigation to a place (drives "recent" and "frequently visited"). */
    @PostMapping("/places/recents/{poiId}")
    @Transactional
    public void visited(AuthUser user, @PathVariable String poiId) {
        requirePoi(user, poiId);
        SavedPlace p = places.findByOwnerIdAndKindAndPoiId(user.id(), "recent", poiId).orElseGet(() -> place(user, "recent", poiId));
        p.visits++;
        p.lastUsedAt = Instant.now();
        places.save(p);
    }

    @DeleteMapping("/places/recents")
    @Transactional
    public void clearRecents(AuthUser user) {
        places.deleteAll(places.findByOwnerIdAndKindOrderByLastUsedAtDesc(user.id(), "recent"));
    }

    @PostMapping("/routes")
    @Transactional
    public SavedRoute saveRoute(AuthUser user, @RequestBody Map<String, String> b) {
        SavedRoute r = new SavedRoute();
        r.institutionId = user.institutionId();
        r.ownerId = user.id();
        r.name = Http.required(Http.clip(b.get("name"), 60), "name");
        r.fromNodeId = b.get("fromNodeId");
        r.toPoiId = Http.required(b.get("toPoiId"), "toPoiId");
        requirePoi(user, r.toPoiId);
        r.mode = Http.clip(b.get("mode"), 30);
        return routes.save(r);
    }

    @DeleteMapping("/routes/{id}")
    @Transactional
    public void deleteRoute(AuthUser user, @PathVariable String id) { routes.delete(owned(routes.findById(id), user, "Route", x -> x.ownerId)); }

    @PostMapping("/searches")
    @Transactional
    public void addSearch(AuthUser user, @RequestBody Map<String, String> b) {
        String q = Http.clip(b.get("query"), 80);
        if (q == null) return;
        List<SearchEntry> existing = searches.findByOwnerIdOrderByCreatedAtDesc(user.id());
        existing.stream().filter(s -> s.query.equalsIgnoreCase(q)).forEach(searches::delete);
        if (existing.size() > 40) searches.deleteAll(existing.subList(40, existing.size()));
        SearchEntry s = new SearchEntry();
        s.institutionId = user.institutionId();
        s.ownerId = user.id();
        s.query = q;
        searches.save(s);
    }

    @DeleteMapping("/searches")
    @Transactional
    public void clearSearches(AuthUser user) { searches.deleteByOwnerId(user.id()); }

    // ---- Notification inbox ---------------------------------------------------------------

    @GetMapping("/notifications")
    public List<InboxNotification> notifications(AuthUser user) { return inbox.findTop100ByUserIdOrderByCreatedAtDesc(user.id()); }

    /** Exact unread count for the bell badge (the list above only holds the newest 100). */
    @GetMapping("/notifications/unread-count")
    public java.util.Map<String, Long> unreadCount(AuthUser user) { return java.util.Map.of("count", inbox.countByUserIdAndReadAtIsNull(user.id())); }

    @PostMapping("/notifications/{id}/read")
    @Transactional
    public void read(AuthUser user, @PathVariable String id) {
        InboxNotification n = owned(inbox.findById(id), user, "Notification", x -> x.userId);
        if (n.readAt == null) {
            n.readAt = Instant.now();
            inbox.save(n);
        }
    }

    @PostMapping("/notifications/read-all")
    @Transactional
    public void readAll(AuthUser user) {
        List<InboxNotification> unread = inbox.findByUserIdAndReadAtIsNull(user.id());
        unread.forEach(n -> n.readAt = Instant.now());
        inbox.saveAll(unread);
    }

    /** For the background check and push wake-ups: unread notifications newer than the last one the phone showed. */
    @GetMapping("/notifications/new")
    public List<InboxNotification> newNotifications(AuthUser user, @RequestParam(required = false) Long after) {
        Instant since = after == null ? Instant.now().minus(java.time.Duration.ofDays(2)) : Instant.ofEpochMilli(after);
        return inbox.findTop100ByUserIdOrderByCreatedAtDesc(user.id()).stream()
                .filter(n -> n.readAt == null && n.createdAt != null && n.createdAt.isAfter(since))
                .limit(20).toList();
    }

    // ---- Push: how this phone gets woken up -------------------------------------------------

    @org.springframework.beans.factory.annotation.Autowired private edu.campus.navigator.repo.Repositories.PushDeviceRepo pushDevices;
    @org.springframework.beans.factory.annotation.Autowired private edu.campus.navigator.service.PushService pushService;

    public record PushBody(String kind, String endpoint) {}

    @PostMapping("/push")
    @Transactional
    public Obj registerPush(AuthUser user, @RequestBody PushBody b) {
        String kind = Http.required(b.kind(), "kind");
        String endpoint = Http.required(b.endpoint(), "endpoint").trim();
        if (endpoint.length() > 1000) throw Http.bad("That push address is too long.");
        if ("unifiedpush".equals(kind)) {
            if (!edu.campus.navigator.service.PushService.safeEndpoint(java.net.URI.create(endpoint))) {
                throw Http.bad("Push addresses must be public https:// addresses.");
            }
        } else if ("apns".equals(kind)) {
            if (!endpoint.matches("[0-9a-fA-F]{32,200}")) throw Http.bad("That isn't an Apple device token.");
        } else {
            throw Http.bad("kind is unifiedpush or apns");
        }
        // One endpoint belongs to one account: signing in as someone else on the phone moves it.
        pushDevices.deleteAll(pushDevices.findByEndpoint(endpoint));
        List<edu.campus.navigator.domain.PushDevice> mine = pushDevices.findByUserId(user.id());
        if (mine.size() >= 10) pushDevices.delete(mine.get(0));
        edu.campus.navigator.domain.PushDevice d = new edu.campus.navigator.domain.PushDevice();
        d.institutionId = user.institutionId();
        d.userId = user.id();
        d.kind = kind;
        d.endpoint = endpoint;
        d.lastSeen = Instant.now();
        pushDevices.save(d);
        return Obj.of().with("ok", true).with("apnsConfigured", pushService.apnsConfigured());
    }

    @PostMapping("/push/remove")
    @Transactional
    public void removePush(AuthUser user, @RequestBody PushBody b) {
        if (b.endpoint() == null) return;
        pushDevices.deleteAll(pushDevices.findByEndpoint(b.endpoint().trim()).stream().filter(d -> d.userId.equals(user.id())).toList());
    }

    // ---- Unified calendar ------------------------------------------------------------------

    /** Classes, coursework deadlines, personal tasks and events I'm going to — in one list. */
    @GetMapping("/calendar")
    public List<Obj> calendar(AuthUser user, @RequestParam(required = false) String from, @RequestParam(required = false) String to) {
        LocalDate start = from == null ? edu.campus.navigator.service.AcademicService.mondayOf(academics.today(academics.institution(user.institutionId()))) : LocalDate.parse(from);
        return calendarItems(user.account(), start, to == null ? start.plusDays(6) : LocalDate.parse(to));
    }

    List<Obj> calendarItems(UserAccount u, LocalDate from, LocalDate to) {
        Institution inst = academics.institution(u.institutionId);
        ZoneId zone = academics.zone(inst);
        List<Course> mine = switch (u.role) {
            case student -> academics.currentCoursesOfStudent(inst, u.id);
            case teacher -> academics.currentCoursesOfTeacher(inst, u.id);
            default -> List.of();
        };
        List<Obj> out = new ArrayList<>();
        List<Obj> classOccurrences = u.role == edu.campus.navigator.domain.Enums.Role.personal
                ? personal.occurrences(u.id, from, to) : academics.occurrences(inst, mine, from, to);
        for (Obj o : classOccurrences) {
            if ("cancelled".equals(o.get("status"))) continue;
            out.add(Obj.of().with("kind", "class").with("title", java.util.Objects.equals(o.get("code"), o.get("subject")) ? String.valueOf(o.get("subject")) : o.get("code") + " · " + o.get("subject"))
                    .with("start", o.get("date") + "T" + o.get("start")).with("end", o.get("date") + "T" + o.get("end"))
                    .with("location", o.get("room")).with("poiId", o.get("poiId")).with("status", o.get("status")));
        }
        Instant fromI = from.atStartOfDay(zone).toInstant(), toI = to.plusDays(1).atStartOfDay(zone).toInstant();
        Map<String, Course> byId = mine.stream().collect(Collectors.toMap(c -> c.id, Function.identity()));
        Set<String> done = u.role == edu.campus.navigator.domain.Enums.Role.student
                ? workStates.findByStudentId(u.id).stream().filter(s -> s.done).map(s -> s.workId).collect(Collectors.toSet()) : Set.of();
        for (CourseWork w : work.findByCourseIdInOrderByDueAt(byId.keySet())) {
            if (w.dueAt == null || w.dueAt.isBefore(fromI) || !w.dueAt.isBefore(toI)) continue;
            LocalDateTime due = LocalDateTime.ofInstant(w.dueAt, zone);
            out.add(Obj.of().with("kind", "coursework").with("subtype", w.type.name())
                    .with("title", byId.get(w.courseId).code + " · " + w.title).with("start", due.toString())
                    .with("poiId", w.poiId).with("done", done.contains(w.id)).with("id", w.id));
        }
        for (PersonalTask t : tasks.findByOwnerIdOrderByDueAt(u.id)) {
            if (t.dueAt == null || t.dueAt.isBefore(fromI) || !t.dueAt.isBefore(toI)) continue;
            out.add(Obj.of().with("kind", "task").with("title", t.title).with("start", LocalDateTime.ofInstant(t.dueAt, zone).toString())
                    .with("done", t.done).with("id", t.id).with("priority", t.priority.name()));
        }
        Set<String> going = rsvps.findByUserId(u.id).stream().filter(r -> !"pending".equals(r.status)).map(r -> r.eventId).collect(Collectors.toSet());
        Map<String, PoiEntity> poiMap = academics.poisById(inst.id);
        for (CampusEvent e : events.findByInstitutionIdAndEndsAtAfterOrderByStartsAt(inst.id, fromI)) {
            if (!going.contains(e.id) || !e.startsAt.isBefore(toI)) continue;
            PoiEntity p = poiMap.get(e.poiId);
            out.add(Obj.of().with("kind", "event").with("title", e.title)
                    .with("start", LocalDateTime.ofInstant(e.startsAt, zone).toString())
                    .with("end", LocalDateTime.ofInstant(e.endsAt, zone).toString())
                    .with("location", p == null ? null : p.name).with("poiId", e.poiId).with("id", e.id));
        }
        out.sort(Comparator.comparing(o -> (String) o.get("start")));
        return out;
    }

    // ---- helpers ----------------------------------------------------------------------------

    private SavedPlace place(AuthUser user, String kind, String poiId) {
        SavedPlace p = new SavedPlace();
        p.institutionId = user.institutionId();
        p.ownerId = user.id();
        p.kind = kind;
        p.poiId = poiId;
        p.lastUsedAt = Instant.now();
        return p;
    }

    private void requirePoi(AuthUser user, String poiId) {
        pois.findById(poiId).filter(p -> p.institutionId.equals(user.institutionId())).orElseThrow(() -> Http.notFound("Place"));
    }

    static <T> T owned(Optional<T> row, AuthUser user, String what, Function<T, String> owner) {
        T t = row.orElseThrow(() -> Http.notFound(what));
        if (!user.id().equals(owner.apply(t))) throw Http.notFound(what);
        return t;
    }
}
