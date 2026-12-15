package edu.campus.navigator.realtime;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import edu.campus.navigator.security.AuthInterceptor;
import edu.campus.navigator.security.AuthUser;
import java.io.IOException;
import java.net.URI;
import java.util.Collection;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Predicate;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.context.annotation.Lazy;
import org.springframework.stereotype.Component;
import org.springframework.web.socket.CloseStatus;
import org.springframework.web.socket.TextMessage;
import org.springframework.web.socket.WebSocketSession;
import org.springframework.web.socket.handler.ConcurrentWebSocketSessionDecorator;
import org.springframework.web.socket.handler.TextWebSocketHandler;
import org.springframework.web.util.UriComponentsBuilder;

/**
 * One authenticated WebSocket per app ({@code /ws?token=…}). Server → client only:
 * <ul>
 *   <li>{"type":"UPSERT","report":{…}} / {"type":"REMOVE","reportId":"…"} — community reports, to the institution</li>
 *   <li>{"type":"NOTIFICATION","notification":{…}} — inbox items, to one user</li>
 *   <li>{"type":"GROUP_MESSAGE","groupId":"…","message":{…}} — chat, to group members</li>
 *   <li>{"type":"SAFETY_ALERT","alert":{…}} — emergency broadcast, to the institution</li>
 * </ul>
 */
@Component
public class RealtimeHub extends TextWebSocketHandler {
    private static final Logger log = LoggerFactory.getLogger(RealtimeHub.class);

    private record Client(WebSocketSession session, String userId, String institutionId) {}

    private final ObjectMapper mapper;
    private final AuthInterceptor auth;
    private final Map<String, Client> clients = new ConcurrentHashMap<>();

    public RealtimeHub(ObjectMapper mapper, @Lazy AuthInterceptor auth) {
        this.mapper = mapper;
        this.auth = auth;
    }

    @Override
    public void afterConnectionEstablished(WebSocketSession session) throws IOException {
        URI uri = session.getUri();
        String token = uri == null ? null : UriComponentsBuilder.fromUri(uri).build().getQueryParams().getFirst("token");
        AuthUser user = auth.resolve(token).orElse(null);
        if (user == null) {
            session.close(CloseStatus.POLICY_VIOLATION.withReason("Sign in required"));
            return;
        }
        // Sends on a raw session are not thread-safe; the decorator serialises them
        // and drops slow consumers instead of blocking the broadcaster.
        clients.put(session.getId(), new Client(
                new ConcurrentWebSocketSessionDecorator(session, 5_000, 128 * 1024), user.id(), user.institutionId()));
    }

    @Override
    public void afterConnectionClosed(WebSocketSession session, CloseStatus status) { clients.remove(session.getId()); }

    @Override
    public void handleTransportError(WebSocketSession session, Throwable ex) { clients.remove(session.getId()); }

    /** Whether the person has the app open right now (a live connection). */
    public boolean online(String userId) {
        return userId != null && clients.values().stream().anyMatch(c -> c.userId().equals(userId) && c.session().isOpen());
    }

    public void toInstitution(String institutionId, String type, String key, Object payload) {
        send(c -> c.institutionId().equals(institutionId), type, key, payload, null);
    }

    public void toUser(String userId, String type, String key, Object payload) {
        send(c -> c.userId().equals(userId), type, key, payload, null);
    }

    public void toUsers(Collection<String> userIds, String type, Map<String, Object> extra, String key, Object payload) {
        send(c -> userIds.contains(c.userId()), type, key, payload, extra);
    }

    private void send(Predicate<Client> who, String type, String key, Object payload, Map<String, Object> extra) {
        Map<String, Object> body = new HashMap<>();
        body.put("type", type);
        if (key != null) body.put(key, payload);
        if (extra != null) body.putAll(extra);
        final String json;
        try {
            json = mapper.writeValueAsString(body);
        } catch (JsonProcessingException e) {
            log.warn("Could not serialise realtime event", e);
            return;
        }
        TextMessage message = new TextMessage(json);
        clients.values().stream().filter(who).forEach(c -> {
            try {
                if (c.session().isOpen()) c.session().sendMessage(message);
            } catch (IOException | RuntimeException e) {
                clients.remove(c.session().getId());
            }
        });
    }
}
