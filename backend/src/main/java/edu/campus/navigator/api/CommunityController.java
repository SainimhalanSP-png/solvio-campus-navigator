package edu.campus.navigator.api;

import edu.campus.navigator.domain.Academic.Course;
import edu.campus.navigator.domain.Academic.Enrollment;
import edu.campus.navigator.domain.Community.*;
import edu.campus.navigator.domain.Enums.*;
import edu.campus.navigator.domain.Institution;
import edu.campus.navigator.domain.Personal.StoredFile;
import edu.campus.navigator.domain.PoiEntity;
import edu.campus.navigator.domain.UserAccount;
import edu.campus.navigator.realtime.RealtimeHub;
import edu.campus.navigator.repo.Repositories.*;
import edu.campus.navigator.security.AuthUser;
import edu.campus.navigator.service.AcademicService;
import edu.campus.navigator.service.InboxService;
import edu.campus.navigator.service.Tx;
import edu.campus.navigator.util.Http;
import edu.campus.navigator.util.Obj;
import java.time.Instant;
import java.util.*;
import java.util.function.Function;
import java.util.stream.Collectors;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

/**
 * Campus community. Privacy rules: other users only ever see a display name and role (never email or
 * roll number); anonymous posts hide even that; lost & found contact goes through private threads; groups
 * are permission-based (course/department membership is automatic, project groups are owner-managed).
 */
@RestController
@RequestMapping("/api/v1/community")
public class CommunityController {
    private static final int HIDE_AFTER_FLAGS = 3;

    private final AcademicService academics; private final InboxService inbox; private final RealtimeHub hub;
    private final PostRepo posts; private final CommentRepo comments; private final PollVoteRepo votes;
    private final LostFoundRepo lostFound; private final ClaimRepo claims; private final ThreadRepo threads;
    private final ThreadMessageRepo threadMessages; private final EventRepo events; private final RsvpRepo rsvps;
    private final ClubRepo clubs; private final ClubMemberRepo clubMembers; private final GroupRepo groups;
    private final GroupMemberRepo groupMembers; private final GroupMessageRepo groupMessages; private final UserRepo users;
    private final CourseRepo courses; private final EnrollmentRepo enrollments; private final FileRepo files; private final PoiRepo pois;
    private final long maxPhotoBytes;
    private final edu.campus.navigator.service.BlockService blocking;

    public CommunityController(AcademicService academics, InboxService inbox, RealtimeHub hub, PostRepo posts, CommentRepo comments,
                               PollVoteRepo votes, LostFoundRepo lostFound, ClaimRepo claims, ThreadRepo threads,
                               ThreadMessageRepo threadMessages, EventRepo events, RsvpRepo rsvps, ClubRepo clubs,
                               ClubMemberRepo clubMembers, GroupRepo groups, GroupMemberRepo groupMembers,
                               GroupMessageRepo groupMessages, UserRepo users, CourseRepo courses, EnrollmentRepo enrollments,
                               FileRepo files, PoiRepo pois, @Value("${campus.uploads.max-photo-bytes}") long maxPhotoBytes,
                               edu.campus.navigator.service.BlockService blocking) {
        this.academics = academics; this.inbox = inbox; this.hub = hub; this.posts = posts; this.comments = comments; this.votes = votes;
        this.lostFound = lostFound; this.claims = claims; this.threads = threads; this.threadMessages = threadMessages;
        this.events = events; this.rsvps = rsvps; this.clubs = clubs; this.clubMembers = clubMembers; this.groups = groups;
        this.groupMembers = groupMembers; this.groupMessages = groupMessages; this.users = users; this.courses = courses;
        this.enrollments = enrollments; this.files = files; this.pois = pois; this.maxPhotoBytes = maxPhotoBytes;
        this.blocking = blocking;
    }

    // =========================================================================================
    // Feed
    // =========================================================================================

    @GetMapping("/posts")
    public List<Obj> feed(AuthUser user, @RequestParam(required = false) PostCategory category) {
        Set<String> hidden = blocking.hiddenFor(user.id());
        List<Post> list = posts.findByInstitutionIdAndStatusOrderByCreatedAtDesc(user.institutionId(), PostStatus.published).stream()
                .filter(p -> category == null || p.category == category)
                .filter(p -> !hidden.contains(p.authorId)).limit(100).toList();
        Map<String, UserAccount> authors = academics.usersById(list.stream().map(p -> p.authorId).toList());
        return list.stream().map(p -> postDto(p, authors.get(p.authorId), user)).toList();
    }

    public record PostBody(PostCategory category, String title, String body, List<String> pollOptions, Boolean anonymous) {}

    @PostMapping("/posts")
    @Transactional
    public Obj createPost(AuthUser user, @RequestBody PostBody b) {
        PostCategory cat = b.category() == null ? PostCategory.discussion : b.category();
        if ((cat == PostCategory.announcement || cat == PostCategory.notice) && !user.canModerate()) {
            throw Http.forbidden("Only teachers and staff can post announcements and notices");
        }
        Post p = new Post();
        p.institutionId = user.institutionId();
        p.authorId = user.id();
        p.category = cat;
        p.title = Http.required(Http.clip(b.title(), 140), "title");
        p.body = Http.clip(b.body(), 4000);
        p.anonymous = user.isStudent() && Boolean.TRUE.equals(b.anonymous()) && cat != PostCategory.event;
        if (cat == PostCategory.poll) {
            List<String> opts = Optional.ofNullable(b.pollOptions()).orElse(List.of()).stream()
                    .map(o -> Http.clip(o, 80)).filter(Objects::nonNull).distinct().limit(6).toList();
            if (opts.size() < 2) throw Http.bad("A poll needs at least two options");
            p.pollOptions = new ArrayList<>(opts);
        }
        posts.save(p);
        return postDto(p, user.account(), user);
    }

    @GetMapping("/posts/{id}")
    public Obj post(AuthUser user, @PathVariable String id) {
        Post p = visiblePost(user, id);
        Set<String> hidden = blocking.hiddenFor(user.id());
        if (hidden.contains(p.authorId) && !user.canModerate()) throw Http.notFound("Post");
        List<PostComment> cs = comments.findByPostIdOrderByCreatedAt(p.id).stream().filter(c -> !c.removed)
                .filter(c -> !hidden.contains(c.authorId)).toList();
        List<String> authorIds = new ArrayList<>(cs.stream().map(c -> c.authorId).toList());
        authorIds.add(p.authorId);
        Map<String, UserAccount> authors = academics.usersById(authorIds);
        return postDto(p, authors.get(p.authorId), user).with("comments", cs.stream().map(c -> Obj.of()
                .with("id", c.id).with("body", c.body).with("createdAt", c.createdAt.toString())
                .with("author", c.anonymous ? anonymousAuthor() : author(authors.get(c.authorId)))
                .with("mine", c.authorId.equals(user.id()))
                .with("canDelete", c.authorId.equals(user.id()) || user.canModerate())).toList());
    }

    @PostMapping("/posts/{id}/comments")
    @Transactional
    public Obj comment(AuthUser user, @PathVariable String id, @RequestBody Map<String, Object> b) {
        Post p = visiblePost(user, id);
        if (blocking.between(user.id(), p.authorId)) throw Http.forbidden("You can't reply to this post");
        PostComment c = new PostComment();
        c.institutionId = user.institutionId();
        c.postId = p.id;
        c.authorId = user.id();
        c.body = Http.required(Http.clip((String) b.get("body"), 1500), "body");
        c.anonymous = user.isStudent() && Boolean.TRUE.equals(b.get("anonymous"));
        comments.save(c);
        if (!p.authorId.equals(user.id())) {
            inbox.notifyOne(p.institutionId, p.authorId, NotificationKind.community, "New reply to “" + p.title + "”",
                    c.body.length() > 120 ? c.body.substring(0, 117) + "…" : c.body, "post:" + p.id);
        }
        return Obj.of().with("id", c.id);
    }

    @DeleteMapping("/comments/{id}")
    @Transactional
    public void deleteComment(AuthUser user, @PathVariable String id) {
        PostComment c = comments.findById(id).orElseThrow(() -> Http.notFound("Comment"));
        Http.requireSame(user.institutionId(), c.institutionId, "Comment");
        if (!c.authorId.equals(user.id()) && !user.canModerate()) throw Http.forbidden("You can only delete your own comments");
        c.removed = true;
        comments.save(c);
    }

    @PostMapping("/posts/{id}/vote")
    @Transactional
    public Obj vote(AuthUser user, @PathVariable String id, @RequestBody Map<String, Integer> b) {
        Post p = visiblePost(user, id);
        int option = Optional.ofNullable(b.get("option")).orElse(-1);
        if (p.category != PostCategory.poll || option < 0 || option >= p.pollOptions.size()) throw Http.bad("Invalid option");
        PollVote v = votes.findByPostIdAndVoterId(p.id, user.id()).orElseGet(() -> {
            PollVote n = new PollVote();
            n.institutionId = user.institutionId();
            n.postId = p.id;
            n.voterId = user.id();
            return n;
        });
        v.optionIndex = option;
        votes.save(v);
        return postDto(p, users.findById(p.authorId).orElse(null), user);
    }

    @PostMapping("/posts/{id}/like")
    @Transactional
    public Obj like(AuthUser user, @PathVariable String id) {
        Post p = visiblePost(user, id);
        if (!p.likedBy.remove(user.id())) p.likedBy.add(user.id());
        posts.save(p);
        return Obj.of().with("likes", p.likedBy.size()).with("liked", p.likedBy.contains(user.id()));
    }

    /** Anyone can flag; after a few independent flags the post is hidden until a teacher/admin reviews it. */
    @PostMapping("/posts/{id}/flag")
    @Transactional
    public void flag(AuthUser user, @PathVariable String id) {
        Post p = visiblePost(user, id);
        p.flaggedBy.add(user.id());
        if (p.flaggedBy.size() >= HIDE_AFTER_FLAGS) p.status = PostStatus.hidden;
        posts.save(p);
    }

    @DeleteMapping("/posts/{id}")
    @Transactional
    public void deletePost(AuthUser user, @PathVariable String id) {
        Post p = posts.findById(id).orElseThrow(() -> Http.notFound("Post"));
        Http.requireSame(user.institutionId(), p.institutionId, "Post");
        if (!p.authorId.equals(user.id()) && !user.canModerate()) throw Http.forbidden("You can only delete your own posts");
        p.status = PostStatus.removed;
        posts.save(p);
    }

    /** Moderation queue: hidden posts and anything flagged. Teachers and admins only. */
    @GetMapping("/moderation")
    public List<Obj> moderationQueue(AuthUser user) {
        if (!user.canModerate()) throw Http.forbidden("Moderators only");
        List<Post> list = new ArrayList<>(posts.findByInstitutionIdAndStatusOrderByCreatedAtDesc(user.institutionId(), PostStatus.hidden));
        posts.findByInstitutionIdAndStatusOrderByCreatedAtDesc(user.institutionId(), PostStatus.published).stream()
                .filter(p -> !p.flaggedBy.isEmpty()).forEach(list::add);
        Map<String, UserAccount> authors = academics.usersById(list.stream().map(p -> p.authorId).toList());
        // Moderators see the real author even for anonymous posts, to act on abuse.
        return list.stream().map(p -> postDto(p, authors.get(p.authorId), user).with("flags", p.flaggedBy.size())
                .with("realAuthor", author(authors.get(p.authorId)))).toList();
    }

    @PostMapping("/posts/{id}/moderate")
    @Transactional
    public void moderate(AuthUser user, @PathVariable String id, @RequestBody Map<String, String> b) {
        if (!user.canModerate()) throw Http.forbidden("Moderators only");
        Post p = posts.findById(id).orElseThrow(() -> Http.notFound("Post"));
        Http.requireSame(user.institutionId(), p.institutionId, "Post");
        switch (Http.required(b.get("action"), "action")) {
            case "restore" -> { p.status = PostStatus.published; p.flaggedBy.clear(); }
            case "remove" -> {
                p.status = PostStatus.removed;
                inbox.notifyOne(p.institutionId, p.authorId, NotificationKind.community, "Your post was removed",
                        "“" + p.title + "” was removed by a moderator." + (b.get("note") != null ? " Reason: " + b.get("note") : ""), null);
            }
            default -> throw Http.bad("action must be restore or remove");
        }
        p.moderationNote = Http.clip(b.get("note"), 300);
        posts.save(p);
    }

    private Post visiblePost(AuthUser user, String id) {
        Post p = posts.findById(id).orElseThrow(() -> Http.notFound("Post"));
        Http.requireSame(user.institutionId(), p.institutionId, "Post");
        if (p.status != PostStatus.published && !user.canModerate()) throw Http.notFound("Post");
        return p;
    }

