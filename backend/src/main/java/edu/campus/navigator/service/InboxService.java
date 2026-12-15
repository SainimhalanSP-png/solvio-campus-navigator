package edu.campus.navigator.service;

import edu.campus.navigator.domain.Enums.NotificationKind;
import edu.campus.navigator.domain.Personal.InboxNotification;
import edu.campus.navigator.realtime.RealtimeHub;
import edu.campus.navigator.repo.Repositories.InboxRepo;
import java.util.ArrayList;
import java.util.Collection;
import java.util.List;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/** Server-side notification inbox + live push. Delivery to the phone's tray is done by the app. */
@Service
public class InboxService {
    private final InboxRepo inbox;
    private final RealtimeHub hub;
    private final PushService push;

    public InboxService(InboxRepo inbox, RealtimeHub hub, PushService push) {
        this.inbox = inbox;
        this.hub = hub;
        this.push = push;
    }

    @Transactional
    public void notify(String institutionId, Collection<String> userIds, NotificationKind kind, String title, String body, String link) {
        List<InboxNotification> rows = new ArrayList<>();
        for (String uid : userIds) {
            InboxNotification n = new InboxNotification();
            n.institutionId = institutionId;
            n.userId = uid;
            n.kind = kind;
            n.title = title;
            n.body = body;
            n.link = link;
            rows.add(n);
        }
        inbox.saveAll(rows);
        Tx.afterCommit(() -> {
            rows.forEach(n -> hub.toUser(n.userId, "NOTIFICATION", "notification", n));
            push.sendAll(rows);
        });
    }

    public void notifyOne(String institutionId, String userId, NotificationKind kind, String title, String body, String link) {
        notify(institutionId, List.of(userId), kind, title, body, link);
    }
}
