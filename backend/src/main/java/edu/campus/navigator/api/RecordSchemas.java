package edu.campus.navigator.api;

import com.fasterxml.jackson.databind.JsonNode;
import edu.campus.navigator.util.Http;
import java.time.LocalDate;
import java.util.*;

/**
 * What each kind of personal record may hold. Only the fields the app relies on are checked (type, range,
 * required); extra fields are allowed so newer app versions can add things without a server change, and
 * [VERSION] says which field layout an item follows. Kinds that get reported on also expose a date
 * ([dayField]) and a number ([numField]) that are copied into indexed columns.
 */
final class RecordSchemas {
    private RecordSchemas() {}

    enum T { TEXT, NUMBER, BOOL, DATE, TIME, LIST, OBJECT }

    record F(String name, T type, boolean required, double min, double max) {
        static F req(String n, T t) { return new F(n, t, true, -Double.MAX_VALUE, Double.MAX_VALUE); }
        static F opt(String n, T t) { return new F(n, t, false, -Double.MAX_VALUE, Double.MAX_VALUE); }
        static F num(String n, boolean required, double min, double max) { return new F(n, T.NUMBER, required, min, max); }
    }

    record Schema(List<F> fields, String dayField, String numField, Set<String> refTo) {}

    /** Field layout version for every kind. Bump a kind's number when its layout changes, and teach the app to upgrade. */
    static final int VERSION = 1;

    // Where a record's refId may point: other records of the owner ("record"), their personal courses ("course"),
    // or their tasks ("task"). Kinds not listed can't have a refId.
    private static final Set<String> ANY = Set.of("record", "course", "task");

    static final Map<String, Schema> SCHEMAS = Map.ofEntries(
            Map.entry("journal", new Schema(List.of(F.req("date", T.DATE), F.opt("text", T.TEXT), F.num("mood", false, 0, 5), F.opt("attachments", T.LIST)), "date", "mood", Set.of())),
            Map.entry("expense", new Schema(List.of(F.num("amount", true, 0, 1e12), F.opt("category", T.TEXT), F.req("date", T.DATE)), "date", "amount", Set.of())),
            Map.entry("budget", new Schema(List.of(F.num("amount", true, 0, 1e12)), null, "amount", Set.of())),
            Map.entry("goal", new Schema(List.of(F.opt("category", T.TEXT), F.opt("milestones", T.LIST), F.opt("done", T.BOOL)), null, null, Set.of())),
            Map.entry("challenge", new Schema(List.of(F.req("habitId", T.TEXT), F.num("length", true, 1, 366), F.req("start", T.DATE)), "start", "length", Set.of())),
            Map.entry("timeblock", new Schema(List.of(F.req("date", T.DATE), F.req("start", T.TIME), F.req("end", T.TIME), F.opt("kind", T.TEXT), F.opt("done", T.BOOL)), "date", null, ANY)),
            Map.entry("deck", new Schema(List.of(F.opt("about", T.TEXT)), null, null, Set.of())),
            Map.entry("card", new Schema(List.of(F.req("front", T.TEXT), F.req("back", T.TEXT), F.num("ease", false, 1.3, 100), F.num("interval", false, 0, 1e7), F.num("reps", false, 0, 1e6)), null, null, Set.of("record"))),
            Map.entry("question", new Schema(List.of(F.req("text", T.TEXT), F.opt("type", T.TEXT), F.opt("options", T.LIST), F.opt("topic", T.TEXT)), null, null, Set.of("record"))),
            Map.entry("exam", new Schema(List.of(), null, null, Set.of())),
            Map.entry("attempt", new Schema(List.of(F.num("total", false, 0, 10000), F.num("correct", false, 0, 10000), F.num("percent", false, 0, 100), F.opt("answers", T.LIST)), null, "percent", Set.of("record"))),
            Map.entry("library", new Schema(List.of(F.opt("type", T.TEXT), F.num("total", false, 0, 1e7), F.num("progress", false, 0, 1e7), F.opt("status", T.TEXT), F.opt("bookmarks", T.LIST)), null, "progress", Set.of())),
            Map.entry("annotation", new Schema(List.of(F.opt("at", T.TEXT), F.opt("quote", T.TEXT), F.opt("note", T.TEXT), F.opt("color", T.TEXT)), null, null, Set.of("record"))),
            Map.entry("reading", new Schema(List.of(F.req("date", T.DATE), F.num("from", false, 0, 1e7), F.num("to", false, 0, 1e7), F.num("minutes", false, 0, 1440)), "date", "minutes", Set.of("record"))),
            Map.entry("formula", new Schema(List.of(), null, null, Set.of())),
            Map.entry("vocab", new Schema(List.of(), null, null, Set.of())),
            Map.entry("mistake", new Schema(List.of(), null, null, Set.of())),
            Map.entry("coding", new Schema(List.of(), null, null, Set.of())),
            Map.entry("certificate", new Schema(List.of(), null, null, Set.of())),
            Map.entry("course_progress", new Schema(List.of(F.num("done", false, 0, 1e6), F.num("total", false, 0, 1e6)), null, null, Set.of())),
            Map.entry("unit", new Schema(List.of(F.opt("topics", T.LIST), F.num("order", false, 0, 1e6)), null, null, Set.of("course"))),
            Map.entry("target", new Schema(List.of(F.req("letter", T.TEXT)), null, null, Set.of("course"))),
            Map.entry("vault", new Schema(List.of(F.req("meta", T.TEXT), F.opt("fileId", T.TEXT)), null, null, Set.of())),
            Map.entry("layout", new Schema(List.of(), null, null, Set.of())),
            Map.entry("project", new Schema(List.of(F.opt("status", T.TEXT), F.opt("courseId", T.TEXT)), null, null, Set.of())),
            Map.entry("link", new Schema(List.of(F.req("from", T.TEXT), F.req("to", T.TEXT), F.opt("label", T.TEXT)), null, null, Set.of())),
            Map.entry("concept", new Schema(List.of(F.opt("about", T.TEXT)), null, null, Set.of())),
            Map.entry("review", new Schema(List.of(F.req("week", T.DATE), F.opt("answers", T.OBJECT), F.opt("stats", T.OBJECT), F.num("rating", false, 1, 5)), "week", "rating", Set.of())),
            Map.entry("backup", new Schema(List.of(F.req("parts", T.LIST), F.num("size", false, 0, 1e12), F.num("items", false, 0, 1e9), F.opt("device", T.TEXT)), null, "size", Set.of()))
    );