    private Obj postDto(Post p, UserAccount author, AuthUser viewer) {
        Obj o = Obj.of().with("id", p.id).with("category", p.category.name()).with("title", p.title).with("body", p.body)
                .with("createdAt", p.createdAt.toString()).with("status", p.status.name())
                .with("author", p.anonymous ? anonymousAuthor() : author(author))
                .with("mine", p.authorId.equals(viewer.id()))
                .with("canDelete", p.authorId.equals(viewer.id()) || viewer.canModerate())
                .with("likes", p.likedBy.size()).with("liked", p.likedBy.contains(viewer.id()))
                .with("flagged", p.flaggedBy.contains(viewer.id()))
                .with("commentCount", comments.countByPostIdAndRemovedFalse(p.id));
        if (p.category == PostCategory.poll) {
            List<PollVote> vs = votes.findByPostId(p.id);
            int[] counts = new int[p.pollOptions.size()];
            Integer mine = null;
            for (PollVote v : vs) {
                if (v.optionIndex < counts.length) counts[v.optionIndex]++;
                if (v.voterId.equals(viewer.id())) mine = v.optionIndex;
            }
            List<Obj> opts = new ArrayList<>();
            for (int i = 0; i < counts.length; i++) opts.add(Obj.of().with("text", p.pollOptions.get(i)).with("votes", counts[i]));
            o.with("poll", Obj.of().with("options", opts).with("total", vs.size()).with("myVote", mine));
        }
        return o;
    }

    static Obj author(UserAccount u) {
        if (u == null) return Obj.of().with("name", "Former member").with("role", "student");
        return Obj.of().with("id", u.id).with("name", AcademicService.displayName(u)).with("role", u.role.name()).with("avatarColor", u.avatarColor).with("photoVersion", u.photoVersion)
                .with("department", u.department);
    }

    static Obj anonymousAuthor() { return Obj.of().with("name", "Anonymous student").with("role", "student").with("anonymous", true); }

    // =========================================================================================
    // Lost & found
    // =========================================================================================

    @GetMapping("/lost-found")
    public List<Obj> lostFoundList(AuthUser user, @RequestParam(required = false) LostFoundType type,
                                   @RequestParam(defaultValue = "false") boolean includeResolved) {
        Set<String> hidden = blocking.hiddenFor(user.id());
        return lostFound.findByInstitutionIdOrderByCreatedAtDesc(user.institutionId()).stream()
                .filter(i -> !hidden.contains(i.reporterId))
                .filter(i -> type == null || i.type == type)
                .filter(i -> includeResolved || i.status != LostFoundStatus.resolved)
                .map(i -> itemDto(i, user)).toList();
    }

    public record ItemBody(LostFoundType type, String title, String description, String category, String poiId,
                           String occurredAt, String photoBase64, String photoType, String verificationQuestion) {}

    @PostMapping("/lost-found")
    @Transactional
    public Obj report(AuthUser user, @RequestBody ItemBody b) {
        LostFoundItem i = new LostFoundItem();
        i.institutionId = user.institutionId();
        i.reporterId = user.id();
        i.type = b.type() == null ? LostFoundType.lost : b.type();
        i.title = Http.required(Http.clip(b.title(), 100), "title");
        i.description = Http.clip(b.description(), 1500);
        i.category = Http.clip(b.category(), 40);
        if (b.poiId() != null && !b.poiId().isBlank()) {
            PoiEntity p = pois.findById(b.poiId()).filter(x -> x.institutionId.equals(user.institutionId()))
                    .orElseThrow(() -> Http.bad("Unknown place"));
            i.poiId = p.id;
            i.nodeId = p.nodeId;
        }
        i.occurredAt = b.occurredAt() == null || b.occurredAt().isBlank() ? Instant.now() : Instant.parse(b.occurredAt());
        if (b.photoBase64() != null && !b.photoBase64().isBlank()) {
            byte[] photo = Base64.getDecoder().decode(b.photoBase64().replaceFirst("^data:[^,]*,", ""));
            if (photo.length > maxPhotoBytes) throw Http.bad("Photo is too large — keep it under 1.5 MB");
            i.photo = photo;
            i.photoType = b.photoType() == null ? "image/jpeg" : b.photoType();
        }
        i.verificationQuestion = i.type == LostFoundType.found ? Http.clip(b.verificationQuestion(), 200) : null;
        lostFound.save(i);
        return itemDto(i, user);
    }

    @GetMapping("/lost-found/{id}")
    public Obj item(AuthUser user, @PathVariable String id) {
        LostFoundItem i = findItem(user, id);
        Obj o = itemDto(i, user);
        if (i.reporterId.equals(user.id())) {
            List<LostFoundClaim> cs = claims.findByItemId(i.id);
            Map<String, UserAccount> claimants = academics.usersById(cs.stream().map(c -> c.claimantId).toList());
            o.with("claims", cs.stream().map(c -> Obj.of().with("id", c.id).with("message", c.message).with("answer", c.answer)
                    .with("status", c.status.name()).with("threadId", c.threadId).with("createdAt", c.createdAt.toString())
                    .with("claimant", author(claimants.get(c.claimantId)))).toList());
        } else {
            claims.findByItemIdAndClaimantId(i.id, user.id()).ifPresent(c ->
                    o.with("myClaim", Obj.of().with("id", c.id).with("status", c.status.name()).with("threadId", c.threadId)));
        }
        return o;
    }

    @GetMapping("/lost-found/{id}/photo")
    @Transactional(readOnly = true)
    public ResponseEntity<byte[]> photo(AuthUser user, @PathVariable String id) {
        LostFoundItem i = findItem(user, id);
        if (i.photo == null) throw Http.notFound("Photo");
        return ResponseEntity.ok().contentType(MediaType.parseMediaType(i.photoType)).body(i.photo);
    }

    /** "This is mine" / "I found it": opens a private thread with the reporter (no contact details exchanged). */
    @PostMapping("/lost-found/{id}/claim")
    @Transactional
    public Obj claim(AuthUser user, @PathVariable String id, @RequestBody Map<String, String> b) {
        LostFoundItem i = findItem(user, id);
        if (i.reporterId.equals(user.id())) throw Http.bad("This is your own listing");
        if (blocking.between(user.id(), i.reporterId)) throw Http.forbidden("You can't contact this person");
        if (i.status == LostFoundStatus.resolved) throw Http.bad("This listing is already resolved");
        if (claims.findByItemIdAndClaimantId(i.id, user.id()).isPresent()) throw Http.conflict("You already responded to this listing");
        LostFoundClaim c = new LostFoundClaim();
        c.institutionId = user.institutionId();
        c.itemId = i.id;
        c.claimantId = user.id();
        c.message = Http.required(Http.clip(b.get("message"), 1000), "message");
        c.answer = Http.clip(b.get("answer"), 500);
        MessageThread t = openThread(user.institutionId(), user.id(), i.reporterId,
                (i.type == LostFoundType.found ? "Claim: " : "Found: ") + i.title, "lostfound:" + i.id);
        c.threadId = t.id;
        claims.save(c);
        postToThread(t, user.id(), c.message + (c.answer != null ? "\n\nVerification answer: " + c.answer : ""));
        inbox.notifyOne(i.institutionId, i.reporterId, NotificationKind.lostFound,
                i.type == LostFoundType.found ? "Someone says “" + i.title + "” is theirs" : "Someone may have found your " + i.title,
                "Open the listing to review and reply privately.", "lostfound:" + i.id);
        return Obj.of().with("id", c.id).with("threadId", t.id);
    }

    @PostMapping("/lost-found/claims/{claimId}/decide")
    @Transactional
    public void decide(AuthUser user, @PathVariable String claimId, @RequestBody Map<String, Boolean> b) {
        LostFoundClaim c = claims.findById(claimId).orElseThrow(() -> Http.notFound("Claim"));
        LostFoundItem i = findItem(user, c.itemId);
        if (!i.reporterId.equals(user.id())) throw Http.notFound("Claim");
        boolean approve = Boolean.TRUE.equals(b.get("approve"));
        c.status = approve ? ClaimStatus.approved : ClaimStatus.rejected;
        claims.save(c);
        if (approve) {
            i.status = LostFoundStatus.claimed;
            lostFound.save(i);
        }
        inbox.notifyOne(i.institutionId, c.claimantId, NotificationKind.lostFound,
                approve ? "Claim verified: " + i.title : "Claim not verified: " + i.title,
                approve ? "Arrange the hand-over in your private conversation." : "The reporter couldn't verify the claim.",
                "thread:" + c.threadId);
    }

    @PostMapping("/lost-found/{id}/resolve")
    @Transactional
    public Obj resolveItem(AuthUser user, @PathVariable String id) {
        LostFoundItem i = findItem(user, id);
        if (!i.reporterId.equals(user.id()) && !user.canModerate()) throw Http.forbidden("Only the person who posted it can mark it resolved");
        i.status = LostFoundStatus.resolved;
        i.resolvedAt = Instant.now();
        lostFound.save(i);
        return itemDto(i, user);
    }

    private LostFoundItem findItem(AuthUser user, String id) {
        LostFoundItem i = lostFound.findById(id).orElseThrow(() -> Http.notFound("Listing"));
        Http.requireSame(user.institutionId(), i.institutionId, "Listing");
        return i;
    }

    private Obj itemDto(LostFoundItem i, AuthUser viewer) {
        PoiEntity p = i.poiId == null ? null : pois.findById(i.poiId).orElse(null);
        return Obj.of().with("id", i.id).with("type", i.type.name()).with("title", i.title).with("description", i.description)
                .with("category", i.category).with("poiId", i.poiId).with("nodeId", i.nodeId)
                .with("placeName", p == null ? null : p.name)
                .with("occurredAt", i.occurredAt == null ? null : i.occurredAt.toString()).with("createdAt", i.createdAt.toString())
                .with("hasPhoto", i.photoType != null).with("status", i.status.name())
                .with("verificationQuestion", i.verificationQuestion)
                .with("mine", i.reporterId.equals(viewer.id()));
    }

    // =========================================================================================
    // Private threads
    // =========================================================================================

    /** Link that marks a chat started from someone's profile, as opposed to a lost & found conversation. */
    private static final String CHAT_LINK = "chat";

    @GetMapping("/threads")
    public List<Obj> myThreads(AuthUser user) {
        Set<String> hidden = blocking.hiddenFor(user.id());
        List<MessageThread> list = threads.findByUserAOrUserBOrderByLastMessageAtDesc(user.id(), user.id()).stream()
                .filter(t -> !hidden.contains(other(t, user.id())))
                // Someone else's request reaches you only once it has a message, and disappears if you decline it.
                .filter(t -> user.id().equals(t.requesterId) || t.status == null
                        || ("pending".equals(t.status) && threadMessages.findFirstByThreadIdOrderByCreatedAtDesc(t.id).isPresent()))
                .toList();
        Map<String, UserAccount> others = academics.usersById(list.stream().map(t -> other(t, user.id())).toList());
        return list.stream().map(t -> threadDto(t, user, others.get(other(t, user.id())))).toList();
    }

    @GetMapping("/threads/{id}")
    public Obj thread(AuthUser user, @PathVariable String id) {
        MessageThread t = myThread(user, id);
        return threadDto(t, user, users.findById(other(t, user.id())).orElse(null));
    }

    private Obj threadDto(MessageThread t, AuthUser viewer, UserAccount with) {
        boolean byMe = viewer.id().equals(t.requesterId);
        // The person who was asked never learns that they declined is visible to the other side: the asker keeps seeing "sent".
        String status = t.status == null ? "accepted" : "declined".equals(t.status) && byMe ? "pending" : t.status;
        Optional<ThreadMessage> last = threadMessages.findFirstByThreadIdOrderByCreatedAtDesc(t.id);
        boolean sentRequest = byMe && last.isPresent();
        boolean canSend = !blocking.between(t.userA, t.userB) && ("accepted".equals(status) || (byMe && !sentRequest));
        return Obj.of().with("id", t.id).with("subject", t.subject).with("contextLink", t.contextLink)
                .with("chat", CHAT_LINK.equals(t.contextLink)).with("status", status).with("requestedByMe", byMe)
                .with("canSend", canSend)
                .with("lastMessage", last.map(CommunityController::preview).orElse(null))
                // Presence only once both people have agreed to talk.
                .with("online", "accepted".equals(status) && with != null && hub.online(with.id))
                .with("lastSeenAt", "accepted".equals(status) && with != null && with.lastSeenAt != null ? with.lastSeenAt.toString() : null)
                .with("lastMessageAt", t.lastMessageAt == null ? null : t.lastMessageAt.toString())
                .with("with", author(with));
    }

    private static String other(MessageThread t, String me) { return t.userA.equals(me) ? t.userB : t.userA; }

