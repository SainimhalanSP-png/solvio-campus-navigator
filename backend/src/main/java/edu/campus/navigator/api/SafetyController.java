package edu.campus.navigator.api;

import edu.campus.navigator.domain.Community.*;
import edu.campus.navigator.domain.Enums.NotificationKind;
import edu.campus.navigator.domain.Enums.Role;
import edu.campus.navigator.domain.UserAccount;
import edu.campus.navigator.repo.Repositories.*;
import edu.campus.navigator.security.AuthUser;
import edu.campus.navigator.service.AcademicService;
import edu.campus.navigator.service.InboxService;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.time.Duration;
import java.time.Instant;
import java.util.*;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

/**
 * Blocking and reporting people (Google Play's user-generated content rules). A person is picked through
 * something they wrote — a post, comment, group message, conversation or listing — so anonymous authors
 * can be blocked and reported without anyone learning who they are.
 */
@RestController
@RequestMapping("/api/v1/community")
public class SafetyController {
    static final Set<String> REASONS = Set.of("harassment", "hate", "spam", "sexual", "violence", "impersonation", "self_harm", "other");

    private final UserBlockRepo blocks; private final UserReportRepo reports; private final UserRepo users;
    private final PostRepo posts; private final CommentRepo comments; private final GroupMessageRepo groupMessages;
    private final GroupMemberRepo groupMembers; private final ThreadRepo threads; private final LostFoundRepo lostFound;
    private final AcademicService academics; private final InboxService inbox;

    public SafetyController(UserBlockRepo blocks, UserReportRepo reports, UserRepo users, PostRepo posts, CommentRepo comments,
                            GroupMessageRepo groupMessages, GroupMemberRepo groupMembers, ThreadRepo threads, LostFoundRepo lostFound,
                            AcademicService academics, InboxService inbox) {
        this.blocks = blocks; this.reports = reports; this.users = users; this.posts = posts; this.comments = comments;
        this.groupMessages = groupMessages; this.groupMembers = groupMembers; this.threads = threads; this.lostFound = lostFound;
        this.academics = academics; this.inbox = inbox;
    }

    /** The person behind a piece of content, and whether their name may be shown to the viewer. */
    record Target(String userId, String kind, String id, String excerpt, boolean anonymous, String source) {}

    public record TargetBody(String userId, String postId, String commentId, String groupMessageId, String threadId, String lostFoundId,
                             String reason, String details, Boolean block) {}

    private Target resolve(AuthUser user, TargetBody b) {
        String inst = user.institutionId();
        if (b.postId() != null) {
            Post p = posts.findById(b.postId()).filter(x -> x.institutionId.equals(inst)).orElseThrow(() -> Http.notFound("Post"));
            return new Target(p.authorId, "post", p.id, p.title + (p.body == null ? "" : " — " + p.body), p.anonymous, "a post");
        }
        if (b.commentId() != null) {
            PostComment c = comments.findById(b.commentId()).filter(x -> x.institutionId.equals(inst)).orElseThrow(() -> Http.notFound("Comment"));
            return new Target(c.authorId, "comment", c.id, c.body, c.anonymous, "a comment");
        }
        if (b.groupMessageId() != null) {
            GroupMessage m = groupMessages.findById(b.groupMessageId()).filter(x -> x.institutionId.equals(inst))
                    .orElseThrow(() -> Http.notFound("Message"));
            // Only someone in the group could have seen the message.
            if (groupMembers.findByGroupIdAndUserId(m.groupId, user.id()).isEmpty()) throw Http.notFound("Message");
            return new Target(m.authorId, "group_message", m.id, m.body, false, "a group chat");
        }
        if (b.threadId() != null) {
            MessageThread t = threads.findById(b.threadId()).filter(x -> x.userA.equals(user.id()) || x.userB.equals(user.id()))
                    .orElseThrow(() -> Http.notFound("Conversation"));
            return new Target(t.userA.equals(user.id()) ? t.userB : t.userA, "thread", t.id, t.subject, false, "a private conversation");
        }
        if (b.lostFoundId() != null) {
            LostFoundItem i = lostFound.findById(b.lostFoundId()).filter(x -> x.institutionId.equals(inst))
                    .orElseThrow(() -> Http.notFound("Listing"));
            return new Target(i.reporterId, "lost_found", i.id, i.title, false, "a lost & found listing");
        }
        if (b.userId() != null) {
            UserAccount u = users.findById(b.userId()).filter(x -> inst.equals(x.institutionId)).orElseThrow(() -> Http.notFound("Person"));
            return new Target(u.id, "user", u.id, null, false, "their profile");
        }
        throw Http.bad("Say what you're reporting or blocking");
    }

    // ---- Blocking ---------------------------------------------------------------------------

    @GetMapping("/blocks")
    public List<Obj> myBlocks(AuthUser user) {
        List<UserBlock> list = blocks.findByBlockerIdOrderByCreatedAtDesc(user.id());
        Map<String, UserAccount> people = academics.usersById(list.stream().map(b -> b.blockedId).toList());
        return list.stream().map(b -> {
            UserAccount u = people.get(b.blockedId);
            Obj o = Obj.of().with("id", b.id).with("createdAt", b.createdAt.toString()).with("source", b.source)
                    .with("hiddenIdentity", b.hiddenIdentity);
            if (b.hiddenIdentity) return o.with("name", "Someone who posted anonymously");
            return o.with("name", u == null ? "Former member" : AcademicService.displayName(u))
                    .with("role", u == null ? null : u.role.name()).with("avatarColor", u == null ? null : u.avatarColor).with("photoVersion", u == null ? 0 : u.photoVersion)
                    .with("seed", b.blockedId);
        }).toList();
    }

