package edu.campus.navigator.util;

import java.util.LinkedHashMap;

/** Ordered JSON object builder that silently skips null values: {@code Obj.of().with("a", 1)}. */
public class Obj extends LinkedHashMap<String, Object> {
    public static Obj of() { return new Obj(); }

    public Obj with(String key, Object value) {
        if (value != null) put(key, value);
        return this;
    }
}