    /** Starts (or reopens) a chat with another student. Nothing reaches them until the first message is sent. */
    @PostMapping("/chats")
    @Transactional
    public Obj startChat(AuthUser user, @RequestBody Map<String, String> b) {
        String otherId = Http.required(b.get("userId"), "userId");
        if (otherId.equals(user.id())) throw Http.bad("You can't chat with yourself");
        UserAccount o = users.findById(otherId).filter(u -> user.institutionId().equals(u.institutionId)).orElseThrow(() -> Http.notFound("Person"));
        if (!user.isStudent() || o.role != Role.student) throw Http.forbidden("Chats are between students. Use class groups to reach staff.");
        if (blocking.between(user.id(), otherId)) throw Http.forbidden("You can't message this person");
        MessageThread t = threads.findFirstByUserAAndUserBAndContextLink(user.id(), otherId, CHAT_LINK)
                .or(() -> threads.findFirstByUserAAndUserBAndContextLink(otherId, user.id(), CHAT_LINK))
                .orElseGet(() -> {
                    MessageThread n = openThread(user.institutionId(), user.id(), otherId, "Chat", CHAT_LINK);
                    n.status = "pending";
                    n.requesterId = user.id();
                    return threads.save(n);
                });
        return threadDto(t, user, o);
    }

    @PostMapping("/threads/{id}/accept")
    @Transactional
    public Obj acceptChat(AuthUser user, @PathVariable String id) {
        MessageThread t = pendingForMe(user, id);
        t.status = null;
        threads.save(t);
        inbox.notifyOne(t.institutionId, t.requesterId, NotificationKind.message, user.name() + " accepted your chat request",
                "You can now chat with each other.", "thread:" + t.id);
        return threadDto(t, user, users.findById(t.requesterId).orElse(null));
    }

    @PostMapping("/threads/{id}/decline")
    @Transactional
    public void declineChat(AuthUser user, @PathVariable String id) {
        MessageThread t = pendingForMe(user, id);
        t.status = "declined";
        threads.save(t);
    }

    private MessageThread pendingForMe(AuthUser user, String id) {
        MessageThread t = myThread(user, id);
        if (!"pending".equals(t.status) || user.id().equals(t.requesterId)) throw Http.bad("There's no chat request to answer here");
        return t;
    }

    @GetMapping("/threads/{id}/messages")
    public List<Obj> threadMessages(AuthUser user, @PathVariable String id) {
        MessageThread t = myThread(user, id);
        if (blocking.between(t.userA, t.userB)) throw Http.forbidden("This conversation is closed because one of you blocked the other");
        List<ThreadMessage> list = threadMessages.findByThreadIdOrderByCreatedAt(t.id);
        Map<String, StoredFile> attached = files.findAllById(list.stream().map(m -> m.fileId).filter(Objects::nonNull).toList()).stream()
                .collect(Collectors.toMap(f -> f.id, Function.identity()));
        return list.stream().map(m -> threadMessageDto(m, user, attached.get(m.fileId))).toList();
    }

    private static String preview(ThreadMessage m) {
        if (m.body != null && !m.body.isBlank()) return m.body;
        return "audio".equals(m.kind) ? "🎤 Voice message" : "image".equals(m.kind) ? "📷 Photo" : m.fileId != null ? "📎 File" : "";
    }

    private Obj threadMessageDto(ThreadMessage m, AuthUser viewer, StoredFile f) {
        Obj o = Obj.of().with("id", m.id).with("body", m.body).with("createdAt", m.createdAt.toString())
                .with("mine", m.authorId.equals(viewer.id())).with("kind", m.kind);
        if (f != null) {
            o.with("file", Obj.of().with("id", f.id).with("name", f.fileName).with("contentType", f.contentType).with("size", f.sizeBytes));
        }
        if ("audio".equals(m.kind)) {
            o.with("durationMs", m.durationMs).with("waveform", m.waveform == null || m.waveform.isBlank() ? List.of()
                    : Arrays.stream(m.waveform.split(",")).map(String::trim).filter(x -> !x.isEmpty()).map(Integer::parseInt).toList());
        }
        return o;
    }

    /** "Typing…": goes straight to the other person's open app; nothing is stored. Only in accepted chats. */
    @PostMapping("/threads/{id}/typing")
    public void typing(AuthUser user, @PathVariable String id) {
        MessageThread t = myThread(user, id);
        if (t.status != null || blocking.between(t.userA, t.userB)) return;
        hub.toUser(other(t, user.id()), "TYPING", "threadId", t.id);
    }

    @PostMapping("/threads/{id}/messages")
    @Transactional
    public Obj sendThreadMessage(AuthUser user, @PathVariable String id, @RequestBody Map<String, Object> b) {
        MessageThread t = myThread(user, id);
        if (blocking.between(t.userA, t.userB)) throw Http.forbidden("You can't message this person");
        boolean request = false;
        if (t.status != null) {
            boolean byMe = user.id().equals(t.requesterId);
            if (!byMe) throw Http.forbidden("Accept the chat request to reply");
            if (threadMessages.findFirstByThreadIdOrderByCreatedAtDesc(t.id).isPresent()) {
                throw Http.forbidden("Your request is sent. You can write again once they accept it.");
            }
            request = true;
        }
        String text = b.get("body") instanceof String x ? Http.clip(x.trim(), 2000) : null;
        if (text != null && text.isEmpty()) text = null;
        StoredFile file = null;
        String kind = null;
        if (b.get("fileId") instanceof String fid && !fid.isBlank()) {
            file = files.findById(fid).filter(f -> f.ownerId.equals(user.id())).orElseThrow(() -> Http.notFound("File"));
            kind = b.get("kind") instanceof String k && Set.of("image", "file", "audio").contains(k) ? k
                    : file.contentType != null && file.contentType.startsWith("image/") ? "image" : "file";
        }
        if (text == null && file == null) throw Http.bad("Message is empty");
        ThreadMessage m = new ThreadMessage();
        m.institutionId = t.institutionId;
        m.threadId = t.id;
        m.authorId = user.id();
        m.body = text;
        if (file != null) {
            if (file.sharedThreadId != null && !file.sharedThreadId.equals(t.id)) {
                // Already sent in another chat: send a copy, so that chat keeps its own.
                StoredFile copy = new StoredFile();
                copy.institutionId = file.institutionId;
                copy.ownerId = file.ownerId;
                copy.fileName = file.fileName;
                copy.contentType = file.contentType;
                copy.sizeBytes = file.sizeBytes;
                copy.content = file.content;
                copy.chatOnly = true;
                file = copy;
            }
            file.sharedThreadId = t.id;
            file = files.save(file);
            m.fileId = file.id;
            m.kind = kind;
            if ("audio".equals(kind)) {
                m.durationMs = b.get("durationMs") instanceof Number n ? (int) Math.min(n.longValue(), 30 * 60_000L) : null;
                if (b.get("waveform") instanceof List<?> w) {
                    m.waveform = w.stream().filter(Number.class::isInstance).limit(120)
                            .map(x -> String.valueOf(Math.max(0, Math.min(100, ((Number) x).intValue())))).collect(Collectors.joining(","));
                }
            }
        }
        threadMessages.save(m);
        t.lastMessageAt = Instant.now();
        threads.save(t);
        String other = other(t, user.id());
        // A declined request stays quiet: the asker can't tell it was declined, and the other person isn't bothered again.
        if (!"declined".equals(t.status)) {
            String p = preview(m);
            String preview = p.length() > 120 ? p.substring(0, 117) + "…" : p;
            inbox.notifyOne(t.institutionId, other, NotificationKind.message,
                    request ? user.name() + " wants to chat" : user.name() + " · " + t.subject, preview, "thread:" + t.id);
        }
        return threadMessageDto(m, user, file);
    }

    private MessageThread myThread(AuthUser user, String id) {
        MessageThread t = threads.findById(id).orElseThrow(() -> Http.notFound("Conversation"));
        if (!t.userA.equals(user.id()) && !t.userB.equals(user.id())) throw Http.notFound("Conversation");
        return t;
    }

    private MessageThread openThread(String inst, String a, String b, String subject, String link) {
        MessageThread t = new MessageThread();
        t.institutionId = inst;
        t.userA = a;
        t.userB = b;
        t.subject = subject;
        t.contextLink = link;
        t.lastMessageAt = Instant.now();
        return threads.save(t);
    }

    private ThreadMessage postToThread(MessageThread t, String author, String body) {
        ThreadMessage m = new ThreadMessage();
        m.institutionId = t.institutionId;
        m.threadId = t.id;
        m.authorId = author;
        m.body = body;
        threadMessages.save(m);
        t.lastMessageAt = Instant.now();
        threads.save(t);
        return m;
    }

    // =========================================================================================
    // Events (talks, workshops, hackathons…). Whoever creates one runs it: they choose whether
    // people join at once or ask first, cap the numbers, and admit or turn away requests.
    // =========================================================================================

    private static final Set<String> JOIN_MODES = Set.of("open", "approval");

    @GetMapping("/events")
    public List<Obj> eventsList(AuthUser user) {
        Map<String, EventRsvp> mine = rsvps.findByUserId(user.id()).stream().collect(Collectors.toMap(r -> r.eventId, Function.identity(), (a, b) -> a));
        Map<String, PoiEntity> poiMap = academics.poisById(user.institutionId());
        Map<String, Club> clubMap = clubs.findByInstitutionIdOrderByName(user.institutionId()).stream()
                .collect(Collectors.toMap(c -> c.id, Function.identity()));
        return events.findByInstitutionIdAndEndsAtAfterOrderByStartsAt(user.institutionId(), Instant.now()).stream()
                .map(e -> eventDto(e, poiMap, clubMap, mine.get(e.id), user)).toList();
    }

    /** Everything about one event, past or upcoming, with who is going and (for organisers) who is asking. */
    @GetMapping("/events/{id}")
    public Obj event(AuthUser user, @PathVariable String id) {
        CampusEvent e = findEvent(user, id);
        Club club = e.clubId == null ? null : clubs.findById(e.clubId).orElse(null);
        Obj o = eventDto(e, academics.poisById(user.institutionId()), club == null ? Map.of() : Map.of(club.id, club),
                rsvps.findByEventIdAndUserId(e.id, user.id()).orElse(null), user);
        List<EventRsvp> all = rsvps.findByEventId(e.id);
        Set<String> hidden = blocking.hiddenFor(user.id());
        Map<String, UserAccount> people = academics.usersById(all.stream().map(r -> r.userId).toList());
        boolean manage = canManageEvent(user, e, club);
        o.with("attendees", all.stream().filter(r -> !isPending(r.status)).filter(r -> !hidden.contains(r.userId))
                .sorted(Comparator.comparing((EventRsvp r) -> r.createdAt))
                .map(r -> author(people.get(r.userId)).with("since", r.createdAt.toString())).toList());
        if (manage) {
            o.with("requests", all.stream().filter(r -> isPending(r.status)).sorted(Comparator.comparing((EventRsvp r) -> r.createdAt))
                    .map(r -> Obj.of().with("user", author(people.get(r.userId))).with("note", r.note).with("at", r.createdAt.toString())).toList());
        }
        UserAccount creator = e.createdBy == null ? null : users.findById(e.createdBy).orElse(null);
        o.with("createdByUser", creator == null ? null : author(creator));
        if (club != null) o.with("club", Obj.of().with("id", club.id).with("name", club.name).with("category", club.category));
        return o;
    }

    public record EventBody(String title, String description, EventCategory category, String startsAt, String endsAt,
                            String poiId, String organizer, String clubId, String registrationUrl, String joinMode, Integer capacity,
                            String requirements, String prizes, String teamSize, String contact, String registrationClosesAt) {}

    /** Anyone can organise an event. A club event can only be made by that club's lead. */
    @PostMapping("/events")
    @Transactional
    public Obj createEvent(AuthUser user, @RequestBody EventBody b) {
        Club club = b.clubId() == null || b.clubId().isBlank() ? null
                : clubs.findById(b.clubId()).filter(c -> c.institutionId.equals(user.institutionId())).orElseThrow(() -> Http.notFound("Club"));
        if (club != null && !user.id().equals(club.leadId) && !user.isAdmin()) throw Http.forbidden("Only the club lead can add club events");
        CampusEvent e = new CampusEvent();
        e.institutionId = user.institutionId();
        e.createdBy = user.id();
        e.clubId = club == null ? null : club.id;
        applyEvent(e, b, user, true);
        events.save(e);
        // The organiser is going to their own event.
        EventRsvp r = new EventRsvp();
        r.institutionId = user.institutionId();
        r.eventId = e.id;
        r.userId = user.id();
        r.status = "going";
        rsvps.save(r);
        return eventDto(e, academics.poisById(user.institutionId()), club == null ? Map.of() : Map.of(club.id, club), r, user);
    }

