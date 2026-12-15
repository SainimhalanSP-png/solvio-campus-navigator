package edu.campus.navigator.security;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.Duration;
import java.time.Instant;
import java.util.Base64;
import java.util.HashMap;
import java.util.Map;
import java.util.Optional;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

/**
 * Self-contained HS256 JSON Web Tokens — no identity provider, no external service.
 * Claims: sub (user id), inst (institution id), role, ver (token version), exp.
 */
@Service
public class TokenService {
    private static final Logger log = LoggerFactory.getLogger(TokenService.class);
    private static final Base64.Encoder ENC = Base64.getUrlEncoder().withoutPadding();
    private static final Base64.Decoder DEC = Base64.getUrlDecoder();

    private final ObjectMapper mapper;
    private final byte[] secret;
    private final Duration lifetime;
    /** Administrators sign in again more often: a lost phone shouldn't stay an admin console for a month. */
    private final Duration adminLifetime;

    public record Claims(String userId, String institutionId, String role, int version) {}

    public TokenService(ObjectMapper mapper,
                        @Value("${campus.auth.jwt-secret:}") String configuredSecret,
                        @Value("${campus.auth.token-days:30}") int tokenDays,
                        @Value("${campus.auth.admin-token-hours:12}") int adminHours,
                        @Value("${campus.data-dir:./data}") String dataDir) {
        this.mapper = mapper;
        this.lifetime = Duration.ofDays(tokenDays);
        this.adminLifetime = Duration.ofHours(adminHours);
        this.secret = resolveSecret(configuredSecret, Path.of(dataDir, "token.secret"));
    }

    private static byte[] resolveSecret(String configured, Path file) {
        if (configured != null && !configured.isBlank()) {
            if (configured.length() < 32) throw new IllegalStateException("campus.auth.jwt-secret must be at least 32 characters");
            return configured.getBytes(StandardCharsets.UTF_8);
        }
        try {
            if (Files.exists(file)) return Files.readString(file).trim().getBytes(StandardCharsets.UTF_8);
            byte[] raw = new byte[48];
            new SecureRandom().nextBytes(raw);
            String generated = ENC.encodeToString(raw);
            Files.createDirectories(file.getParent());
            Files.writeString(file, generated);
            log.info("Generated a new token secret at {}", file.toAbsolutePath());
            return generated.getBytes(StandardCharsets.UTF_8);
        } catch (IOException e) {
            throw new IllegalStateException("Cannot read or create the token secret file " + file, e);
        }
    }

    public String issue(String userId, String institutionId, String role, int version) {
        try {
            String header = ENC.encodeToString("{\"alg\":\"HS256\",\"typ\":\"JWT\"}".getBytes(StandardCharsets.UTF_8));
            Map<String, Object> claims = new HashMap<>();
            claims.put("sub", userId);
            claims.put("inst", institutionId);
            claims.put("role", role);
            claims.put("ver", version);
            claims.put("exp", Instant.now().plus("admin".equals(role) ? adminLifetime : lifetime).getEpochSecond());
            String payload = ENC.encodeToString(mapper.writeValueAsBytes(claims));
            return header + "." + payload + "." + ENC.encodeToString(sign(header + "." + payload));
        } catch (IOException e) {
            throw new IllegalStateException(e);
        }
    }

    public Optional<Claims> verify(String token) {
        if (token == null) return Optional.empty();
        String[] parts = token.split("\\.");
        if (parts.length != 3) return Optional.empty();
        try {
            byte[] expected = sign(parts[0] + "." + parts[1]);
            if (!MessageDigest.isEqual(expected, DEC.decode(parts[2]))) return Optional.empty();
            @SuppressWarnings("unchecked")
            Map<String, Object> claims = mapper.readValue(DEC.decode(parts[1]), Map.class);
            long exp = ((Number) claims.get("exp")).longValue();
            if (Instant.now().getEpochSecond() > exp) return Optional.empty();
            return Optional.of(new Claims((String) claims.get("sub"), (String) claims.get("inst"),
                    (String) claims.get("role"), ((Number) claims.getOrDefault("ver", 0)).intValue()));
        } catch (Exception e) {
            return Optional.empty();
        }
    }

    private byte[] sign(String data) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(secret, "HmacSHA256"));
            return mac.doFinal(data.getBytes(StandardCharsets.UTF_8));
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }
}