    @PostMapping("/blocks")
    @Transactional
    public Obj block(AuthUser user, @RequestBody TargetBody b) {
        Target t = resolve(user, b);
        return blockTarget(user, t);
    }

    private Obj blockTarget(AuthUser user, Target t) {
        if (t.userId().equals(user.id())) throw Http.bad("You can't block yourself");
        UserAccount other = users.findById(t.userId()).orElseThrow(() -> Http.notFound("Person"));
        if (other.role == Role.admin || other.role == Role.teacher) {
            throw Http.bad("Staff accounts can't be blocked, because they post class and safety notices. Report them instead and your institution will review it.");
        }
        UserBlock existing = blocks.findByBlockerIdAndBlockedId(user.id(), t.userId()).orElse(null);
        if (existing != null) return Obj.of().with("id", existing.id).with("already", true);
        UserBlock k = new UserBlock();
        k.institutionId = user.institutionId();
        k.blockerId = user.id();
        k.blockedId = t.userId();
        k.hiddenIdentity = t.anonymous();
        k.source = t.source();
        blocks.save(k);
        return Obj.of().with("id", k.id).with("already", false);
    }

    @DeleteMapping("/blocks/{id}")
    @Transactional
    public void unblock(AuthUser user, @PathVariable String id) {
        UserBlock k = blocks.findById(id).filter(x -> x.blockerId.equals(user.id())).orElseThrow(() -> Http.notFound("Block"));
        blocks.delete(k);
    }

    // ---- Reporting --------------------------------------------------------------------------

    @PostMapping("/reports")
    @Transactional
    public Obj report(AuthUser user, @RequestBody TargetBody b) {
        Target t = resolve(user, b);
        if (t.userId().equals(user.id())) throw Http.bad("That's your own");
        String reason = Http.required(b.reason(), "reason").trim().toLowerCase(Locale.ROOT);
        if (!REASONS.contains(reason)) throw Http.bad("Pick a reason");
        if (reports.countByReporterIdAndCreatedAtAfter(user.id(), Instant.now().minus(Duration.ofDays(1))) >= 20) {
            throw Http.bad("You've sent a lot of reports today. Your institution is reviewing them.");
        }
        UserReport r = new UserReport();
        r.institutionId = user.institutionId();
        r.reporterId = user.id();
        r.reportedId = t.userId();
        r.reason = reason;
        r.details = Http.clip(b.details(), 1000);
        r.contextKind = t.kind();
        r.contextId = t.id();
        r.excerpt = Http.clip(t.excerpt(), 600);
        reports.save(r);
        // A reported post also counts as a flag, so enough reports hide it before anyone reviews.
        if ("post".equals(t.kind())) posts.findById(t.id()).ifPresent(p -> {
            p.flaggedBy.add(user.id());
            if (p.flaggedBy.size() >= 3) p.status = edu.campus.navigator.domain.Enums.PostStatus.hidden;
            posts.save(p);
        });
        List<String> moderators = users.findByInstitutionIdAndRole(user.institutionId(), Role.admin).stream().map(u -> u.id).toList();
        inbox.notify(user.institutionId(), moderators, NotificationKind.community, "New report to review",
                "Someone reported " + t.source() + " for " + reason.replace('_', ' ') + ".", "reports");
        boolean blocked = false;
        if (Boolean.TRUE.equals(b.block())) {
            UserAccount other = users.findById(t.userId()).orElse(null);
            if (other != null && other.role != Role.admin && other.role != Role.teacher) {
                blockTarget(user, t);
                blocked = true;
            }
        }
        return Obj.of().with("id", r.id).with("blocked", blocked);
    }

    /** Open reports for moderators (teachers and admins), newest first. */
    @GetMapping("/reports")
    public List<Obj> openReports(AuthUser user) {
        if (!user.canModerate()) throw Http.forbidden("Moderators only");
        List<UserReport> list = reports.findByInstitutionIdAndStatusOrderByCreatedAtDesc(user.institutionId(), "open");
        List<String> ids = new ArrayList<>();
        list.forEach(r -> { ids.add(r.reportedId); ids.add(r.reporterId); });
        Map<String, UserAccount> people = academics.usersById(ids);
        return list.stream().map(r -> Obj.of().with("id", r.id).with("reason", r.reason).with("details", r.details)
                .with("contextKind", r.contextKind).with("contextId", r.contextId).with("excerpt", r.excerpt)
                .with("createdAt", r.createdAt.toString())
                .with("reported", CommunityController.author(people.get(r.reportedId)))
                .with("reportedId", r.reportedId)
                .with("reporter", CommunityController.author(people.get(r.reporterId)))).toList();
    }

    @PostMapping("/reports/{id}/resolve")
    @Transactional
    public void resolveReport(AuthUser user, @PathVariable String id, @RequestBody Map<String, String> b) {
        if (!user.canModerate()) throw Http.forbidden("Moderators only");
        UserReport r = reports.findById(id).filter(x -> x.institutionId.equals(user.institutionId())).orElseThrow(() -> Http.notFound("Report"));
        String action = Http.required(b.get("action"), "action");
        if (!action.equals("dismiss") && !action.equals("actioned")) throw Http.bad("action must be dismiss or actioned");
        r.status = action.equals("dismiss") ? "dismissed" : "actioned";
        r.resolvedBy = user.id();
        r.resolvedAt = Instant.now();
        r.resolution = Http.clip(b.get("note"), 300);
        reports.save(r);
        inbox.notifyOne(r.institutionId, r.reporterId, NotificationKind.community, "Your report was reviewed",
                action.equals("actioned") ? "Thanks. Your institution took action." : "Thanks. Your institution looked at it and didn't find a rule broken.", null);
    }
}