    @PutMapping("/events/{id}")
    @Transactional
    public Obj updateEvent(AuthUser user, @PathVariable String id, @RequestBody EventBody b) {
        CampusEvent e = findEvent(user, id);
        Club club = e.clubId == null ? null : clubs.findById(e.clubId).orElse(null);
        if (!canManageEvent(user, e, club)) throw Http.forbidden("Only the organisers can change this event");
        String before = e.joinMode;
        applyEvent(e, b, user, false);
        events.save(e);
        // Switching to "anyone can join": everyone who was waiting is let in (as long as there is room).
        if ("approval".equals(before) && "open".equals(e.joinMode)) {
            for (EventRsvp r : rsvps.findByEventId(e.id)) {
                if (isPending(r.status) && hasRoom(e)) admitToEvent(e, r, user);
            }
        }
        return event(user, id);
    }

    private void applyEvent(CampusEvent e, EventBody b, AuthUser user, boolean creating) {
        if (creating || b.title() != null) e.title = Http.required(Http.clip(b.title(), 120), "title");
        if (creating || b.description() != null) e.description = Http.clip(b.description(), 2000);
        if (creating || b.category() != null) e.category = b.category() == null ? EventCategory.other : b.category();
        if (creating || b.startsAt() != null) e.startsAt = Instant.parse(Http.required(b.startsAt(), "startsAt"));
        if (b.endsAt() != null) e.endsAt = Instant.parse(b.endsAt());
        if (e.endsAt == null) e.endsAt = e.startsAt.plusSeconds(7200);
        if (!e.endsAt.isAfter(e.startsAt)) throw Http.bad("The event must end after it starts");
        if (creating || b.poiId() != null) {
            e.poiId = b.poiId() == null || b.poiId().isBlank() ? null : pois.findById(b.poiId())
                    .filter(p -> p.institutionId.equals(user.institutionId())).map(p -> p.id).orElseThrow(() -> Http.bad("Unknown venue"));
        }
        if (creating || b.organizer() != null) e.organizer = blankToNull(Http.clip(b.organizer(), 80));
        if (creating || b.registrationUrl() != null) {
            String url = blankToNull(Http.clip(b.registrationUrl(), 300));
            if (url != null && !url.matches("^https?://.+")) throw Http.bad("Registration link must start with http:// or https://");
            e.registrationUrl = url;
        }
        if (creating || b.joinMode() != null) e.joinMode = b.joinMode() != null && JOIN_MODES.contains(b.joinMode()) ? b.joinMode() : "open";
        if (creating || b.capacity() != null) {
            Integer cap = b.capacity() == null || b.capacity() <= 0 ? null : Math.min(b.capacity(), 100_000);
            if (cap != null && !creating && goingCount(e.id) > cap) throw Http.bad(goingCount(e.id) + " people are already going. Set a limit of at least that.");
            e.capacity = cap;
        }
        if (creating || b.requirements() != null) e.requirements = blankToNull(Http.clip(b.requirements(), 1000));
        if (creating || b.prizes() != null) e.prizes = blankToNull(Http.clip(b.prizes(), 1000));
        if (creating || b.teamSize() != null) e.teamSize = blankToNull(Http.clip(b.teamSize(), 40));
        if (creating || b.contact() != null) e.contact = blankToNull(Http.clip(b.contact(), 120));
        if (creating || b.registrationClosesAt() != null) {
            e.registrationClosesAt = b.registrationClosesAt() == null || b.registrationClosesAt().isBlank() ? null : Instant.parse(b.registrationClosesAt());
            if (e.registrationClosesAt != null && e.registrationClosesAt.isAfter(e.endsAt)) throw Http.bad("Sign-ups must close before the event ends");
        }
    }

    public record JoinBody(String note) {}

    /**
     * Join, ask to join, leave, or take back a request, depending on where you stand. Open events
     * let you in at once; "approval" events send your request to the organisers.
     */
    @PostMapping("/events/{id}/rsvp")
    @Transactional
    public Obj rsvp(AuthUser user, @PathVariable String id, @RequestBody(required = false) JoinBody b) {
        CampusEvent e = findEvent(user, id);
        Club club = e.clubId == null ? null : clubs.findById(e.clubId).orElse(null);
        Optional<EventRsvp> existing = rsvps.findByEventIdAndUserId(e.id, user.id());
        EventRsvp mine = null;
        if (existing.isPresent()) {
            rsvps.delete(existing.get());
        } else {
            if (!e.endsAt.isAfter(Instant.now())) throw Http.bad("This event has already finished");
            if (e.registrationClosesAt != null && Instant.now().isAfter(e.registrationClosesAt)) throw Http.bad("Sign-ups for this event are closed");
            if (!hasRoom(e)) throw Http.bad("This event is full");
            boolean ask = "approval".equals(e.joinMode) && !canManageEvent(user, e, club);
            mine = new EventRsvp();
            mine.institutionId = user.institutionId();
            mine.eventId = e.id;
            mine.userId = user.id();
            mine.status = ask ? "pending" : "going";
            mine.note = b == null ? null : blankToNull(Http.clip(b.note(), 500));
            rsvps.save(mine);
            if (ask) {
                List<String> to = eventManagers(e, club).stream().filter(x -> !x.equals(user.id())).toList();
                inbox.notify(user.institutionId(), to, NotificationKind.community, user.name() + " wants to join " + e.title,
                        mine.note == null ? "Open the event to admit or decline." : "“" + mine.note + "”", "event:" + e.id);
            }
        }
        rsvps.flush();
        return eventDto(e, academics.poisById(user.institutionId()), club == null ? Map.of() : Map.of(club.id, club), mine, user);
    }

    @PostMapping("/events/{id}/requests/{userId}/{decision}")
    @Transactional
    public Obj answerEventRequest(AuthUser user, @PathVariable String id, @PathVariable String userId, @PathVariable String decision) {
        CampusEvent e = findEvent(user, id);
        Club club = e.clubId == null ? null : clubs.findById(e.clubId).orElse(null);
        if (!canManageEvent(user, e, club)) throw Http.forbidden("Only the organisers can answer requests");
        EventRsvp r = rsvps.findByEventIdAndUserId(e.id, userId).filter(x -> isPending(x.status)).orElseThrow(() -> Http.notFound("Request"));
        if ("approve".equals(decision)) {
            if (!hasRoom(e)) throw Http.bad("The event is full. Raise the limit to let more people in.");
            admitToEvent(e, r, user);
        } else if ("decline".equals(decision)) {
            rsvps.delete(r);
            inbox.notifyOne(e.institutionId, userId, NotificationKind.community, "Your request to join " + e.title + " wasn't accepted",
                    "The organisers can't take you this time.", "event:" + e.id);
        } else {
            throw Http.bad("Unknown decision");
        }
        rsvps.flush();
        return event(user, id);
    }

    /** Organisers can take someone off the list. */
    @DeleteMapping("/events/{id}/attendees/{userId}")
    @Transactional
    public Obj removeAttendee(AuthUser user, @PathVariable String id, @PathVariable String userId) {
        CampusEvent e = findEvent(user, id);
        Club club = e.clubId == null ? null : clubs.findById(e.clubId).orElse(null);
        if (!canManageEvent(user, e, club)) throw Http.forbidden("Only the organisers can remove people");
        if (userId.equals(e.createdBy)) throw Http.bad("The organiser stays on the list");
        rsvps.findByEventIdAndUserId(e.id, userId).ifPresent(rsvps::delete);
        rsvps.flush();
        return event(user, id);
    }

    private void admitToEvent(CampusEvent e, EventRsvp r, AuthUser by) {
        r.status = "going";
        rsvps.save(r);
        inbox.notifyOne(e.institutionId, r.userId, NotificationKind.community, "You're in: " + e.title,
                by.name() + " accepted your request. It's on your planner.", "event:" + e.id);
    }

    @DeleteMapping("/events/{id}")
    @Transactional
    public void deleteEvent(AuthUser user, @PathVariable String id) {
        CampusEvent e = findEvent(user, id);
        Club club = e.clubId == null ? null : clubs.findById(e.clubId).orElse(null);
        if (!canManageEvent(user, e, club) && !user.isAdmin()) throw Http.forbidden("Only the organiser can delete this event");
        List<EventRsvp> going = rsvps.findByEventId(e.id);
        List<String> tell = going.stream().map(r -> r.userId).filter(x -> !x.equals(user.id())).toList();
        if (e.endsAt.isAfter(Instant.now()) && !tell.isEmpty()) {
            inbox.notify(e.institutionId, tell, NotificationKind.community, e.title + " is cancelled", "The organisers cancelled this event.", null);
        }
        rsvps.deleteAll(going);
        events.delete(e);
    }

    private CampusEvent findEvent(AuthUser user, String id) {
        CampusEvent e = events.findById(id).orElseThrow(() -> Http.notFound("Event"));
        Http.requireSame(user.institutionId(), e.institutionId, "Event");
        return e;
    }

    private boolean canManageEvent(AuthUser user, CampusEvent e, Club club) {
        return user.id().equals(e.createdBy) || user.isAdmin() || (club != null && user.id().equals(club.leadId));
    }

    private List<String> eventManagers(CampusEvent e, Club club) {
        List<String> out = new ArrayList<>();
        if (e.createdBy != null) out.add(e.createdBy);
        if (club != null && club.leadId != null && !out.contains(club.leadId)) out.add(club.leadId);
        return out;
    }

    private static boolean isPending(String status) { return "pending".equals(status); }

    private long goingCount(String eventId) { return rsvps.findByEventId(eventId).stream().filter(r -> !isPending(r.status)).count(); }

    private boolean hasRoom(CampusEvent e) { return e.capacity == null || goingCount(e.id) < e.capacity; }

    private static String blankToNull(String s) { return s == null || s.isBlank() ? null : s.trim(); }

    private Obj eventDto(CampusEvent e, Map<String, PoiEntity> poiMap, Map<String, Club> clubMap, EventRsvp mine, AuthUser viewer) {
        PoiEntity p = e.poiId == null ? null : poiMap.get(e.poiId);
        Club c = e.clubId == null ? null : clubMap.get(e.clubId);
        List<EventRsvp> all = rsvps.findByEventId(e.id);
        long going = all.stream().filter(r -> !isPending(r.status)).count();
        boolean manage = canManageEvent(viewer, e, c);
        Instant now = Instant.now();
        String status = mine == null ? "none" : isPending(mine.status) ? "pending" : "going";
        boolean closed = e.registrationClosesAt != null && now.isAfter(e.registrationClosesAt);
        String mode = e.joinMode == null ? "open" : e.joinMode;
        return Obj.of().with("id", e.id).with("title", e.title).with("description", e.description).with("category", e.category.name())
                .with("startsAt", e.startsAt.toString()).with("endsAt", e.endsAt.toString()).with("poiId", e.poiId)
                .with("venue", p == null ? null : AcademicService.roomLabel(p)).with("venueName", p == null ? null : p.name)
                .with("building", p == null ? null : p.building).with("floor", p == null ? null : p.floor)
                .with("organizer", e.organizer).with("clubId", e.clubId).with("clubName", c == null ? null : c.name)
                .with("registrationUrl", e.registrationUrl).with("joinMode", mode).with("capacity", e.capacity)
                .with("requirements", e.requirements).with("prizes", e.prizes).with("teamSize", e.teamSize).with("contact", e.contact)
                .with("registrationClosesAt", e.registrationClosesAt == null ? null : e.registrationClosesAt.toString())
                .with("createdAt", e.createdAt == null ? null : e.createdAt.toString())
                .with("status", status).with("going", "going".equals(status)).with("goingCount", going)
                .with("spotsLeft", e.capacity == null ? null : Math.max(0, e.capacity - going))
                .with("full", e.capacity != null && going >= e.capacity)
                .with("signupsOpen", e.endsAt.isAfter(now) && !closed)
                .with("ended", !e.endsAt.isAfter(now)).with("live", !e.startsAt.isAfter(now) && e.endsAt.isAfter(now))
                .with("pendingCount", manage ? all.stream().filter(r -> isPending(r.status)).count() : 0)
                .with("canManage", manage).with("isOrganizer", viewer.id().equals(e.createdBy))
                .with("canDelete", manage || viewer.isAdmin());
    }

    // =========================================================================================
    // Clubs. Anyone can start one and becomes its lead; the lead decides whether people join at
    // once or ask first, admits or turns away requests, and can remove members.
    // =========================================================================================

    @GetMapping("/clubs")
    public List<Obj> clubList(AuthUser user) {
        Map<String, ClubMember> mine = clubMembers.findByUserId(user.id()).stream().collect(Collectors.toMap(m -> m.clubId, Function.identity(), (a, b) -> a));
        return clubs.findByInstitutionIdOrderByName(user.institutionId()).stream().map(c -> clubDto(c, mine.get(c.id), user)).toList();
    }

