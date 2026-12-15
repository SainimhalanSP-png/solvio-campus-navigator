package edu.campus.navigator.domain;

import com.fasterxml.jackson.annotation.JsonIgnore;
import edu.campus.navigator.domain.Enums.*;
import jakarta.persistence.*;
import java.time.Instant;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** Feed, lost & found, events, clubs, groups and private message threads. */
public final class Community {
    private Community() {}

    @Entity @Table(name = "post", indexes = @Index(columnList = "institutionId,status"))
    public static class Post extends BaseEntity {
        public String authorId;
        public boolean anonymous;
        @Enumerated(EnumType.STRING) public PostCategory category;
        public String title;
        @Column(length = 4000) public String body;
        @ElementCollection(fetch = FetchType.EAGER) @OrderColumn public List<String> pollOptions = new ArrayList<>();
        @Enumerated(EnumType.STRING) public PostStatus status = PostStatus.published;
        @JsonIgnore @ElementCollection(fetch = FetchType.EAGER) public Set<String> flaggedBy = new HashSet<>();
        @JsonIgnore @ElementCollection(fetch = FetchType.EAGER) public Set<String> likedBy = new HashSet<>();
        public String moderationNote;
    }

    @Entity @Table(name = "post_comment", indexes = @Index(columnList = "postId"))
    public static class PostComment extends BaseEntity {
        public String postId;
        public String authorId;
        public boolean anonymous;
        @Column(length = 1500) public String body;
        public boolean removed;
    }

    @Entity @Table(name = "poll_vote", uniqueConstraints = @UniqueConstraint(columnNames = {"postId", "voterId"}))
    public static class PollVote extends BaseEntity {
        public String postId;
        public String voterId;
        public int optionIndex;
    }

    @Entity @Table(name = "lost_found", indexes = @Index(columnList = "institutionId,status"))
    public static class LostFoundItem extends BaseEntity {
        @Enumerated(EnumType.STRING) public LostFoundType type;
        public String reporterId;
        public String title;
        @Column(length = 1500) public String description;
        public String category;     // "Electronics", "ID card", "Keys"…
        public String poiId;        // last seen / found at
        public String nodeId;
        public Instant occurredAt;
        @JsonIgnore @Lob @Basic(fetch = FetchType.LAZY) public byte[] photo;
        public String photoType;
        /** Finder's private question that a claimant must answer (e.g. "What's the lock-screen photo?"). */
        public String verificationQuestion;
        @Enumerated(EnumType.STRING) public LostFoundStatus status = LostFoundStatus.open;
        public Instant resolvedAt;
    }

    @Entity @Table(name = "lost_found_claim", indexes = @Index(columnList = "itemId"))
    public static class LostFoundClaim extends BaseEntity {
        public String itemId;
        public String claimantId;
        @Column(length = 1000) public String message;
        @Column(length = 500) public String answer;
        @Enumerated(EnumType.STRING) public ClaimStatus status = ClaimStatus.pending;
        public String threadId;
    }

    @Entity @Table(name = "campus_event", indexes = @Index(columnList = "institutionId,startsAt"))
    public static class CampusEvent extends BaseEntity {
        public String title;
        @Column(length = 2000) public String description;
        @Enumerated(EnumType.STRING) public EventCategory category;
        public Instant startsAt;
        public Instant endsAt;
        public String poiId;
        public String organizer;
        public String clubId;
        public String registrationUrl;
        public String createdBy;
        /** "open": anyone can join at once. "approval": people ask, and the organisers admit them. */
        public String joinMode;
        /** Most people who can attend; null = no limit. */
        public Integer capacity;
        /** Who can take part, what to bring, rules. */
        @Column(length = 1000) public String requirements;
        /** Prizes, certificates, perks. */
        @Column(length = 1000) public String prizes;
        /** Team size, e.g. "2–4 people" (hackathons). */
        public String teamSize;
        /** How to reach the organisers. */
        public String contact;
        /** Last day to sign up; null = until it starts. */
        public Instant registrationClosesAt;
    }

    @Entity @Table(name = "event_rsvp", uniqueConstraints = @UniqueConstraint(columnNames = {"eventId", "userId"}))
    public static class EventRsvp extends BaseEntity {
        public String eventId;
        public String userId;
        /** null or "going": attending. "pending": waiting for the organisers. */
        public String status;
        /** What the person wrote when asking to join. */
        @Column(length = 500) public String note;
    }

    @Entity @Table(name = "club", indexes = @Index(columnList = "institutionId"))
    public static class Club extends BaseEntity {
        public String name;
        public String category;
        @Column(length = 2000) public String description;
        public String contactEmail;
        public String meetingInfo;
        public boolean recruiting;
        @Column(length = 500) public String recruitingNote;
        public String leadId;
        public String groupId;
        /** "open": anyone can join at once. "approval": people ask, and the lead admits them. */
        public String joinMode;
        /** Where the club usually meets (a place on the campus map). */
        public String poiId;
    }

