package edu.campus.navigator.api;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import edu.campus.navigator.domain.SelfStudy.PersonalRecord;
import edu.campus.navigator.repo.Repositories.PersonalRecordRepo;
import edu.campus.navigator.repo.Repositories.SelfCourseRepo;
import edu.campus.navigator.repo.Repositories.TaskRepo;
import java.time.LocalDate;
import org.springframework.boot.context.event.ApplicationReadyEvent;
import org.springframework.context.event.EventListener;
import edu.campus.navigator.security.AuthUser;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.time.Instant;
import java.util.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

/**
 * The personal side's own data beyond courses: journal, expenses, goals, flashcards, practice exams,
 * library, syllabus, collections, vault entries and home layout. Personal accounts only (the
 * interceptor keeps everyone else out of /personal), and every row is scoped to its owner.
 */
@RestController
@RequestMapping("/api/v1/personal/records")
public class PersonalRecordsController {
    /** What can be stored. Anything else is refused, so the store can't become a general dumping ground. */
    static final Set<String> KINDS = RecordSchemas.SCHEMAS.keySet();
    static final int MAX_DATA = 60_000;
    static final int MAX_RECORDS = 20_000;

    private final PersonalRecordRepo records;
    private final SelfCourseRepo courses;
    private final TaskRepo tasks;
    private final ObjectMapper mapper;

    public PersonalRecordsController(PersonalRecordRepo records, SelfCourseRepo courses, TaskRepo tasks, ObjectMapper mapper) {
        this.records = records; this.courses = courses; this.tasks = tasks; this.mapper = mapper;
    }

    /** Lists items; with [from]/[to] (yyyy-MM-dd) and a dated kind, only that date range (an indexed query). */
    @GetMapping
    public List<Obj> list(AuthUser user, @RequestParam(required = false) String kind, @RequestParam(required = false) String ref,
                          @RequestParam(required = false) String from, @RequestParam(required = false) String to) {
        List<PersonalRecord> rows;
        if (kind != null && !kind.isBlank() && (from != null || to != null)) {
            if (RecordSchemas.of(kind).dayField() == null) throw Http.bad("That kind of item has no date");
            rows = records.findByOwnerIdAndKindAndDayOnBetweenOrderByDayOnDesc(user.id(), kind, dayParam(from, LocalDate.of(1900, 1, 1)), dayParam(to, LocalDate.of(2999, 12, 31)));
        } else {
            rows = ref != null && !ref.isBlank() ? records.findByOwnerIdAndRefId(user.id(), ref)
                    : kind != null && !kind.isBlank() ? records.findByOwnerIdAndKindOrderByUpdatedAtDesc(user.id(), kind)
                    : records.findByOwnerIdOrderByUpdatedAtDesc(user.id());
        }
        return rows.stream().filter(r -> kind == null || kind.isBlank() || kind.equals(r.kind)).map(this::dto).toList();
    }

    /** How many items you have, without sending them all (the Profile tab shows just the number). */
    @GetMapping("/count")
    public Obj count(AuthUser user) {
        return Obj.of().with("count", records.countByOwnerId(user.id()));
    }

    /**
     * Totals for a dated kind over a range, grouped by day, month or a text field (e.g. expenses by category):
     * {groups: [{key, count, sum}], count, sum}. Runs on the indexed date and number columns.
     */
    @GetMapping("/summary")
    public Obj summary(AuthUser user, @RequestParam String kind, @RequestParam(required = false) String from, @RequestParam(required = false) String to,
                       @RequestParam(defaultValue = "month") String group) {
        if (RecordSchemas.of(kind).dayField() == null) throw Http.bad("That kind of item has no date");
        var rows = records.findByOwnerIdAndKindAndDayOnBetweenOrderByDayOnDesc(user.id(), kind, dayParam(from, LocalDate.of(1900, 1, 1)), dayParam(to, LocalDate.of(2999, 12, 31)));
        Map<String, double[]> groups = new TreeMap<>();
        double sum = 0;
        for (PersonalRecord r : rows) {
            String key = switch (group) {
                case "day" -> r.dayOn.toString();
                case "month" -> r.dayOn.toString().substring(0, 7);
                default -> {
                    if (!group.matches("[a-zA-Z]{1,40}")) throw Http.bad("Unknown grouping");
                    Object v = asMap(r.data).get(group);
                    yield v == null ? "" : String.valueOf(v);
                }
            };
            double n = r.num == null ? 0 : r.num;
            double[] g = groups.computeIfAbsent(key, k -> new double[2]);
            g[0]++;
            g[1] += n;
            sum += n;
        }
        List<Obj> out = new ArrayList<>();
        groups.forEach((k, g) -> out.add(Obj.of().with("key", k).with("count", (int) g[0]).with("sum", g[1])));
        return Obj.of().with("groups", out).with("count", rows.size()).with("sum", sum);
    }

    private static LocalDate dayParam(String v, LocalDate fallback) {
        if (v == null || v.isBlank()) return fallback;
        LocalDate d = RecordSchemas.parseDay(v);
        if (d == null) throw Http.bad("Dates look like 2026-12-31");
        return d;
    }

