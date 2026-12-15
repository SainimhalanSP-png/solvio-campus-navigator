package edu.campus.navigator.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import edu.campus.navigator.domain.PushDevice;
import edu.campus.navigator.domain.Personal.InboxNotification;
import edu.campus.navigator.repo.Repositories.PushDeviceRepo;
import java.net.InetAddress;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyFactory;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.spec.PKCS8EncodedKeySpec;
import java.time.Duration;
import java.time.Instant;
import java.util.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

/**
 * Wakes phones up when something lands in someone's inbox, with no Firebase or other push company:
 * <ul>
 *   <li><b>UnifiedPush</b> (Android, e.g. through a self-hosted ntfy server): we POST a content-free "check
 *       your inbox" signal to the phone's endpoint; the app then fetches the notification from this server
 *       itself, so nothing personal passes through the push relay.</li>
 *   <li><b>Apple Push Notification service</b> (iPhone): sent straight from this server to Apple with the
 *       institution's own APNs key (configure campus.push.apns.*). Apple is the only way to wake an iPhone.</li>
 * </ul>
 * Without either, the Android app still checks every ~15 minutes in the background.
 */
@Service
public class PushService {
    private static final Logger log = LoggerFactory.getLogger(PushService.class);

    private final PushDeviceRepo devices;
    private final ObjectMapper mapper;
    private final HttpClient http = HttpClient.newBuilder().version(HttpClient.Version.HTTP_2).connectTimeout(Duration.ofSeconds(10)).build();
    private final ExecutorService pool = Executors.newFixedThreadPool(2, r -> {
        Thread t = new Thread(r, "push");
        t.setDaemon(true);
        return t;
    });

    private final String apnsKeyFile, apnsKeyId, apnsTeamId, apnsTopic;
    private final boolean apnsProduction;
    private PrivateKey apnsKey;
    private String apnsJwt;
    private Instant apnsJwtAt = Instant.EPOCH;

    public PushService(PushDeviceRepo devices, ObjectMapper mapper,
                       @Value("${campus.push.apns.key-file:}") String apnsKeyFile,
                       @Value("${campus.push.apns.key-id:}") String apnsKeyId,
                       @Value("${campus.push.apns.team-id:}") String apnsTeamId,
                       @Value("${campus.push.apns.topic:app.solvio.campus}") String apnsTopic,
                       @Value("${campus.push.apns.production:true}") boolean apnsProduction) {
        this.devices = devices;
        this.mapper = mapper;
        this.apnsKeyFile = apnsKeyFile;
        this.apnsKeyId = apnsKeyId;
        this.apnsTeamId = apnsTeamId;
        this.apnsTopic = apnsTopic;
        this.apnsProduction = apnsProduction;
    }

    public boolean apnsConfigured() {
        return !apnsKeyFile.isBlank() && !apnsKeyId.isBlank() && !apnsTeamId.isBlank();
    }

    /** Called after the notifications are saved. Never blocks or fails the caller. */
    public void sendAll(Collection<InboxNotification> rows) {
        if (rows.isEmpty()) return;
        pool.submit(() -> {
            Map<String, InboxNotification> latestPerUser = new LinkedHashMap<>();
            for (InboxNotification n : rows) latestPerUser.put(n.userId, n);
            for (PushDevice d : devices.findByUserIdIn(latestPerUser.keySet())) {
                try {
                    InboxNotification n = latestPerUser.get(d.userId);
                    boolean keep = "apns".equals(d.kind) ? sendApns(d, n) : sendUnifiedPush(d);
                    if (!keep) devices.delete(d);
                } catch (Exception e) {
                    log.debug("Push to {} failed: {}", d.kind, e.toString());
                }
            }
        });
    }

    // ---- UnifiedPush ----------------------------------------------------------------------------

