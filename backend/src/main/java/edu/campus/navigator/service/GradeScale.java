package edu.campus.navigator.service;

import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;

/**
 * An institution's letter-grade bands, parsed from "A+:90:10,A:80:9,…" (letter:minPercent:points).
 * Configurable per institution so 4.0, 10-point or any local scale works.
 */
public record GradeScale(List<Band> bands, double maxPoints) {
    public record Band(String letter, double minPercent, double points) {}

    public static GradeScale parse(String spec, double maxPoints) {
        List<Band> out = new ArrayList<>();
        for (String part : spec.split(",")) {
            String[] p = part.trim().split(":");
            if (p.length != 3) continue;
            out.add(new Band(p[0].trim(), Double.parseDouble(p[1]), Double.parseDouble(p[2])));
        }
        out.sort(Comparator.comparingDouble(Band::minPercent).reversed());
        if (out.isEmpty()) out.add(new Band("F", 0, 0));
        return new GradeScale(out, maxPoints);
    }

    public Band bandFor(double percent) {
        for (Band b : bands) if (percent >= b.minPercent) return b;
        return bands.get(bands.size() - 1);
    }

    public Band byLetter(String letter) {
        for (Band b : bands) if (b.letter.equalsIgnoreCase(letter)) return b;
        return null;
    }
}