    /** Older items saved before the indexed columns existed get them filled in once, at start-up. */
    @EventListener(ApplicationReadyEvent.class)
    @Transactional
    public void backfill() {
        for (PersonalRecord r : records.findAll()) {
            var schema = RecordSchemas.SCHEMAS.get(r.kind);
            if (schema == null || (schema.dayField() == null && schema.numField() == null) || r.dayOn != null || r.num != null) continue;
            try {
                JsonNode d = r.data == null ? null : mapper.readTree(r.data);
                r.dayOn = RecordSchemas.day(r.kind, d);
                r.num = RecordSchemas.num(r.kind, d);
                if (r.dayOn != null || r.num != null) records.save(r);
            } catch (Exception ignored) {
                // Unreadable details: leave the row as it is.
            }
        }
    }

    public record Body(String kind, String title, JsonNode data, String tags, String refId, String dueAt) {}

    @PostMapping
    @Transactional
    public Obj create(AuthUser user, @RequestBody Body b) {
        if (records.countByOwnerId(user.id()) >= MAX_RECORDS) throw Http.bad("You've reached the storage limit for personal items");
        PersonalRecord r = new PersonalRecord();
        r.ownerId = user.id();
        r.institutionId = user.institutionId();
        r.kind = kind(b.kind());
        if (b.data() == null) throw Http.bad("Details are required");
        apply(user, r, b);
        records.save(r);
        return dto(r);
    }

    @PutMapping("/{id}")
    @Transactional
    public Obj update(AuthUser user, @PathVariable String id, @RequestBody Body b) {
        PersonalRecord r = own(user, id);
        apply(user, r, b);
        records.save(r);
        return dto(r);
    }

    @DeleteMapping("/{id}")
    @Transactional
    public void delete(AuthUser user, @PathVariable String id) {
        PersonalRecord r = own(user, id);
        // Removing a deck, exam, book or unit takes everything that hangs off it, at any depth.
        deleteTree(user.id(), r.id);
        records.delete(r);
    }

    /** Deletes every record pointing at [id], and whatever points at those, breadth first (cycle-safe). */
    void deleteTree(String ownerId, String id) {
        Deque<String> queue = new ArrayDeque<>(List.of(id));
        Set<String> seen = new HashSet<>(queue);
        while (!queue.isEmpty()) {
            for (PersonalRecord child : records.findByOwnerIdAndRefId(ownerId, queue.poll())) {
                if (seen.add(child.id)) {
                    queue.add(child.id);
                    records.delete(child);
                }
            }
        }
    }

    private void apply(AuthUser user, PersonalRecord r, Body b) {
        if (b.title() != null) r.title = Http.clip(b.title().strip(), 200);
        if (b.data() != null) {
            if (!b.data().isObject()) throw Http.bad("Details must be an object");
            RecordSchemas.validate(r.kind, b.data());
            String json;
            try { json = mapper.writeValueAsString(b.data()); } catch (Exception e) { throw Http.bad("Details aren't valid"); }
            if (json.length() > MAX_DATA) throw Http.bad("That's too long to save");
            r.data = json;
            r.dayOn = RecordSchemas.day(r.kind, b.data());
            r.num = RecordSchemas.num(r.kind, b.data());
            r.schemaVersion = RecordSchemas.VERSION;
        }
        if (b.tags() != null) r.tags = Http.clip(b.tags().strip(), 300);
        if (b.refId() != null) {
            String ref = b.refId().isBlank() ? null : b.refId().strip();
            if (ref != null) checkRef(user, r, ref);
            r.refId = ref;
        }
        if (b.dueAt() != null) r.dueAt = b.dueAt().isBlank() ? null : Instant.parse(b.dueAt());
        r.updatedAt = Instant.now();
    }

    /** A link must point at something of the owner's that this kind may hang off (never at itself). */
    private void checkRef(AuthUser user, PersonalRecord r, String ref) {
        Set<String> allowed = RecordSchemas.of(r.kind).refTo();
        if (allowed.isEmpty()) throw Http.bad("This kind of item can't be linked to another");
        if (ref.equals(r.id)) throw Http.bad("An item can't be linked to itself");
        boolean ok = allowed.contains("record") && records.existsByIdAndOwnerId(ref, user.id())
                || allowed.contains("course") && courses.findById(ref).filter(c -> c.ownerId.equals(user.id())).isPresent()
                || allowed.contains("task") && tasks.findById(ref).filter(t -> t.ownerId.equals(user.id())).isPresent();
        if (!ok) throw Http.bad("The item it belongs to doesn't exist");
    }

    @SuppressWarnings("unchecked")
    private Map<String, Object> asMap(String json) {
        try { return json == null ? Map.of() : mapper.readValue(json, Map.class); } catch (Exception e) { return Map.of(); }
    }

    private static String kind(String k) {
        if (k == null || !KINDS.contains(k)) throw Http.bad("Unknown kind of item");
        return k;
    }

    private PersonalRecord own(AuthUser user, String id) {
        return records.findById(id).filter(r -> r.ownerId.equals(user.id())).orElseThrow(() -> Http.notFound("Item"));
    }

    private Obj dto(PersonalRecord r) {
        Object data;
        try { data = r.data == null ? Map.of() : mapper.readValue(r.data, Map.class); } catch (Exception e) { data = Map.of(); }
        return Obj.of().with("id", r.id).with("kind", r.kind).with("title", r.title).with("data", data).with("tags", r.tags)
                .with("refId", r.refId).with("dueAt", r.dueAt == null ? null : r.dueAt.toString())
                .with("schemaVersion", r.schemaVersion)
                .with("createdAt", r.createdAt == null ? null : r.createdAt.toString())
                .with("updatedAt", r.updatedAt == null ? null : r.updatedAt.toString());
    }
}