    @GetMapping("/clubs/{id}")
    public Obj club(AuthUser user, @PathVariable String id) {
        Club c = findClub(user, id);
        ClubMember me = clubMembers.findByClubIdAndUserId(c.id, user.id()).orElse(null);
        Map<String, PoiEntity> poiMap = academics.poisById(user.institutionId());
        Map<String, EventRsvp> mineRsvp = rsvps.findByUserId(user.id()).stream().collect(Collectors.toMap(r -> r.eventId, Function.identity(), (a, b) -> a));
        UserAccount lead = c.leadId == null ? null : users.findById(c.leadId).orElse(null);
        List<ClubMember> all = clubMembers.findByClubId(c.id);
        Map<String, UserAccount> people = academics.usersById(all.stream().map(m -> m.userId).toList());
        Set<String> hidden = blocking.hiddenFor(user.id());
        boolean manage = user.id().equals(c.leadId) || user.isAdmin();
        PoiEntity where = c.poiId == null ? null : poiMap.get(c.poiId);
        Obj o = clubDto(c, me, user)
                .with("lead", lead == null ? null : author(lead))
                .with("venue", where == null ? null : AcademicService.roomLabel(where)).with("venueName", where == null ? null : where.name)
                .with("members", all.stream().filter(m -> !isPending(m.status)).filter(m -> !hidden.contains(m.userId))
                        .sorted(Comparator.comparing((ClubMember m) -> !m.userId.equals(c.leadId)).thenComparing(m -> m.createdAt))
                        .map(m -> author(people.get(m.userId)).with("since", m.createdAt.toString()).with("lead", m.userId.equals(c.leadId))).toList())
                .with("events", events.findByInstitutionIdAndEndsAtAfterOrderByStartsAt(user.institutionId(), Instant.now()).stream()
                        .filter(e -> c.id.equals(e.clubId)).map(e -> eventDto(e, poiMap, Map.of(c.id, c), mineRsvp.get(e.id), user)).toList());
        if (manage) {
            o.with("requests", all.stream().filter(m -> isPending(m.status)).sorted(Comparator.comparing((ClubMember m) -> m.createdAt))
                    .map(m -> Obj.of().with("user", author(people.get(m.userId))).with("note", m.note).with("at", m.createdAt.toString())).toList());
        }
        return o;
    }

    public record ClubBody(String name, String category, String description, String meetingInfo, String contactEmail,
                           String joinMode, Boolean recruiting, String recruitingNote, String poiId) {}

    /** Starts a club. The person who starts it leads it, and it gets its own group chat. */
    @PostMapping("/clubs")
    @Transactional
    public Obj createClub(AuthUser user, @RequestBody ClubBody b) {
        String name = Http.required(Http.clip(b.name(), 80), "name").trim();
        boolean taken = clubs.findByInstitutionIdOrderByName(user.institutionId()).stream().anyMatch(c -> c.name.equalsIgnoreCase(name));
        if (taken) throw Http.conflict("There's already a club called " + name);
        Club c = new Club();
        c.institutionId = user.institutionId();
        c.name = name;
        c.category = Optional.ofNullable(blankToNull(Http.clip(b.category(), 40))).orElse("Other");
        c.description = blankToNull(Http.clip(b.description(), 2000));
        c.meetingInfo = blankToNull(Http.clip(b.meetingInfo(), 200));
        c.contactEmail = validEmail(b.contactEmail());
        c.joinMode = b.joinMode() != null && JOIN_MODES.contains(b.joinMode()) ? b.joinMode() : "open";
        c.recruiting = b.recruiting() != null && b.recruiting();
        c.recruitingNote = blankToNull(Http.clip(b.recruitingNote(), 500));
        c.poiId = venueId(user, b.poiId());
        c.leadId = user.id();
        clubs.save(c);
        ChatGroup g = new ChatGroup();
        g.institutionId = user.institutionId();
        g.kind = GroupKind.club;
        g.name = c.name;
        g.description = "Chat for members of " + c.name + ".";
        g.ownerId = user.id();
        g.createdBy = user.id();
        groups.save(g);
        c.groupId = g.id;
        clubs.save(c);
        ClubMember m = new ClubMember();
        m.institutionId = user.institutionId();
        m.clubId = c.id;
        m.userId = user.id();
        m.status = "member";
        clubMembers.save(m);
        addMember(g.id, user.institutionId(), user.id(), true);
        systemMessage(g, user.id(), AcademicService.displayName(user.account()) + " started " + c.name);
        return club(user, c.id);
    }

    /** Join, ask to join, leave, or take back a request. */
    @PostMapping("/clubs/{id}/membership")
    @Transactional
    public Obj toggleMembership(AuthUser user, @PathVariable String id, @RequestBody(required = false) JoinBody b) {
        Club c = findClub(user, id);
        Optional<ClubMember> existing = clubMembers.findByClubIdAndUserId(c.id, user.id());
        ClubMember mine = null;
        if (existing.isPresent()) {
            if (user.id().equals(c.leadId)) throw Http.bad("Club leads can't leave their own club");
            boolean wasMember = !isPending(existing.get().status);
            clubMembers.delete(existing.get());
            if (wasMember && c.groupId != null) {
                groupMembers.findByGroupIdAndUserId(c.groupId, user.id()).ifPresent(gm -> {
                    groupMembers.delete(gm);
                    groups.findById(c.groupId).ifPresent(g -> systemMessage(g, user.id(), AcademicService.displayName(user.account()) + " left"));
                });
            }
        } else {
            boolean ask = "approval".equals(c.joinMode) && !user.isAdmin();
            mine = new ClubMember();
            mine.institutionId = user.institutionId();
            mine.clubId = c.id;
            mine.userId = user.id();
            mine.status = ask ? "pending" : "member";
            mine.note = b == null ? null : blankToNull(Http.clip(b.note(), 500));
            clubMembers.save(mine);
            if (ask) {
                if (c.leadId != null) {
                    inbox.notifyOne(user.institutionId(), c.leadId, NotificationKind.community, user.name() + " wants to join " + c.name,
                            mine.note == null ? "Open the club to admit or decline." : "“" + mine.note + "”", "club:" + c.id);
                }
            } else {
                joinClubChat(c, user.id(), AcademicService.displayName(user.account()));
            }
        }
        clubMembers.flush();
        return clubDto(c, mine, user);
    }

    @PostMapping("/clubs/{id}/requests/{userId}/{decision}")
    @Transactional
    public Obj answerClubRequest(AuthUser user, @PathVariable String id, @PathVariable String userId, @PathVariable String decision) {
        Club c = findClub(user, id);
        if (!user.id().equals(c.leadId) && !user.isAdmin()) throw Http.forbidden("Only the club lead can answer requests");
        ClubMember m = clubMembers.findByClubIdAndUserId(c.id, userId).filter(x -> isPending(x.status)).orElseThrow(() -> Http.notFound("Request"));
        if ("approve".equals(decision)) {
            admitToClub(c, m, user);
        } else if ("decline".equals(decision)) {
            clubMembers.delete(m);
            inbox.notifyOne(c.institutionId, userId, NotificationKind.community, "Your request to join " + c.name + " wasn't accepted",
                    "The club lead can't take new members right now.", "club:" + c.id);
        } else {
            throw Http.bad("Unknown decision");
        }
        clubMembers.flush();
        return club(user, id);
    }

    @DeleteMapping("/clubs/{id}/members/{userId}")
    @Transactional
    public Obj removeClubMember(AuthUser user, @PathVariable String id, @PathVariable String userId) {
        Club c = findClub(user, id);
        if (!user.id().equals(c.leadId) && !user.isAdmin()) throw Http.forbidden("Only the club lead can remove members");
        if (userId.equals(c.leadId)) throw Http.bad("Hand the club to someone else before removing its lead");
        clubMembers.findByClubIdAndUserId(c.id, userId).ifPresent(clubMembers::delete);
        if (c.groupId != null) {
            groupMembers.findByGroupIdAndUserId(c.groupId, userId).ifPresent(gm -> {
                groupMembers.delete(gm);
                UserAccount u = users.findById(userId).orElse(null);
                groups.findById(c.groupId).ifPresent(g -> systemMessage(g, user.id(), AcademicService.displayName(user.account()) + " removed " + (u == null ? "a member" : AcademicService.displayName(u))));
            });
        }
        clubMembers.flush();
        return club(user, id);
    }

    /** Hands the club to another member. */
    @PostMapping("/clubs/{id}/lead")
    @Transactional
    public Obj transferLead(AuthUser user, @PathVariable String id, @RequestBody Map<String, String> b) {
        Club c = findClub(user, id);
        if (!user.id().equals(c.leadId) && !user.isAdmin()) throw Http.forbidden("Only the club lead can hand the club over");
        String to = Http.required(b.get("userId"), "userId");
        ClubMember m = clubMembers.findByClubIdAndUserId(c.id, to).filter(x -> !isPending(x.status)).orElseThrow(() -> Http.bad("Pick someone who is already a member"));
        c.leadId = m.userId;
        clubs.save(c);
        if (c.groupId != null) {
            groups.findById(c.groupId).ifPresent(g -> {
                g.ownerId = m.userId;
                groups.save(g);
                groupMembers.findByGroupIdAndUserId(g.id, m.userId).ifPresent(gm -> { gm.moderator = true; groupMembers.save(gm); });
            });
        }
        inbox.notifyOne(c.institutionId, m.userId, NotificationKind.community, "You now lead " + c.name, user.name() + " handed the club to you.", "club:" + c.id);
        return club(user, id);
    }

    private void admitToClub(Club c, ClubMember m, AuthUser by) {
        m.status = "member";
        clubMembers.save(m);
        UserAccount u = users.findById(m.userId).orElse(null);
        joinClubChat(c, m.userId, u == null ? "A new member" : AcademicService.displayName(u));
        inbox.notifyOne(c.institutionId, m.userId, NotificationKind.community, "Welcome to " + c.name,
                by.name() + " accepted your request.", "club:" + c.id);
    }

    private void joinClubChat(Club c, String userId, String name) {
        if (c.groupId == null || groupMembers.existsByGroupIdAndUserId(c.groupId, userId)) return;
        addMember(c.groupId, c.institutionId, userId, false);
        groups.findById(c.groupId).ifPresent(g -> systemMessage(g, userId, name + " joined"));
    }

    @PutMapping("/clubs/{id}")
    @Transactional
    public Obj updateClub(AuthUser user, @PathVariable String id, @RequestBody Map<String, Object> b) {
        Club c = findClub(user, id);
        if (!user.id().equals(c.leadId) && !user.isAdmin()) throw Http.forbidden("Only the club lead can edit the club");
        if (b.get("recruiting") instanceof Boolean r) {
            boolean wasRecruiting = c.recruiting;
            c.recruiting = r;
            if (r && !wasRecruiting) {
                List<String> everyone = users.findByInstitutionIdAndRole(user.institutionId(), Role.student).stream().map(u -> u.id).toList();
                inbox.notify(user.institutionId(), everyone, NotificationKind.community, c.name + " is recruiting",
                        c.recruitingNote == null ? "Open the club page to find out more." : c.recruitingNote, "club:" + c.id);
            }
        }
        if (b.get("name") instanceof String s) {
            String name = Http.required(Http.clip(s, 80), "name").trim();
            if (!name.equalsIgnoreCase(c.name) && clubs.findByInstitutionIdOrderByName(user.institutionId()).stream().anyMatch(x -> x.name.equalsIgnoreCase(name))) {
                throw Http.conflict("There's already a club called " + name);
            }
            c.name = name;
            if (c.groupId != null) groups.findById(c.groupId).ifPresent(g -> { g.name = name; groups.save(g); });
        }
        if (b.get("category") instanceof String s) c.category = Optional.ofNullable(blankToNull(Http.clip(s, 40))).orElse("Other");
        if (b.get("recruitingNote") instanceof String s) c.recruitingNote = blankToNull(Http.clip(s, 500));
        if (b.get("description") instanceof String s) c.description = blankToNull(Http.clip(s, 2000));
        if (b.get("meetingInfo") instanceof String s) c.meetingInfo = blankToNull(Http.clip(s, 200));
        if (b.containsKey("contactEmail")) c.contactEmail = validEmail(b.get("contactEmail") instanceof String s ? s : null);
        if (b.containsKey("poiId")) c.poiId = venueId(user, b.get("poiId") instanceof String s ? s : null);
        if (b.get("joinMode") instanceof String s && JOIN_MODES.contains(s)) {
            String before = c.joinMode;
            c.joinMode = s;
            // Opening the doors lets in everyone who was waiting.
            if ("approval".equals(before) && "open".equals(s)) {
                for (ClubMember m : clubMembers.findByClubId(c.id)) if (isPending(m.status)) admitToClub(c, m, user);
            }
        }
        clubs.save(c);
        return club(user, id);
    }