    @Entity @Table(name = "club_member", uniqueConstraints = @UniqueConstraint(columnNames = {"clubId", "userId"}))
    public static class ClubMember extends BaseEntity {
        public String clubId;
        public String userId;
        /** null or "member": in the club. "pending": asked to join, waiting for the lead. */
        public String status;
        @Column(length = 500) public String note;
    }

    /**
     * A chat space. Course and department groups are created automatically and their membership
     * follows enrollment; project groups are created by a student and members are added by the owner.
     */
    @Entity @Table(name = "chat_group", indexes = @Index(columnList = "institutionId"))
    public static class ChatGroup extends BaseEntity {
        @Enumerated(EnumType.STRING) public GroupKind kind;
        public String name;
        @Column(length = 500) public String description;
        public String courseId;
        public String department;
        public String ownerId;
        /** Teachers/owners can switch a group to announcements-only. */
        public boolean announcementsOnly;
        /** Only admins can change the name and description. */
        @Column(columnDefinition = "boolean default false not null") public boolean infoAdminsOnly;
        public String pinnedMessageId;
        public String createdBy;
    }

    @Entity @Table(name = "group_member", uniqueConstraints = @UniqueConstraint(columnNames = {"groupId", "userId"}))
    public static class GroupMember extends BaseEntity {
        public String groupId;
        public String userId;
        public boolean moderator;
        /** When this member last opened the chat (unread counts and "read by"). */
        public Instant lastReadAt;
        /** Who added them (null when membership follows enrolment). */
        public String addedBy;
    }

    @Entity @Table(name = "group_message", indexes = @Index(columnList = "groupId,createdAt"))
    public static class GroupMessage extends BaseEntity {
        public String groupId;
        public String authorId;
        @Column(length = 2000) public String body;
        public String fileId;
        @ElementCollection(fetch = FetchType.EAGER) @OrderColumn public List<String> pollOptions = new ArrayList<>();
        @JsonIgnore @ElementCollection(fetch = FetchType.EAGER) public Set<String> pollVotes = new HashSet<>(); // "userId:index"
        public boolean removed;
        /** null (text/poll), "image", "file", "audio", or "system" (someone joined, left, was added…). */
        public String kind;
        public Integer durationMs;
        @Column(length = 1000) public String waveform;
        /** The message this one answers. */
        public String replyToId;
    }

    /** Private two-person conversation (lost & found contact without exposing emails/phone numbers). */
    @Entity @Table(name = "message_thread")
    public static class MessageThread extends BaseEntity {
        public String userA;
        public String userB;
        public String subject;
        public String contextLink;
        public Instant lastMessageAt;
        /** Chats one student starts with another: "pending" until the other person accepts, or "declined".
         *  Null for conversations that need no acceptance (lost & found contact) and for accepted chats. */
        public String status;
        /** Who asked for the chat. Only they can write while it is pending, and only one message. */
        public String requesterId;
    }

    @Entity @Table(name = "thread_message", indexes = @Index(columnList = "threadId,createdAt"))
    public static class ThreadMessage extends BaseEntity {
        public String threadId;
        public String authorId;
        @Column(length = 2000) public String body;
        /** An attached photo, file or voice message (a locker file shared with this conversation). */
        public String fileId;
        /** "image", "file" or "audio"; null for plain text. */
        public String kind;
        /** Voice messages: length, and the loudness bars drawn as the sound wave (0–100, comma separated). */
        public Integer durationMs;
        @Column(length = 1000) public String waveform;
    }

    /**
     * One person blocking another. Either side stops seeing the other's posts, comments, messages and
     * listings, and neither can message the other. When the block came from anonymous content the
     * blocker never learns who it was: [hiddenIdentity] keeps the name out of their blocked list.
     */
    @Entity @Table(name = "user_block", indexes = {@Index(columnList = "blockerId"), @Index(columnList = "blockedId")},
            uniqueConstraints = @UniqueConstraint(columnNames = {"blockerId", "blockedId"}))
    public static class UserBlock extends BaseEntity {
        public String blockerId;
        public String blockedId;
        public boolean hiddenIdentity;
        /** Where the block was made, e.g. "a post", "a group chat". */
        public String source;
    }

    /** A report about a person (not just one post), reviewed by the institution's moderators. */
    @Entity @Table(name = "user_report", indexes = {@Index(columnList = "institutionId,status"), @Index(columnList = "reportedId")})
    public static class UserReport extends BaseEntity {
        public String reporterId;
        public String reportedId;
        /** harassment, hate, spam, sexual, violence, impersonation, self_harm, other */
        public String reason;
        @Column(length = 1000) public String details;
        /** What was reported: post, comment, group_message, thread, lost_found, user — and its id. */
        public String contextKind;
        public String contextId;
        @Column(length = 600) public String excerpt;
        public String status = "open";
        public String resolvedBy;
        public Instant resolvedAt;
        @Column(length = 300) public String resolution;
    }
}
