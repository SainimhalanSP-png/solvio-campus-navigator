package edu.campus.navigator.service;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.regex.Pattern;
import org.apache.pdfbox.Loader;
import org.apache.pdfbox.pdmodel.PDDocument;
import org.apache.pdfbox.text.PDFTextStripper;
import org.springframework.stereotype.Service;

/**
 * The study helper's summariser. Runs entirely on this server (no AI service, nothing leaves the
 * backend): extracts text from PDFs / text files, scores sentences by how many of the document's key
 * terms they contain, and returns the top sentences in their original order plus the key terms.
 */
@Service
public class SummaryService {
    private static final Set<String> STOP = new HashSet<>(Arrays.asList((
            "a an the and or but if then else of to in on at by for with from into over under is are was were be been being "
          + "this that these those it its as not no can will would should could may might must do does did done have has had "
          + "we you they he she i me my our your their them his her which who whom what when where why how all any each few "
          + "more most other some such only own same so than too very s t just also there here about above below between "
          + "both through during before after again further once up down out off while because until per via eg ie etc").split("\\s+")));
    private static final Pattern SENTENCE = Pattern.compile("(?<=[.!?])\\s+(?=[A-Z0-9])");

    public record Summary(List<String> keyPoints, List<String> keyTerms, int wordCount, int readingMinutes) {}

    public String extractText(byte[] content, String contentType, String fileName) throws IOException {
        String name = fileName == null ? "" : fileName.toLowerCase(Locale.ROOT);
        if ((contentType != null && contentType.contains("pdf")) || name.endsWith(".pdf")) {
            try (PDDocument doc = Loader.loadPDF(content)) {
                return new PDFTextStripper().getText(doc);
            }
        }
        if ((contentType != null && contentType.startsWith("text")) || name.endsWith(".txt") || name.endsWith(".md")
                || name.endsWith(".csv")) {
            return new String(content, StandardCharsets.UTF_8);
        }
        throw new IOException("Summaries work for PDF and plain-text files");
    }

    public Summary summarise(String text, int maxSentences) {
        String clean = text.replaceAll("[\\t\\x0B\\f\\r]+", " ").replaceAll("-\\n", "").replaceAll("\\n{2,}", ". ")
                .replaceAll("\\n", " ").replaceAll(" {2,}", " ").trim();
        String[] words = clean.toLowerCase(Locale.ROOT).split("[^\\p{L}\\p{Nd}]+");
        Map<String, Integer> freq = new HashMap<>();
        int wordCount = 0;
        for (String w : words) {
            if (w.isBlank()) continue;
            wordCount++;
            if (w.length() < 3 || STOP.contains(w) || w.chars().allMatch(Character::isDigit)) continue;
            freq.merge(w, 1, Integer::sum);
        }
        List<String> keyTerms = freq.entrySet().stream()
                .sorted(Map.Entry.<String, Integer>comparingByValue().reversed())
                .limit(10).map(Map.Entry::getKey).toList();
        int maxFreq = freq.values().stream().max(Integer::compare).orElse(1);

        String[] sentences = SENTENCE.split(clean);
        record Scored(int index, String text, double score) {}
        List<Scored> scored = new ArrayList<>();
        for (int i = 0; i < sentences.length; i++) {
            String s = sentences[i].trim();
            String[] sw = s.toLowerCase(Locale.ROOT).split("[^\\p{L}\\p{Nd}]+");
            if (sw.length < 6 || sw.length > 60) continue;
            double score = 0;
            for (String w : sw) score += freq.getOrDefault(w, 0) / (double) maxFreq;
            score /= Math.sqrt(sw.length);
            if (i < 3) score *= 1.15; // openings tend to state the topic
            scored.add(new Scored(i, s, score));
        }
        List<String> top = scored.stream().sorted(Comparator.comparingDouble(Scored::score).reversed())
                .limit(maxSentences).sorted(Comparator.comparingInt(Scored::index)).map(Scored::text).toList();
        return new Summary(top, keyTerms, wordCount, Math.max(1, (int) Math.ceil(wordCount / 230.0)));
    }
}