    private String validEmail(String s) {
        String e = blankToNull(Http.clip(s, 120));
        if (e != null && !e.matches("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$")) throw Http.bad("That contact email doesn't look right");
        return e;
    }

    private String venueId(AuthUser user, String poiId) {
        if (poiId == null || poiId.isBlank()) return null;
        return pois.findById(poiId).filter(p -> p.institutionId.equals(user.institutionId())).map(p -> p.id).orElseThrow(() -> Http.bad("Unknown place"));
    }

    private Club findClub(AuthUser user, String id) {
        Club c = clubs.findById(id).orElseThrow(() -> Http.notFound("Club"));
        Http.requireSame(user.institutionId(), c.institutionId, "Club");
        return c;
    }

    private Obj clubDto(Club c, ClubMember mine, AuthUser viewer) {
        List<ClubMember> all = clubMembers.findByClubId(c.id);
        boolean manage = viewer.id().equals(c.leadId) || viewer.isAdmin();
        String status = mine == null ? "none" : isPending(mine.status) ? "pending" : "member";
        boolean member = "member".equals(status);
        return Obj.of().with("id", c.id).with("name", c.name).with("category", c.category).with("description", c.description)
                .with("contactEmail", c.contactEmail).with("meetingInfo", c.meetingInfo).with("recruiting", c.recruiting)
                .with("recruitingNote", c.recruitingNote).with("joinMode", c.joinMode == null ? "open" : c.joinMode).with("poiId", c.poiId)
                .with("memberCount", all.stream().filter(m -> !isPending(m.status)).count())
                .with("pendingCount", manage ? all.stream().filter(m -> isPending(m.status)).count() : 0)
                .with("createdAt", c.createdAt == null ? null : c.createdAt.toString())
                .with("status", status).with("member", member).with("isLead", viewer.id().equals(c.leadId)).with("canManage", manage)
                .with("groupId", member ? c.groupId : null);
    }

    // =========================================================================================
    // Groups. Class and department groups follow enrolment; club groups follow the club. Anyone
    // can start their own group: its admins add and remove people, make other admins, pin a
    // message and decide who may post or change the group's name.
    // =========================================================================================

    /** My groups, newest activity first, with how many messages I haven't read. */
    @GetMapping("/groups")
    @Transactional
    public List<Obj> myGroups(AuthUser user) {
        syncAutomaticGroups(user);
        List<GroupMember> memberships = groupMembers.findByUserId(user.id());
        Map<String, GroupMember> byGroup = memberships.stream().collect(Collectors.toMap(m -> m.groupId, Function.identity(), (a, b) -> a));
        Set<String> hidden = blocking.hiddenFor(user.id());
        return groups.findByIdIn(byGroup.keySet()).stream().map(g -> {
            GroupMember me = byGroup.get(g.id);
            List<GroupMessage> recent = groupMessages.findTop200ByGroupIdOrderByCreatedAtDesc(g.id).stream()
                    .filter(m -> !hidden.contains(m.authorId)).toList();
            GroupMessage last = recent.isEmpty() ? null : recent.get(0);
            long unread = recent.stream().filter(m -> !m.authorId.equals(user.id()) && !m.removed && !"system".equals(m.kind))
                    .filter(m -> me.lastReadAt == null || m.createdAt.isAfter(me.lastReadAt)).count();
            String lastText = null;
            if (last != null) {
                String who = last.authorId.equals(user.id()) ? "You" : users.findById(last.authorId).map(u -> AcademicService.displayName(u).split(" ")[0]).orElse("Someone");
                lastText = last.removed ? "Message removed" : "system".equals(last.kind) ? last.body : who + ": " + groupPreview(last);
            }
            return groupDto(g, me).with("lastMessage", lastText).with("unread", unread)
                    .with("lastMessageAt", last == null ? (g.createdAt == null ? null : g.createdAt.toString()) : last.createdAt.toString());
        }).sorted(Comparator.comparing((Obj o) -> Objects.toString(o.get("lastMessageAt"), "")).reversed()).toList();
    }

    private static String groupPreview(GroupMessage m) {
        if (!m.pollOptions.isEmpty()) return "📊 " + (m.body == null ? "Poll" : m.body);
        if (m.body != null && !m.body.isBlank()) return m.body;
        return "audio".equals(m.kind) ? "🎤 Voice message" : "image".equals(m.kind) ? "📷 Photo" : m.fileId != null ? "📎 File" : "";
    }

    private void syncAutomaticGroups(AuthUser user) {
        Institution inst = academics.institution(user.institutionId());
        List<Course> mine = user.isStudent() ? academics.currentCoursesOfStudent(inst, user.id())
                : user.isTeacher() ? academics.currentCoursesOfTeacher(inst, user.id()) : List.of();
        for (Course c : mine) {
            ChatGroup g = groups.findFirstByCourseIdAndKind(c.id, GroupKind.course).orElseGet(() -> {
                ChatGroup n = new ChatGroup();
                n.institutionId = c.institutionId;
                n.kind = GroupKind.course;
                n.name = c.code + " · " + c.name;
                n.description = "Class group for " + c.name + ". Your teacher moderates it.";
                n.courseId = c.id;
                n.ownerId = c.teacherId;
                n.infoAdminsOnly = true;
                return groups.save(n);
            });
            // The whole class belongs from the start (not only people who have opened Groups),
            // so the member count and who can read it match the class list. The teacher moderates.
            Set<String> present = groupMembers.findByGroupId(g.id).stream().map(m -> m.userId).collect(Collectors.toSet());
            if (c.teacherId != null && !present.contains(c.teacherId)) addMember(g.id, c.institutionId, c.teacherId, true);
            for (Enrollment e : enrollments.findByCourseId(c.id)) {
                if (!present.contains(e.studentId)) addMember(g.id, c.institutionId, e.studentId, false);
            }
            addMember(g.id, user.institutionId(), user.id(), user.isTeacher());
        }
        String dept = user.account().department;
        if (dept != null && !dept.isBlank() && !user.isAdmin()) {
            ChatGroup g = groups.findFirstByInstitutionIdAndKindAndDepartment(user.institutionId(), GroupKind.department, dept).orElseGet(() -> {
                ChatGroup n = new ChatGroup();
                n.institutionId = user.institutionId();
                n.kind = GroupKind.department;
                n.name = dept;
                n.description = "Department-wide announcements and discussion.";
                n.department = dept;
                n.infoAdminsOnly = true;
                return groups.save(n);
            });
            // Everyone in the department belongs, as with class groups; its teachers moderate.
            Set<String> present = groupMembers.findByGroupId(g.id).stream().map(m -> m.userId).collect(Collectors.toSet());
            for (Role r : List.of(Role.student, Role.teacher)) {
                for (UserAccount u : users.findByInstitutionIdAndRoleAndDepartment(user.institutionId(), r, dept)) {
                    if (!present.contains(u.id)) addMember(g.id, user.institutionId(), u.id, r == Role.teacher);
                }
            }
            addMember(g.id, user.institutionId(), user.id(), user.isTeacher());
        }
    }

    private void addMember(String groupId, String inst, String userId, boolean moderator) {
        addMember(groupId, inst, userId, moderator, null);
    }

    private void addMember(String groupId, String inst, String userId, boolean moderator, String addedBy) {
        if (groupMembers.existsByGroupIdAndUserId(groupId, userId)) return;
        GroupMember m = new GroupMember();
        m.institutionId = inst;
        m.groupId = groupId;
        m.userId = userId;
        m.moderator = moderator;
        m.addedBy = addedBy;
        m.lastReadAt = Instant.now();
        groupMembers.save(m);
    }

    /** "Priya added Sam", "Sam left"… shown in the middle of the chat. */
    private void systemMessage(ChatGroup g, String actorId, String text) {
        GroupMessage m = new GroupMessage();
        m.institutionId = g.institutionId;
        m.groupId = g.id;
        m.authorId = actorId;
        m.kind = "system";
        m.body = Http.clip(text, 300);
        groupMessages.save(m);
        List<String> ids = groupMembers.findByGroupId(g.id).stream().map(x -> x.userId).toList();
        Tx.afterCommit(() -> hub.toUsers(ids, "GROUP_MESSAGE", Map.of("groupId", g.id), "message", Map.of("id", m.id)));
    }

    @GetMapping("/groups/{id}")
    public Obj groupInfo(AuthUser user, @PathVariable String id) {
        GroupMember me = membership(user, id);
        return groupDto(groups.findById(id).orElseThrow(), me);
    }

    /** The chat. Opening it marks everything as read. */
    @GetMapping("/groups/{id}/messages")
    @Transactional
    public Obj messages(AuthUser user, @PathVariable String id) {
        GroupMember me = membership(user, id);
        ChatGroup g = groups.findById(id).orElseThrow();
        Set<String> hidden = blocking.hiddenFor(user.id());
        List<GroupMessage> list = new ArrayList<>(groupMessages.findTop200ByGroupIdOrderByCreatedAtDesc(g.id).stream()
                .filter(m -> !hidden.contains(m.authorId) || "system".equals(m.kind)).toList());
        Collections.reverse(list);
        List<GroupMember> members = groupMembers.findByGroupId(g.id);
        Map<String, GroupMessage> byId = new HashMap<>();
        for (GroupMessage m : list) byId.put(m.id, m);
        List<String> replyIds = list.stream().map(m -> m.replyToId).filter(Objects::nonNull).filter(r -> !byId.containsKey(r)).toList();
        groupMessages.findAllById(replyIds).forEach(m -> byId.put(m.id, m));
        Set<String> authorIds = new HashSet<>();
        byId.values().forEach(m -> authorIds.add(m.authorId));
        Map<String, UserAccount> authors = academics.usersById(new ArrayList<>(authorIds));
        Map<String, StoredFile> fileMap = files.findAllById(list.stream().map(m -> m.fileId).filter(Objects::nonNull).toList()).stream()
                .collect(Collectors.toMap(f -> f.id, Function.identity()));
        Ctx ctx = new Ctx(user, me, members, byId, authors);
        Obj out = Obj.of().with("group", groupDto(g, me))
                .with("messages", list.stream().map(m -> messageDto(m, authors.get(m.authorId), fileMap.get(m.fileId), ctx)).toList());
        GroupMessage pinned = g.pinnedMessageId == null ? null : groupMessages.findById(g.pinnedMessageId).filter(m -> !m.removed).orElse(null);
        if (pinned != null) out.with("pinned", quote(pinned, authors.containsKey(pinned.authorId) ? authors.get(pinned.authorId) : users.findById(pinned.authorId).orElse(null)));
        // Read up to now. Only when there was something new to read do the others hear about it
        // (their ticks turn blue); otherwise two open chats would keep telling each other forever.
        Instant before = me.lastReadAt;
        boolean news = list.stream().anyMatch(m -> !m.authorId.equals(user.id()) && !"system".equals(m.kind)
                && (before == null || m.createdAt.isAfter(before)));
        me.lastReadAt = Instant.now();
        groupMembers.save(me);
        if (news) {
            List<String> others = members.stream().map(x -> x.userId).filter(x -> !x.equals(user.id())).toList();
            Tx.afterCommit(() -> hub.toUsers(others, "GROUP_READ", Map.of("groupId", g.id), "userId", user.id()));
        }
        return out;
    }

    /** What a message's viewer needs: who they are, the members (for read ticks) and the quoted messages. */
    private record Ctx(AuthUser viewer, GroupMember me, List<GroupMember> members, Map<String, GroupMessage> byId, Map<String, UserAccount> authors) {}