    /** False when the endpoint is gone for good (the app was uninstalled or unregistered). */
    private boolean sendUnifiedPush(PushDevice d) throws Exception {
        URI u = URI.create(d.endpoint);
        if (!safeEndpoint(u)) return false;
        HttpRequest req = HttpRequest.newBuilder(u).timeout(Duration.ofSeconds(15))
                .header("Content-Type", "application/json")
                .header("TTL", "86400")
                .header("Urgency", "high")
                .POST(HttpRequest.BodyPublishers.ofString("{\"t\":\"inbox\"}")).build();
        int status = http.send(req, HttpResponse.BodyHandlers.discarding()).statusCode();
        return status != 404 && status != 410;
    }

    /**
     * Endpoints come from phones, so the server must never be tricked into calling something on its own
     * network: https only, no addresses in private, loopback or link-local ranges.
     */
    public static boolean safeEndpoint(URI u) {
        if (u == null || !"https".equalsIgnoreCase(u.getScheme()) || u.getHost() == null) return false;
        try {
            for (InetAddress a : InetAddress.getAllByName(u.getHost())) {
                if (a.isLoopbackAddress() || a.isSiteLocalAddress() || a.isLinkLocalAddress() || a.isAnyLocalAddress()
                        || a.isMulticastAddress() || a.getHostAddress().startsWith("fc") || a.getHostAddress().startsWith("fd")) return false;
            }
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    // ---- Apple ----------------------------------------------------------------------------------

    private boolean sendApns(PushDevice d, InboxNotification n) throws Exception {
        if (!apnsConfigured()) return true; // keep the token; it'll work once the key is configured
        String host = apnsProduction ? "https://api.push.apple.com" : "https://api.sandbox.push.apple.com";
        Map<String, Object> aps = Map.of("alert", Map.of("title", n.title == null ? "Solvio" : n.title, "body", n.body == null ? "" : n.body),
                "sound", "default", "thread-id", n.kind == null ? "solvio" : n.kind.name());
        String body = mapper.writeValueAsString(Map.of("aps", aps, "link", n.link == null ? "" : n.link, "id", n.id));
        HttpRequest req = HttpRequest.newBuilder(URI.create(host + "/3/device/" + d.endpoint)).timeout(Duration.ofSeconds(15))
                .header("authorization", "bearer " + apnsToken())
                .header("apns-topic", apnsTopic)
                .header("apns-push-type", "alert")
                .header("apns-priority", "10")
                .POST(HttpRequest.BodyPublishers.ofString(body)).build();
        HttpResponse<String> r = http.send(req, HttpResponse.BodyHandlers.ofString());
        if (r.statusCode() == 410 || (r.statusCode() == 400 && r.body().contains("BadDeviceToken"))) return false;
        if (r.statusCode() != 200) log.warn("APNs answered {}: {}", r.statusCode(), r.body());
        return true;
    }

    /** Apple's provider token: an ES256 JWT, reused for up to 50 minutes as Apple asks. */
    private synchronized String apnsToken() throws Exception {
        if (apnsJwt != null && apnsJwtAt.isAfter(Instant.now().minus(Duration.ofMinutes(50)))) return apnsJwt;
        if (apnsKey == null) {
            String pem = Files.readString(Path.of(apnsKeyFile)).replaceAll("-----[A-Z ]+-----", "").replaceAll("\\s", "");
            apnsKey = KeyFactory.getInstance("EC").generatePrivate(new PKCS8EncodedKeySpec(Base64.getDecoder().decode(pem)));
        }
        Base64.Encoder enc = Base64.getUrlEncoder().withoutPadding();
        String header = enc.encodeToString(("{\"alg\":\"ES256\",\"kid\":\"" + apnsKeyId + "\"}").getBytes(StandardCharsets.UTF_8));
        String claims = enc.encodeToString(("{\"iss\":\"" + apnsTeamId + "\",\"iat\":" + Instant.now().getEpochSecond() + "}").getBytes(StandardCharsets.UTF_8));
        Signature sig = Signature.getInstance("SHA256withECDSAinP1363Format");
        sig.initSign(apnsKey);
        sig.update((header + "." + claims).getBytes(StandardCharsets.UTF_8));
        apnsJwt = header + "." + claims + "." + enc.encodeToString(sig.sign());
        apnsJwtAt = Instant.now();
        return apnsJwt;
    }
}
