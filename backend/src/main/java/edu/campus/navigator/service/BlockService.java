package edu.campus.navigator.service;

import edu.campus.navigator.repo.Repositories.UserBlockRepo;
import java.util.HashSet;
import java.util.Set;
import org.springframework.stereotype.Service;

/**
 * Who a person must not see. Blocking works both ways: the blocker no longer sees the other person's
 * posts, comments, messages and listings, and the blocked person no longer sees the blocker's, so neither
 * can reach the other through the community.
 */
@Service
public class BlockService {
    private final UserBlockRepo blocks;

    public BlockService(UserBlockRepo blocks) { this.blocks = blocks; }

    /** Everyone [userId] has blocked or been blocked by. */
    public Set<String> hiddenFor(String userId) {
        Set<String> out = new HashSet<>();
        for (var b : blocks.findByBlockerIdOrBlockedId(userId, userId)) {
            out.add(b.blockerId.equals(userId) ? b.blockedId : b.blockerId);
        }
        return out;
    }

    public boolean between(String a, String b) {
        return blocks.findByBlockerIdAndBlockedId(a, b).isPresent() || blocks.findByBlockerIdAndBlockedId(b, a).isPresent();
    }
}