    @PostMapping("/groups/{id}/messages")
    @Transactional
    public Obj send(AuthUser user, @PathVariable String id, @RequestBody Map<String, Object> b) {
        GroupMember me = membership(user, id);
        ChatGroup g = groups.findById(id).orElseThrow();
        if (g.announcementsOnly && !me.moderator) throw Http.forbidden("Only admins can send messages in this group");
        GroupMessage m = new GroupMessage();
        m.institutionId = user.institutionId();
        m.groupId = g.id;
        m.authorId = user.id();
        m.body = b.get("body") instanceof String x ? blankToNull(Http.clip(x.trim(), 2000)) : null;
        if (b.get("pollOptions") instanceof List<?> raw && !raw.isEmpty()) {
            List<String> opts = raw.stream().filter(String.class::isInstance).map(o -> Http.clip(((String) o).trim(), 80))
                    .filter(o -> o != null && !o.isEmpty()).distinct().limit(6).toList();
            if (opts.size() < 2) throw Http.bad("A poll needs at least two options");
            m.pollOptions = new ArrayList<>(opts);
        }
        if (b.get("replyToId") instanceof String r && !r.isBlank()) {
            m.replyToId = groupMessages.findById(r).filter(x -> x.groupId.equals(g.id) && !"system".equals(x.kind)).map(x -> x.id).orElse(null);
        }
        StoredFile file = null;
        if (b.get("fileId") instanceof String fid && !fid.isBlank()) {
            file = files.findById(fid).filter(f -> f.ownerId.equals(user.id())).orElseThrow(() -> Http.notFound("File"));
            String kind = b.get("kind") instanceof String k && Set.of("image", "file", "audio").contains(k) ? k
                    : file.contentType != null && file.contentType.startsWith("image/") ? "image" : "file";
            if ((file.sharedGroupId != null && !file.sharedGroupId.equals(g.id)) || file.sharedThreadId != null) {
                // Already sent somewhere else: this group gets its own copy.
                StoredFile copy = new StoredFile();
                copy.institutionId = file.institutionId;
                copy.ownerId = file.ownerId;
                copy.fileName = file.fileName;
                copy.contentType = file.contentType;
                copy.sizeBytes = file.sizeBytes;
                copy.content = file.content;
                copy.chatOnly = true;
                file = copy;
            }
            file.sharedGroupId = g.id;
            file = files.save(file);
            m.fileId = file.id;
            m.kind = kind;
            if ("audio".equals(kind)) {
                m.durationMs = b.get("durationMs") instanceof Number n ? (int) Math.min(n.longValue(), 30 * 60_000L) : null;
                if (b.get("waveform") instanceof List<?> w) {
                    m.waveform = w.stream().filter(Number.class::isInstance).limit(120)
                            .map(x -> String.valueOf(Math.max(0, Math.min(100, ((Number) x).intValue())))).collect(Collectors.joining(","));
                }
            }
        }
        if (m.body == null && m.pollOptions.isEmpty() && m.fileId == null) throw Http.bad("Message is empty");
        groupMessages.save(m);
        me.lastReadAt = Instant.now();
        groupMembers.save(me);
        Set<String> notTo = blocking.hiddenFor(user.id());
        List<GroupMember> members = groupMembers.findByGroupId(g.id);
        List<String> memberIds = members.stream().map(x -> x.userId).filter(x -> !notTo.contains(x)).toList();
        Tx.afterCommit(() -> hub.toUsers(memberIds, "GROUP_MESSAGE", Map.of("groupId", g.id), "message", Map.of("id", m.id)));
        // @mentions by first name reach that person's notifications even if the group is quiet for them.
        if (m.body != null && m.body.contains("@")) {
            Map<String, UserAccount> people = academics.usersById(members.stream().map(x -> x.userId).toList());
            List<String> mentioned = people.values().stream().filter(u -> !u.id.equals(user.id()) && !notTo.contains(u.id))
                    .filter(u -> m.body.toLowerCase().contains("@" + AcademicService.displayName(u).split(" ")[0].toLowerCase())).map(u -> u.id).toList();
            if (!mentioned.isEmpty()) {
                inbox.notify(user.institutionId(), mentioned, NotificationKind.message, user.name() + " mentioned you in " + g.name,
                        m.body.length() > 120 ? m.body.substring(0, 117) + "…" : m.body, "group:" + g.id);
            }
        }
        Map<String, GroupMessage> byId = new HashMap<>();
        byId.put(m.id, m);
        if (m.replyToId != null) groupMessages.findById(m.replyToId).ifPresent(r -> byId.put(r.id, r));
        Map<String, UserAccount> authors = academics.usersById(byId.values().stream().map(x -> x.authorId).distinct().toList());
        return messageDto(m, user.account(), file, new Ctx(user, me, members, byId, authors));
    }

    /** "Sam is typing…" to everyone else with the chat open; nothing is stored. */
    @PostMapping("/groups/{id}/typing")
    public void groupTyping(AuthUser user, @PathVariable String id) {
        membership(user, id);
        Set<String> notTo = blocking.hiddenFor(user.id());
        List<String> others = groupMembers.findByGroupId(id).stream().map(x -> x.userId)
                .filter(x -> !x.equals(user.id()) && !notTo.contains(x)).toList();
        hub.toUsers(others, "GROUP_TYPING", Map.of("groupId", id, "userId", user.id()), "name", user.name().split(" ")[0]);
    }

    @PostMapping("/groups/{id}/messages/{messageId}/vote")
    @Transactional
    public Obj voteInGroup(AuthUser user, @PathVariable String id, @PathVariable String messageId, @RequestBody Map<String, Integer> b) {
        GroupMember me = membership(user, id);
        GroupMessage m = groupMessages.findById(messageId).filter(x -> x.groupId.equals(id)).orElseThrow(() -> Http.notFound("Message"));
        int option = Optional.ofNullable(b.get("option")).orElse(-1);
        if (option < 0 || option >= m.pollOptions.size()) throw Http.bad("Invalid option");
        m.pollVotes.removeIf(v -> v.startsWith(user.id() + ":"));
        m.pollVotes.add(user.id() + ":" + option);
        groupMessages.save(m);
        UserAccount author = users.findById(m.authorId).orElse(null);
        Map<String, UserAccount> authors = author == null ? Map.of() : Map.of(author.id, author);
        return messageDto(m, author, m.fileId == null ? null : files.findById(m.fileId).orElse(null),
                new Ctx(user, me, groupMembers.findByGroupId(id), Map.of(m.id, m), authors));
    }

    /** Who has read one of my messages, and who hasn't yet. */
    @GetMapping("/groups/{id}/messages/{messageId}/info")
    public Obj messageInfo(AuthUser user, @PathVariable String id, @PathVariable String messageId) {
        membership(user, id);
        GroupMessage m = groupMessages.findById(messageId).filter(x -> x.groupId.equals(id)).orElseThrow(() -> Http.notFound("Message"));
        if (!m.authorId.equals(user.id())) throw Http.forbidden("You can see who read your own messages");
        List<GroupMember> others = groupMembers.findByGroupId(id).stream().filter(x -> !x.userId.equals(user.id())).toList();
        Map<String, UserAccount> people = academics.usersById(others.stream().map(x -> x.userId).toList());
        Set<String> hidden = blocking.hiddenFor(user.id());
        List<Obj> read = new ArrayList<>(), waiting = new ArrayList<>();
        for (GroupMember x : others) {
            if (hidden.contains(x.userId)) continue;
            boolean seen = x.lastReadAt != null && !x.lastReadAt.isBefore(m.createdAt);
            (seen ? read : waiting).add(author(people.get(x.userId)).with("at", seen ? x.lastReadAt.toString() : null));
        }
        return Obj.of().with("sentAt", m.createdAt.toString()).with("readBy", read).with("notYet", waiting);
    }

    @DeleteMapping("/groups/{id}/messages/{messageId}")
    @Transactional
    public void deleteMessage(AuthUser user, @PathVariable String id, @PathVariable String messageId) {
        GroupMember me = membership(user, id);
        GroupMessage m = groupMessages.findById(messageId).filter(x -> x.groupId.equals(id)).orElseThrow(() -> Http.notFound("Message"));
        if ("system".equals(m.kind)) throw Http.bad("Group notices can't be deleted");
        if (!m.authorId.equals(user.id()) && !me.moderator) throw Http.forbidden("You can only delete your own messages");
        m.removed = true;
        groupMessages.save(m);
        ChatGroup g = groups.findById(id).orElseThrow();
        if (m.id.equals(g.pinnedMessageId)) {
            g.pinnedMessageId = null;
            groups.save(g);
        }
        List<String> ids = groupMembers.findByGroupId(id).stream().map(x -> x.userId).toList();
        Tx.afterCommit(() -> hub.toUsers(ids, "GROUP_MESSAGE", Map.of("groupId", id), "message", Map.of("id", m.id)));
    }

    /** Group settings. Name and description: anyone, unless admins locked them. Everything else: admins. */
    @PutMapping("/groups/{id}")
    @Transactional
    public Obj updateGroup(AuthUser user, @PathVariable String id, @RequestBody Map<String, Object> b) {
        GroupMember me = membership(user, id);
        ChatGroup g = groups.findById(id).orElseThrow();
        boolean auto = g.kind == GroupKind.course || g.kind == GroupKind.department;
        boolean infoLocked = g.infoAdminsOnly || auto || g.kind == GroupKind.club;
        if ((b.containsKey("name") || b.containsKey("description")) && infoLocked && !me.moderator) {
            throw Http.forbidden("Only admins can change the group's details");
        }
        if (b.get("name") instanceof String s) {
            if (auto || g.kind == GroupKind.club) throw Http.bad(g.kind == GroupKind.club ? "Rename the club instead" : "This group is named after its class or department");
            String name = Http.required(Http.clip(s, 80), "name").trim();
            if (!name.equals(g.name)) {
                g.name = name;
                systemMessage(g, user.id(), AcademicService.displayName(user.account()) + " renamed the group to “" + name + "”");
            }
        }
        if (b.containsKey("description")) {
            String d = b.get("description") instanceof String s ? blankToNull(Http.clip(s, 500)) : null;
            if (!Objects.equals(d, g.description)) {
                g.description = d;
                systemMessage(g, user.id(), AcademicService.displayName(user.account()) + " changed the group description");
            }
        }
        boolean adminOnly = b.containsKey("announcementsOnly") || b.containsKey("infoAdminsOnly") || b.containsKey("pinnedMessageId");
        if (adminOnly && !me.moderator) throw Http.forbidden("Only admins can change this");
        if (b.get("announcementsOnly") instanceof Boolean v && v != g.announcementsOnly) {
            g.announcementsOnly = v;
            systemMessage(g, user.id(), AcademicService.displayName(user.account()) + (v ? " allowed only admins to send messages" : " allowed everyone to send messages"));
        }
        if (b.get("infoAdminsOnly") instanceof Boolean v && !auto) g.infoAdminsOnly = v;
        if (b.containsKey("pinnedMessageId")) {
            String pin = b.get("pinnedMessageId") instanceof String s && !s.isBlank() ? s : null;
            if (pin != null) {
                groupMessages.findById(pin).filter(x -> x.groupId.equals(g.id) && !x.removed && !"system".equals(x.kind))
                        .orElseThrow(() -> Http.notFound("Message"));
                systemMessage(g, user.id(), AcademicService.displayName(user.account()) + " pinned a message");
            }
            g.pinnedMessageId = pin;
        }
        groups.save(g);
        return groupDto(g, me);
    }

    @GetMapping("/groups/{id}/members")
    public List<Obj> members(AuthUser user, @PathVariable String id) {
        membership(user, id);
        ChatGroup g = groups.findById(id).orElseThrow();
        List<GroupMember> ms = groupMembers.findByGroupId(id);
        Map<String, UserAccount> us = academics.usersById(ms.stream().map(m -> m.userId).toList());
        return ms.stream().map(m -> {
                    UserAccount u = us.get(m.userId);
                    return author(u).with("userId", m.userId).with("moderator", m.moderator).with("admin", m.moderator)
                            .with("owner", m.userId.equals(g.ownerId)).with("me", m.userId.equals(user.id()))
                            .with("online", hub.online(m.userId))
                            .with("lastSeenAt", u != null && u.lastSeenAt != null ? u.lastSeenAt.toString() : null);
                })
                .sorted(Comparator.comparing((Obj o) -> !(Boolean) o.get("me")).thenComparing(o -> !(Boolean) o.get("admin"))
                        .thenComparing(o -> Objects.toString(o.get("name"), ""))).toList();
    }

    public record ProjectGroupBody(String name, String courseId, String description, List<String> memberIds) {}

    /**
     * Starts a group. With a course, only people from that course can be added; without one, anyone
     * at the institution can. The creator is its first admin.
     */
    @PostMapping("/groups")
    @Transactional
    public Obj createProjectGroup(AuthUser user, @RequestBody ProjectGroupBody b) {
        if (user.isAdmin()) throw Http.forbidden("Admins use announcements instead");
        Course c = null;
        if (b.courseId() != null && !b.courseId().isBlank()) {
            c = courses.findById(b.courseId()).orElseThrow(() -> Http.notFound("Course"));
            boolean allowed = user.isTeacher() ? user.id().equals(c.teacherId) : enrollments.existsByCourseIdAndStudentId(c.id, user.id());
            if (!allowed) throw Http.notFound("Course");
        }
        ChatGroup g = new ChatGroup();
        g.institutionId = user.institutionId();
        g.kind = GroupKind.project;
        g.name = Http.required(Http.clip(b.name(), 80), "name").trim();
        g.description = blankToNull(Http.clip(b.description(), 500));
        g.courseId = c == null ? null : c.id;
        g.ownerId = user.id();
        g.createdBy = user.id();
        groups.save(g);
        addMember(g.id, user.institutionId(), user.id(), true, user.id());
        systemMessage(g, user.id(), AcademicService.displayName(user.account()) + " created the group");
        addPeople(user, g, Optional.ofNullable(b.memberIds()).orElse(List.of()));
        return groupDto(g, groupMembers.findByGroupIdAndUserId(g.id, user.id()).orElseThrow());
    }