    static Schema of(String kind) {
        Schema s = SCHEMAS.get(kind);
        if (s == null) throw Http.bad("Unknown kind of item");
        return s;
    }

    /** Checks [data] against its kind. Throws a readable 400 on the first problem. */
    static void validate(String kind, JsonNode data) {
        for (F f : of(kind).fields()) {
            JsonNode v = data.get(f.name());
            if (v == null || v.isNull()) {
                if (f.required()) throw Http.bad("Missing " + f.name());
                continue;
            }
            boolean ok = switch (f.type()) {
                case TEXT -> v.isTextual();
                case NUMBER -> v.isNumber() && Double.isFinite(v.asDouble()) && v.asDouble() >= f.min() && v.asDouble() <= f.max();
                case BOOL -> v.isBoolean();
                case DATE -> v.isTextual() && parseDay(v.asText()) != null;
                case TIME -> v.isTextual() && v.asText().matches("([01]\\d|2[0-3]):[0-5]\\d");
                case LIST -> v.isArray();
                case OBJECT -> v.isObject();
            };
            if (!ok) throw Http.bad("\"" + f.name() + "\" isn't valid for this item");
        }
    }

    static LocalDate day(String kind, JsonNode data) {
        String f = of(kind).dayField();
        JsonNode v = f == null || data == null ? null : data.get(f);
        return v == null || !v.isTextual() ? null : parseDay(v.asText());
    }

    static Double num(String kind, JsonNode data) {
        String f = of(kind).numField();
        JsonNode v = f == null || data == null ? null : data.get(f);
        return v == null || !v.isNumber() ? null : v.asDouble();
    }

    static LocalDate parseDay(String s) {
        try {
            return LocalDate.parse(s.length() > 10 ? s.substring(0, 10) : s);
        } catch (Exception e) {
            return null;
        }
    }
}
