package edu.campus.navigator.util;

import java.util.Objects;
import org.springframework.http.HttpStatus;
import org.springframework.web.server.ResponseStatusException;

/** Short-hands for the HTTP errors controllers throw. */
public final class Http {
    private Http() {}

    public static ResponseStatusException bad(String msg) { return new ResponseStatusException(HttpStatus.BAD_REQUEST, msg); }

    public static ResponseStatusException notFound(String what) { return new ResponseStatusException(HttpStatus.NOT_FOUND, what + " not found"); }

    public static ResponseStatusException forbidden(String msg) { return new ResponseStatusException(HttpStatus.FORBIDDEN, msg); }

    public static ResponseStatusException conflict(String msg) { return new ResponseStatusException(HttpStatus.CONFLICT, msg); }

    /** 404 (not 403) for other institutions' or other users' rows, so ids can't be probed. */
    public static void requireSame(String expected, String actual, String what) {
        if (!Objects.equals(expected, actual)) throw notFound(what);
    }

    public static String required(String value, String field) {
        if (value == null || value.isBlank()) throw bad(field + " is required");
        return value.strip();
    }

    public static String clip(String value, int max) {
        if (value == null) return null;
        String s = value.strip();
        if (s.isEmpty()) return null;
        return s.length() <= max ? s : s.substring(0, max);
    }
}