    /** People an admin may add: classmates for a course group, anyone at the institution otherwise. */
    @GetMapping("/groups/{id}/candidates")
    public List<Obj> candidates(AuthUser user, @PathVariable String id, @RequestParam(required = false) String q) {
        ChatGroup g = groups.findById(id).orElseThrow(() -> Http.notFound("Group"));
        requireGroupAdmin(user, g);
        return candidateList(user, g.courseId, groupMembers.findByGroupId(g.id).stream().map(m -> m.userId).collect(Collectors.toSet()), q);
    }

    /** Who can be put in a new group (before it exists). */
    @GetMapping("/groups/candidates")
    public List<Obj> newGroupCandidates(AuthUser user, @RequestParam(required = false) String courseId, @RequestParam(required = false) String q) {
        return candidateList(user, courseId == null || courseId.isBlank() ? null : courseId, Set.of(user.id()), q);
    }

    private List<Obj> candidateList(AuthUser user, String courseId, Set<String> already, String q) {
        Set<String> hidden = blocking.hiddenFor(user.id());
        Collection<UserAccount> pool;
        if (courseId != null) {
            Course c = courses.findById(courseId).orElseThrow(() -> Http.notFound("Course"));
            List<String> ids = new ArrayList<>(enrollments.findByCourseId(c.id).stream().map(e -> e.studentId).toList());
            if (c.teacherId != null) ids.add(c.teacherId);
            pool = academics.usersById(ids).values();
        } else {
            pool = new ArrayList<>();
            for (Role r : List.of(Role.student, Role.teacher)) pool.addAll(users.findByInstitutionIdAndRole(user.institutionId(), r));
        }
        String needle = q == null ? "" : q.trim().toLowerCase();
        return pool.stream().filter(u -> !already.contains(u.id) && !hidden.contains(u.id))
                .filter(u -> needle.isEmpty() || AcademicService.displayName(u).toLowerCase().contains(needle)
                        || (u.department != null && u.department.toLowerCase().contains(needle)))
                .sorted(Comparator.comparing(AcademicService::displayName)).limit(60)
                .map(u -> author(u).with("userId", u.id)).toList();
    }

    @PostMapping("/groups/{id}/members")
    @Transactional
    public Obj addToGroup(AuthUser user, @PathVariable String id, @RequestBody Map<String, Object> b) {
        ChatGroup g = groups.findById(id).orElseThrow(() -> Http.notFound("Group"));
        requireGroupAdmin(user, g);
        List<String> ids = new ArrayList<>();
        if (b.get("userId") instanceof String s) ids.add(s);
        if (b.get("userIds") instanceof List<?> l) l.stream().filter(String.class::isInstance).map(String.class::cast).forEach(ids::add);
        if (ids.isEmpty()) throw Http.bad("Pick someone to add");
        int added = addPeople(user, g, ids);
        if (added == 0) throw Http.bad("They're already here, or can't be added to this group");
        return groupDto(g, groupMembers.findByGroupIdAndUserId(g.id, user.id()).orElse(null));
    }

    /** Adds the people who may join, in one notice ("Priya added Sam and Lee"); returns how many joined. */
    private int addPeople(AuthUser by, ChatGroup g, List<String> ids) {
        Set<String> hidden = blocking.hiddenFor(by.id());
        List<String> names = new ArrayList<>();
        for (String uid : ids.stream().distinct().limit(200).toList()) {
            if (hidden.contains(uid) || groupMembers.existsByGroupIdAndUserId(g.id, uid)) continue;
            UserAccount u = users.findById(uid).filter(x -> x.institutionId.equals(by.institutionId()) && x.role != Role.admin).orElse(null);
            if (u == null) continue;
            if (g.courseId != null) {
                Course c = courses.findById(g.courseId).orElse(null);
                boolean inCourse = c != null && (uid.equals(c.teacherId) || enrollments.existsByCourseIdAndStudentId(c.id, uid));
                if (!inCourse) continue;
            }
            addMember(g.id, by.institutionId(), uid, false, by.id());
            names.add(AcademicService.displayName(u));
            inbox.notifyOne(by.institutionId(), uid, NotificationKind.community, "You were added to “" + g.name + "”",
                    by.name() + " added you to the group.", "group:" + g.id);
        }
        if (!names.isEmpty()) {
            String list = names.size() == 1 ? names.get(0) : names.size() == 2 ? names.get(0) + " and " + names.get(1)
                    : String.join(", ", names.subList(0, names.size() - 1)) + " and " + names.get(names.size() - 1);
            systemMessage(g, by.id(), AcademicService.displayName(by.account()) + " added " + list);
        }
        return names.size();
    }

    @DeleteMapping("/groups/{id}/members/{userId}")
    @Transactional
    public void removeFromGroup(AuthUser user, @PathVariable String id, @PathVariable String userId) {
        ChatGroup g = groups.findById(id).orElseThrow(() -> Http.notFound("Group"));
        requireGroupAdmin(user, g);
        if (userId.equals(user.id())) throw Http.bad("Use Exit group to leave");
        if (userId.equals(g.ownerId)) throw Http.forbidden("The group's creator can't be removed");
        GroupMember m = groupMembers.findByGroupIdAndUserId(g.id, userId).orElseThrow(() -> Http.notFound("Member"));
        groupMembers.delete(m);
        String name = users.findById(userId).map(AcademicService::displayName).orElse("a member");
        systemMessage(g, user.id(), AcademicService.displayName(user.account()) + " removed " + name);
    }

    /** Make someone an admin, or take it away. */
    @PutMapping("/groups/{id}/members/{userId}")
    @Transactional
    public void setGroupAdmin(AuthUser user, @PathVariable String id, @PathVariable String userId, @RequestBody Map<String, Boolean> b) {
        ChatGroup g = groups.findById(id).orElseThrow(() -> Http.notFound("Group"));
        requireGroupAdmin(user, g);
        boolean admin = Boolean.TRUE.equals(b.get("admin"));
        if (!admin && userId.equals(g.ownerId)) throw Http.forbidden("The group's creator stays an admin");
        GroupMember m = groupMembers.findByGroupIdAndUserId(g.id, userId).orElseThrow(() -> Http.notFound("Member"));
        if (m.moderator == admin) return;
        m.moderator = admin;
        groupMembers.save(m);
        String name = users.findById(userId).map(AcademicService::displayName).orElse("a member");
        systemMessage(g, user.id(), admin ? AcademicService.displayName(user.account()) + " made " + name + " an admin" : name + " is no longer an admin");
    }

    @DeleteMapping("/groups/{id}/membership")
    @Transactional
    public void leave(AuthUser user, @PathVariable String id) {
        GroupMember me = membership(user, id);
        ChatGroup g = groups.findById(id).orElseThrow();
        if (g.kind == GroupKind.course || g.kind == GroupKind.department) {
            throw Http.bad("Class and department groups follow your enrolment.");
        }
        if (g.kind == GroupKind.club) throw Http.bad("Leave the club to leave its chat");
        groupMembers.delete(me);
        groupMembers.flush();
        List<GroupMember> rest = groupMembers.findByGroupId(g.id);
        // The creator leaving hands the group to an admin, or to whoever has been there longest.
        if (user.id().equals(g.ownerId) && !rest.isEmpty()) {
            GroupMember next = rest.stream().filter(x -> x.moderator).min(Comparator.comparing(x -> x.createdAt))
                    .orElseGet(() -> rest.stream().min(Comparator.comparing(x -> x.createdAt)).orElseThrow());
            next.moderator = true;
            groupMembers.save(next);
            g.ownerId = next.userId;
            groups.save(g);
        }
        systemMessage(g, user.id(), AcademicService.displayName(user.account()) + " left");
    }

    private void requireGroupAdmin(AuthUser user, ChatGroup g) {
        if (g.kind != GroupKind.project) {
            throw Http.forbidden(g.kind == GroupKind.club ? "Club members join through the club" : "Membership follows enrolment");
        }
        GroupMember me = groupMembers.findByGroupIdAndUserId(g.id, user.id()).orElseThrow(() -> Http.notFound("Group"));
        if (!me.moderator) throw Http.forbidden("Only group admins can do that");
    }

    private GroupMember membership(AuthUser user, String groupId) {
        return groupMembers.findByGroupIdAndUserId(groupId, user.id()).orElseThrow(() -> Http.notFound("Group"));
    }

    private Obj groupDto(ChatGroup g, GroupMember me) {
        List<GroupMember> ms = groupMembers.findByGroupId(g.id);
        boolean admin = me != null && me.moderator;
        boolean auto = g.kind == GroupKind.course || g.kind == GroupKind.department;
        boolean infoLocked = g.infoAdminsOnly || auto || g.kind == GroupKind.club;
        UserAccount creator = g.createdBy == null ? null : users.findById(g.createdBy).orElse(null);
        return Obj.of().with("id", g.id).with("kind", g.kind.name()).with("name", g.name).with("description", g.description)
                .with("courseId", g.courseId).with("announcementsOnly", g.announcementsOnly).with("infoAdminsOnly", g.infoAdminsOnly)
                .with("moderator", admin).with("admin", admin).with("owner", me != null && me.userId.equals(g.ownerId))
                .with("memberCount", ms.size()).with("onlineCount", ms.stream().filter(x -> hub.online(x.userId)).count())
                .with("canAddMembers", admin && g.kind == GroupKind.project)
                .with("canEditInfo", !auto && g.kind != GroupKind.club && (!infoLocked || admin))
                .with("canEditDescription", !infoLocked || admin)
                .with("canLeave", g.kind == GroupKind.project)
                .with("canPost", !g.announcementsOnly || admin)
                .with("pinnedMessageId", g.pinnedMessageId)
                .with("createdAt", g.createdAt == null ? null : g.createdAt.toString())
                .with("createdBy", creator == null ? null : author(creator));
    }

    private Obj quote(GroupMessage m, UserAccount author) {
        return Obj.of().with("id", m.id).with("authorId", m.authorId)
                .with("authorName", author == null ? "Former member" : AcademicService.displayName(author))
                .with("text", m.removed ? "Message removed" : groupPreview(m)).with("kind", m.kind);
    }

    private Obj messageDto(GroupMessage m, UserAccount author, StoredFile file, Ctx ctx) {
        AuthUser viewer = ctx.viewer();
        GroupMember me = ctx.me();
        Obj o = Obj.of().with("id", m.id).with("createdAt", m.createdAt.toString()).with("removed", m.removed)
                .with("body", m.removed ? null : m.body).with("author", author(author)).with("kind", m.kind)
                .with("authorId", m.authorId).with("mine", m.authorId.equals(viewer.id()))
                .with("canDelete", !"system".equals(m.kind) && (m.authorId.equals(viewer.id()) || (me != null && me.moderator)));
        if ("system".equals(m.kind)) return o;
        if (m.authorId.equals(viewer.id())) {
            // Read ticks for my own messages: everyone else has opened the chat since it was sent.
            List<GroupMember> others = ctx.members().stream().filter(x -> !x.userId.equals(viewer.id())).toList();
            long read = others.stream().filter(x -> x.lastReadAt != null && !x.lastReadAt.isBefore(m.createdAt)).count();
            o.with("readCount", read).with("readByAll", !others.isEmpty() && read == others.size());
        }
        if (!m.removed && m.replyToId != null) {
            GroupMessage r = ctx.byId().get(m.replyToId);
            if (r != null) o.with("replyTo", quote(r, ctx.authors().get(r.authorId)));
        }
        if (!m.removed && file != null) {
            o.with("file", Obj.of().with("id", file.id).with("name", file.fileName).with("size", file.sizeBytes)
                    .with("type", file.contentType).with("contentType", file.contentType));
        }
        if (!m.removed && "audio".equals(m.kind)) {
            o.with("durationMs", m.durationMs).with("waveform", m.waveform == null || m.waveform.isBlank() ? List.of()
                    : Arrays.stream(m.waveform.split(",")).map(String::trim).filter(x -> !x.isEmpty()).map(Integer::parseInt).toList());
        }
        if (!m.removed && !m.pollOptions.isEmpty()) {
            int[] counts = new int[m.pollOptions.size()];
            Integer mine = null;
            for (String v : m.pollVotes) {
                String[] p = v.split(":");
                int idx = Integer.parseInt(p[1]);
                if (idx < counts.length) counts[idx]++;
                if (p[0].equals(viewer.id())) mine = idx;
            }
            List<Obj> opts = new ArrayList<>();
            for (int i = 0; i < counts.length; i++) opts.add(Obj.of().with("text", m.pollOptions.get(i)).with("votes", counts[i]));
            o.with("poll", Obj.of().with("options", opts).with("total", m.pollVotes.size()).with("myVote", mine));
        }
        return o;
    }
}
