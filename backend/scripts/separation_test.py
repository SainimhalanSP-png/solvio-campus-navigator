"""End-to-end checks for the Institution / Personal split. Run against a server with the demo data:
    python scripts/separation_test.py [http://localhost:8080]
Creates throwaway accounts (unique emails) each run, so it can be repeated."""
import json, sys, time, urllib.request

B = (sys.argv[1] if len(sys.argv) > 1 else "http://localhost:8080") + "/api/v1"
PW = "demo1234"
fails = 0


def call(m, p, tok=None, body=None):
    r = urllib.request.Request(B + p, method=m, data=None if body is None else json.dumps(body).encode(),
                               headers={"Content-Type": "application/json", **({"Authorization": "Bearer " + tok} if tok else {})})
    try:
        with urllib.request.urlopen(r) as x:
            d = x.read()
            return x.status, (json.loads(d) if d else None)
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            return e.code, json.loads(raw) if raw else None
        except ValueError:
            return e.code, raw.decode(errors="replace")[:200]


def check(name, ok):
    global fails
    print(("PASS " if ok else "FAIL ") + name)
    if not ok:
        fails += 1


stamp = time.time_ns()

# ---- Directory: country -> region -> institution ------------------------------------
st, d = call("GET", "/institutions/directory")
check("directory lists Demo / Demo Region", st == 200 and any(c["country"] == "Demo" and any(r["region"] == "Demo Region" for r in c["regions"]) for c in d))
check("personal spaces never listed", st == 200 and all(c["country"] != "Personal" for c in d))
st, lst = call("GET", "/institutions?country=Demo&region=Demo%20Region")
inst = next((i for i in lst if i["name"].startswith("Northfield")), None) if st == 200 else None
check("filter by country + region finds Northfield", inst is not None)
check("institution advertises its sign-in rule", inst and inst["loginWith"] == "email" and "demo.edu" in inst["emailDomains"])
st, every = call("GET", "/institutions")
check("plain search excludes personal spaces", st == 200 and all(i["name"] != "Personal" for i in every))
IID = inst["id"]

# ---- Real institutions from the catalogue --------------------------------------------
st, found = call("GET", "/institutions?country=India&region=Tamil%20Nadu&q=anna%20university&limit=5")
anna = next((i for i in found if i["name"] == "Anna University"), None) if st == 200 else None
check("real catalogue: Anna University is listed under India / Tamil Nadu", anna is not None and "annauniv.edu" in anna["emailDomains"])
if anna and not anna["onSolvio"]:
    st, _ = call("POST", "/auth/login", None, {"institutionId": anna["id"], "identifier": "someone@annauniv.edu", "password": "whatever123"})
    check("can't sign in to a listed institution that isn't set up yet (%d)" % st, st == 409)
    st, _ = call("POST", "/auth/register", None, {"institutionId": anna["id"], "name": "A B", "email": "ab@annauniv.edu", "password": "longpassword1"})
    check("can't create an account there either (%d)" % st, st == 409)
    st, _ = call("POST", "/institutions", None, {"claimId": anna["id"], "adminName": "Not Staff", "adminEmail": "x%d@gmail.com" % stamp,
                                                  "adminPassword": "longpassword1", "timezone": "Asia/Kolkata"})
    check("setting it up needs its official email domain (%d)" % st, st == 400)
st, d = call("GET", "/institutions/directory")
india = next((c for c in d if c["country"] == "India"), None) if st == 200 else None
check("directory has real countries and states", india is not None and india["institutions"] > 10000 and any(r["region"] == "Kerala" for r in india["regions"]))

# ---- An institution that isn't listed: every detail entered by hand, all required -----
dom = "t%d.example.org" % stamp
full = {"name": "Test Polytechnic %d" % stamp, "shortName": "TP", "kind": "Polytechnic", "country": "Testland", "region": "North",
        "city": "Testville", "address": "1 College Road", "website": "www." + dom, "latitude": 51.5, "longitude": -0.12,
        "mapRadius": 150, "timezone": "Europe/London", "loginWith": "email", "emailDomains": dom, "maxGradePoints": 4,
        "attendanceTarget": 80, "degreeCredits": 120, "termName": "Autumn", "termStart": "2026-09-01", "termEnd": "2026-12-15",
        "openStudentSignup": True, "avatarStyle": "initials", "adminName": "Test Admin", "adminEmail": "it@" + dom,
        "adminPassword": "longpassword1"}
st, r = call("POST", "/institutions", None, {k: v for k, v in full.items() if k != "address"})
check("manual set-up refuses a missing detail (%d %s)" % (st, r and r.get("error")), st == 400 and "address" in (r or {}).get("error", "").lower())
st, r = call("POST", "/institutions", None, dict(full, adminEmail="someone%d@gmail.com" % stamp))
check("manual set-up needs the admin's email on the institution's domain (%d)" % st, st == 400)
st, r = call("POST", "/institutions", None, dict(full, termEnd="2026-08-01"))
check("manual set-up refuses a term that ends before it starts (%d)" % st, st == 400)
st, r = call("POST", "/institutions", None, full)
made = r.get("institution", {}) if st == 200 else {}
check("manual set-up with every detail works (%d)" % st, st == 200 and made.get("website") == "https://www." + dom
      and made.get("maxGradePoints") == 4 and made.get("avatarStyle") == "initials" and made.get("termEnd") == "2026-12-15")
st, r = call("POST", "/institutions", None, dict(full, name="Another %d" % stamp, adminEmail="it2@" + dom))
check("a second institution can't take the same email domain (%d)" % st, st == 409)

# ---- Admin security: proof of ownership, 2-step sign-in, audit log -----------------------
import base64, hashlib, hmac, struct
def totp(secret, step):
    key = base64.b32decode(secret + "=" * (-len(secret) % 8))
    h = hmac.new(key, struct.pack(">Q", step), hashlib.sha1).digest()
    o = h[-1] & 15
    return "%06d" % ((struct.unpack(">I", h[o:o + 4])[0] & 0x7fffffff) % 1000000)

atok = r0_tok = None
if made:
    iid2 = made["id"]
    st, reg = call("POST", "/auth/register", None, {"institutionId": iid2, "role": "student", "name": "Early Student",
                                                     "email": "s1@" + dom, "password": "longpassword1"})
    check("students can't join before the institution is verified (%d)" % st, st == 409 and "verified" in str(reg))
    st, lg = call("POST", "/auth/login", None, {"institutionId": iid2, "email": "it@" + dom, "password": "longpassword1"})
    atok = lg.get("token") if st == 200 else None
    check("the admin can sign in before verification (%d)" % st, atok is not None)
    st, v = call("GET", "/admin/verification", atok)
    check("verification shows a code to publish (%d)" % st, st == 200 and v["token"].startswith("solvio-verification=") and v["verified"] is False)
    st, v = call("POST", "/admin/verification/check", atok)
    check("verification isn't faked: the code isn't published anywhere (%d)" % st, st == 200 and v["verified"] is False)
    st, su = call("POST", "/auth/2fa/setup", atok)
    check("2-step set-up gives an authenticator key (%d)" % st, st == 200 and su["uri"].startswith("otpauth://totp/"))
    now = int(time.time()) // 30
    st, _ = call("POST", "/auth/2fa/enable", atok, {"code": "000000" if totp(su["secret"], now) != "000000" else "111111"})
    check("2-step can't be turned on with a wrong code (%d)" % st, st == 400)
    st, en = call("POST", "/auth/2fa/enable", atok, {"code": totp(su["secret"], now)})
    check("2-step turns on with the right code (%d)" % st, st == 200 and en.get("token"))
    st, _ = call("GET", "/admin/verification", atok)
    check("turning it on signs out older sessions (%d)" % st, st == 401)
    atok = en.get("token")
    st, lg = call("POST", "/auth/login", None, {"institutionId": iid2, "email": "it@" + dom, "password": "longpassword1"})
    check("password alone isn't enough any more (%d)" % st, st == 200 and lg.get("twoFactorRequired") is True and "token" not in lg)
    st, _ = call("POST", "/auth/login", None, {"institutionId": iid2, "email": "it@" + dom, "password": "longpassword1", "code": totp(su["secret"], now)})
    check("a code can't be used twice (%d)" % st, st == 401)
    st, lg = call("POST", "/auth/login", None, {"institutionId": iid2, "email": "it@" + dom, "password": "longpassword1", "code": totp(su["secret"], now + 1)})
    check("password plus a fresh code signs in (%d)" % st, st == 200 and lg.get("token"))
    st, log = call("GET", "/admin/audit", atok)
    check("the audit log records admin changes (%d)" % st, st == 200 and any(e["what"] == "Turned on 2-step sign-in" for e in log))
    st, _ = call("POST", "/me/push", atok, {"kind": "unifiedpush", "endpoint": "http://127.0.0.1:8080/api/v1/admin/institution"})
    check("push addresses can't point at the server's own network (%d)" % st, st == 400)
    st, _ = call("POST", "/me/push", atok, {"kind": "apns", "endpoint": "ab" * 32})
    check("an iPhone can register for notifications (%d)" % st, st == 200)
    st, new = call("GET", "/me/notifications/new?after=0", atok)
    check("the background check endpoint answers (%d)" % st, st == 200 and isinstance(new, list))
    st, _ = call("POST", "/auth/2fa/disable", atok, {"password": "wrongpassword", "code": totp(su["secret"], now + 1)})
    check("2-step can't be turned off without the password (%d)" % st, st == 403)

# ---- Institution sign-in -----------------------------------------------------------
st, _ = call("POST", "/auth/login", None, {"email": "student@demo.edu", "password": PW})
check("sign-in without choosing a side is refused (%d)" % st, st == 400)
st, s = call("POST", "/auth/login", None, {"institutionId": IID, "email": "student@demo.edu", "password": PW})
check("student signs in to Northfield", st == 200 and s["user"]["space"] == "institution")
S = s["token"]
st, a = call("POST", "/auth/login", None, {"institutionId": IID, "email": "admin@demo.edu", "password": PW})
A = a["token"]

st, r = call("POST", "/auth/register", None, {"institutionId": IID, "role": "student", "name": "Out Sider",
                                              "email": "outsider%d@gmail.com" % stamp, "password": "longpassword1"})
check("non-institution email can't register (%d)" % st, st == 400)
st, r = call("POST", "/auth/register", None, {"institutionId": IID, "role": "student", "name": "New Student",
                                              "email": "new%d@demo.edu" % stamp, "password": "longpassword1"})
check("institution email can register", st == 200)

# ---- Admin-created accounts with temporary passwords -----------------------------------
st, rows = call("POST", "/admin/users", A, {"people": [
    {"name": "Temp Person", "email": "temp%d@demo.edu" % stamp, "role": "student", "memberNumber": "NF-T%d" % (stamp % 100000)},
    {"name": "Wrong Domain", "email": "wrong%d@gmail.com" % stamp, "role": "student"}]})
check("admin adds a list; bad row reported, good row created", st == 200 and rows[0]["ok"] and not rows[1]["ok"])
temp = rows[0]["temporaryPassword"]
st, t = call("POST", "/auth/login", None, {"institutionId": IID, "email": "temp%d@demo.edu" % stamp, "password": temp})
check("temporary password works and forces a change", st == 200 and t["user"]["mustChangePassword"] is True)
st, t2 = call("POST", "/auth/change-password", t["token"], {"currentPassword": temp, "newPassword": "brandnewpass1"})
check("after changing, the flag clears", st == 200 and t2["user"]["mustChangePassword"] is False)
st, _ = call("POST", "/admin/users", S, {"people": []})
check("students can't create accounts (%d)" % st, st == 403)

# ---- ID-based sign-in ----------------------------------------------------------------
call("PUT", "/admin/institution", A, {"loginWith": "memberId"})
st, _ = call("POST", "/auth/login", None, {"institutionId": IID, "identifier": "NF-T%d" % (stamp % 100000), "password": "brandnewpass1"})
check("ID sign-in works when the institution uses IDs (%d)" % st, st == 200)
st, _ = call("POST", "/auth/login", None, {"institutionId": IID, "email": "temp%d@demo.edu" % stamp, "password": "brandnewpass1"})
check("students can't use email when IDs are required (%d)" % st, st == 401)
st, _ = call("POST", "/auth/login", None, {"institutionId": IID, "email": "admin@demo.edu", "password": PW})
check("admins can still use email", st == 200)
call("PUT", "/admin/institution", A, {"loginWith": "email"})

# ---- Personal accounts ---------------------------------------------------------------
st, p = call("POST", "/auth/login", None, {"space": "personal", "email": "personal@demo.edu", "password": PW})
check("demo personal account signs in", st == 200 and p["user"]["space"] == "personal" and p["user"]["role"] == "personal")
P = p["token"]
st, _ = call("POST", "/auth/login", None, {"space": "personal", "email": "student@demo.edu", "password": PW})
check("institution account can't sign in on the personal side (%d)" % st, st == 401)
st, _ = call("POST", "/auth/login", None, {"institutionId": IID, "email": "personal@demo.edu", "password": PW})
check("personal account can't sign in to an institution (%d)" % st, st == 401)

email = "me%d@gmail.com" % stamp
st, n = call("POST", "/auth/register/personal", None, {"name": "Any Body", "email": email, "password": "longpassword1", "timezone": "Europe/London"})
check("personal sign-up with any email", st == 200 and n["user"]["institution"]["timezone"] == "Europe/London")
st, _ = call("POST", "/auth/register/personal", None, {"name": "Any Body", "email": email, "password": "longpassword1"})
check("duplicate personal email refused (%d)" % st, st == 409)
st, _ = call("POST", "/auth/register/personal", None, {"name": "Same Email", "email": "new%d@demo.edu" % stamp, "password": "longpassword1"})
check("an institution email can also have a separate personal account", st == 200)

# ---- The wall between the two sides --------------------------------------------------
for path in ["/campus/graph", "/community/posts", "/student/academics", "/teacher/courses", "/admin/institution", "/campus/transport"]:
    st, _ = call("GET", path, P)
    check("personal blocked from %s (%d)" % (path, st), st == 403)
for path in ["/me/tasks", "/me/notes", "/me/habits", "/personal/overview"]:
    st, _ = call("GET", path, P)
    check("personal can use %s (%d)" % (path, st), st == 200)
for tok, who in [(S, "student"), (A, "admin")]:
    st, _ = call("GET", "/personal/overview", tok)
    check("%s blocked from personal academics (%d)" % (who, st), st == 403)

# ---- Blocking and reporting (Google Play UGC rules) -------------------------------------
TEMP = t2["token"]
st, mine = call("POST", "/community/posts", S, {"category": "discussion", "title": "Study group %d" % stamp, "body": "Anyone?"})
st, spam = call("POST", "/community/posts", TEMP, {"category": "discussion", "title": "Spam %d" % stamp, "body": "buy now", "anonymous": True})
st, feed = call("GET", "/community/posts", S)
check("feed shows the other student's post before blocking", st == 200 and any(x["id"] == spam["id"] for x in feed))
st, blk = call("POST", "/community/blocks", S, {"postId": spam["id"]})
check("block someone through their anonymous post", st == 200 and blk["already"] is False)
st, feed = call("GET", "/community/posts", S)
check("blocked person's posts are gone from my feed", st == 200 and not any(x["id"] == spam["id"] for x in feed))
st, feed2 = call("GET", "/community/posts", TEMP)
check("and mine are gone from theirs", st == 200 and not any(x["id"] == mine["id"] for x in feed2))
st, _ = call("POST", "/community/posts/%s/comments" % mine["id"], TEMP, {"body": "hey"})
check("blocked person can't reply to my post (%d)" % st, st == 403)
st, lst = call("GET", "/community/blocks", S)
check("blocked list hides an anonymous author's name", st == 200 and lst and lst[0]["name"] == "Someone who posted anonymously" and lst[0]["hiddenIdentity"])
st, ann = call("POST", "/community/posts", A, {"category": "announcement", "title": "Notice %d" % stamp, "body": "x"})
st, _ = call("POST", "/community/blocks", S, {"postId": ann["id"]})
check("staff can't be blocked, only reported (%d)" % st, st == 400)
st, _ = call("POST", "/community/blocks", S, {"postId": mine["id"]})
check("can't block yourself (%d)" % st, st == 400)
st, _ = call("POST", "/community/reports", S, {"postId": spam["id"], "reason": "nonsense"})
check("report needs a real reason (%d)" % st, st == 400)
st, rep = call("POST", "/community/reports", S, {"postId": spam["id"], "reason": "spam", "details": "Selling things"})
check("report a person through their post", st == 200)
st, _ = call("GET", "/community/reports", S)
check("students can't read reports (%d)" % st, st == 403)
st, open_reports = call("GET", "/community/reports", A)
check("moderators see the report", st == 200 and any(r["id"] == rep["id"] for r in open_reports))
st, _ = call("POST", "/community/reports/%s/resolve" % rep["id"], A, {"action": "actioned", "note": "Removed"})
check("moderator resolves the report", st == 200)
st, _ = call("DELETE", "/community/blocks/%s" % blk["id"], S)
st, feed = call("GET", "/community/posts", S)
check("unblocking brings their posts back", st == 200 and any(x["id"] == spam["id"] for x in feed))
call("DELETE", "/community/posts/%s" % spam["id"], A)
call("DELETE", "/community/posts/%s" % mine["id"], A)
call("DELETE", "/community/posts/%s" % ann["id"], A)

# ---- Personal academics --------------------------------------------------------------
st, o = call("GET", "/personal/overview", P)
check("demo overview has CGPA and terms", st == 200 and o["cgpa"] is not None and len(o["terms"]) >= 3)
N = n["token"]
st, c = call("POST", "/personal/courses", N, {"name": "Organic Chemistry", "code": "CH210", "credits": 4, "termName": "Year 2", "termOrder": 2})
check("add a course", st == 200)
cid = c["id"]
st, a1 = call("POST", "/personal/courses/%s/assessments" % cid, N, {"name": "Midterm", "maxMarks": 50, "weight": 40, "score": 42})
check("add a mark", st == 200 and a1["score"] == 42)
st, _ = call("POST", "/personal/courses/%s/assessments" % cid, N, {"name": "Bad", "maxMarks": 10, "weight": 10, "score": 11})
check("mark above max refused (%d)" % st, st == 400)
st, _ = call("POST", "/personal/courses/%s/classes" % cid, N, {"weekday": 2, "start": "10:00", "end": "11:30", "room": "Lab 3"})
check("add a weekly class", st == 200)
import datetime
d1 = (datetime.date.today() - datetime.timedelta(days=2)).isoformat()
d2 = (datetime.date.today() - datetime.timedelta(days=1)).isoformat()
st, _ = call("PUT", "/personal/attendance", N, {"date": d1, "entries": [{"courseId": cid, "held": 3, "attended": 2}]})
check("mark a day: 2 of 3 classes", st == 200)
st, _ = call("PUT", "/personal/attendance", N, {"date": d1, "entries": [{"courseId": cid, "held": 3, "attended": 2}]})
st, sheet = call("PUT", "/personal/attendance", N, {"date": d2, "entries": [{"courseId": cid, "held": 1, "attended": 1}]})
check("re-marking the same day replaces it", st == 200 and sheet["courses"][0]["held"] == 1)
st, _ = call("PUT", "/personal/attendance", N, {"date": d2, "entries": [{"courseId": cid, "held": 1, "attended": 2}]})
check("attended above held refused (%d)" % st, st == 400)
future = (datetime.date.today() + datetime.timedelta(days=3)).isoformat()
st, _ = call("PUT", "/personal/attendance", N, {"date": future, "entries": [{"courseId": cid, "held": 1, "attended": 1}]})
check("future days refused (%d)" % st, st == 400)
st, _ = call("PUT", "/personal/attendance", P, {"date": d1, "entries": [{"courseId": cid, "held": 1, "attended": 1}]})
check("another account can't mark my course (%d)" % st, st == 404)
st, sh = call("GET", "/personal/attendance?date=" + d1, N)
check("day sheet shows what was saved", st == 200 and sh["courses"][0]["recorded"] and sh["courses"][0]["attended"] == 2)
st, o = call("GET", "/personal/overview", N)
att = o["terms"][0]["courses"][0]["attendance"] if st == 200 and o["terms"] else {}
check("attendance totals add up by day (3 of 4)", att.get("attended") == 3 and att.get("held") == 4 and att.get("percent") == 75.0 and len(att.get("log", [])) == 2)
st, o = call("GET", "/personal/overview", N)
course = o["terms"][0]["courses"][0] if st == 200 and o["terms"] else {}
check("course percent from marks (84%) and a letter", course.get("percent") == 84.0 and course.get("letter") is not None)
st, tt = call("GET", "/personal/timetable", N)
check("timetable has the weekly class", st == 200 and any(x["code"] == "CH210" for x in tt))
st, cal = call("GET", "/me/calendar", N)
check("calendar includes personal classes", st == 200 and any(x["kind"] == "class" for x in cal))
st, _ = call("PUT", "/personal/courses/%s" % cid, P, {"name": "Hijack"})
check("another personal account can't touch it (%d)" % st, st == 404)
st, sset = call("PUT", "/personal/settings", N, {"attendanceTarget": 80, "gradeScale": "A:85:4,B:70:3,C:55:2,D:40:1,F:0:0", "maxGradePoints": 4})
check("personal grading settings", st == 200 and sset["maxGradePoints"] == 4)
# Personal records: journal, flashcards, goals... owner-only, typed, cascading.
st, deck = call("POST", "/personal/records", N, {"kind": "deck", "title": "Chemistry", "data": {"about": "x"}})
check("create a flashcard deck", st == 200 and deck["kind"] == "deck" and deck["data"]["about"] == "x")
st, card = call("POST", "/personal/records", N, {"kind": "card", "title": "Q", "refId": deck["id"], "data": {"front": "Q", "back": "A"}, "dueAt": "2026-01-01T00:00:00Z"})
check("create a card in it", st == 200 and card["refId"] == deck["id"] and card["dueAt"].startswith("2026-01-01"))
st, _ = call("POST", "/personal/records", N, {"kind": "anything", "title": "x"})
check("unknown kind refused (%d)" % st, st == 400)
st, _ = call("POST", "/personal/records", N, {"kind": "journal", "data": [1, 2]})
check("details must be an object (%d)" % st, st == 400)
st, lst = call("GET", "/personal/records?kind=card", N)
check("list by kind", st == 200 and len(lst) == 1)
st, lst = call("GET", "/personal/records?kind=card", P)
check("another personal account sees none of them", st == 200 and lst == [])
st, _ = call("PUT", "/personal/records/%s" % card["id"], P, {"title": "Hijack"})
check("another personal account can't edit (%d)" % st, st == 404)
st, _ = call("DELETE", "/personal/records/%s" % deck["id"], P)
check("another personal account can't delete (%d)" % st, st == 404)
st, _ = call("GET", "/personal/records", S)
check("institution accounts can't reach personal records (%d)" % st, st == 403)
st, upd = call("PUT", "/personal/records/%s" % card["id"], N, {"data": {"front": "Q", "back": "B", "interval": 3}})
check("update a card", st == 200 and upd["data"]["back"] == "B")
st, _ = call("DELETE", "/personal/records/%s" % deck["id"], N)
st, lst = call("GET", "/personal/records?kind=card", N)
check("deleting a deck deletes its cards", st == 200 and lst == [])
# Per-kind validation, link integrity, deep cascades, indexed dates and totals.
st, _ = call("POST", "/personal/records", N, {"kind": "card", "title": "Q", "data": {"back": "A"}})
check("a card needs its front (%d)" % st, st == 400)
st, _ = call("POST", "/personal/records", N, {"kind": "expense", "title": "x", "data": {"amount": -5, "date": "2026-12-01"}})
check("negative expense refused (%d)" % st, st == 400)
st, _ = call("POST", "/personal/records", N, {"kind": "expense", "title": "x", "data": {"amount": 5, "date": "yesterday"}})
check("bad expense date refused (%d)" % st, st == 400)
st, _ = call("POST", "/personal/records", N, {"kind": "timeblock", "title": "x", "data": {"date": "2026-12-01", "start": "25:00", "end": "26:00"}})
check("bad block time refused (%d)" % st, st == 400)
st, pdeck = call("POST", "/personal/records", P, {"kind": "deck", "title": "Theirs", "data": {}})
st, _ = call("POST", "/personal/records", N, {"kind": "card", "title": "Q", "refId": pdeck["id"], "data": {"front": "Q", "back": "A"}})
check("can't link to someone else's item (%d)" % st, st == 400)
st, _ = call("POST", "/personal/records", N, {"kind": "card", "title": "Q", "refId": "no-such-id", "data": {"front": "Q", "back": "A"}})
check("can't link to a missing item (%d)" % st, st == 400)
st, _ = call("POST", "/personal/records", N, {"kind": "journal", "title": "x", "refId": cid, "data": {"date": "2026-12-01"}})
check("kinds that can't be linked refuse a link (%d)" % st, st == 400)
st, exam = call("POST", "/personal/records", N, {"kind": "exam", "title": "Mock", "data": {}})
st, q = call("POST", "/personal/records", N, {"kind": "question", "title": "Q", "refId": exam["id"], "data": {"text": "2+2?"}})
st, att = call("POST", "/personal/records", N, {"kind": "attempt", "title": "A", "refId": q["id"], "data": {"total": 1, "correct": 1, "percent": 100}})
check("records carry their field-layout version", st == 200 and att.get("schemaVersion") == 1)
call("DELETE", "/personal/records/%s" % exam["id"], N)
st, lst = call("GET", "/personal/records?kind=attempt", N)
check("deleting removes everything below it, at any depth", st == 200 and lst == [])
for amt, day, cat in [(100, "2026-11-03", "Food"), (50, "2026-12-05", "Food"), (20, "2026-12-06", "Travel")]:
    call("POST", "/personal/records", N, {"kind": "expense", "title": cat, "data": {"amount": amt, "category": cat, "date": day}})
st, lst = call("GET", "/personal/records?kind=expense&from=2026-12-01&to=2026-12-31", N)
check("date-range query on the indexed date", st == 200 and len(lst) == 2)
st, sm = call("GET", "/personal/records/summary?kind=expense&from=2026-12-01&group=category", N)
check("totals by category", st == 200 and sm["sum"] == 70 and [(g["key"], g["sum"]) for g in sm["groups"]] == [("Food", 50), ("Travel", 20)])
st, sm = call("GET", "/personal/records/summary?kind=expense", N)
check("totals by month", st == 200 and [g["key"] for g in sm["groups"]] == ["2026-11", "2026-12"])
st, _ = call("GET", "/personal/records/summary?kind=deck", N)
check("totals only for dated kinds (%d)" % st, st == 400)
st, c2 = call("POST", "/personal/courses", N, {"termName": "Term 9", "termOrder": 9, "code": "TMP", "name": "Temp", "credits": 3})
st, unit = call("POST", "/personal/records", N, {"kind": "unit", "title": "Unit 1", "refId": c2["id"], "data": {"topics": []}})
check("a syllabus unit links to its course", st == 200 and unit["refId"] == c2["id"])
call("DELETE", "/personal/courses/%s" % c2["id"], N)
st, lst = call("GET", "/personal/records?kind=unit", N)
check("deleting a course removes its units", st == 200 and all(u["refId"] != c2["id"] for u in lst))
st, days = call("GET", "/personal/attendance/all", N)
check("all attendance days for backups", st == 200 and isinstance(days, list))
st, a1 = call("POST", "/personal/courses/%s/assessments" % cid, N, {"name": "Lab 1", "maxMarks": 10, "weight": 5, "type": "lab", "submitted": True})
check("assessment type and handed-in", st == 200 and a1["type"] == "lab" and a1["submitted"] is True)
st, _ = call("POST", "/personal/courses/%s/assessments" % cid, N, {"name": "X", "maxMarks": 10, "weight": 5, "type": "party"})
check("unknown assessment type refused (%d)" % st, st == 400)
st, sset = call("PUT", "/personal/settings", N, {"degreeCredits": 120})
check("credits for the degree", st == 200 and sset["degreeCredits"] == 120)
st, ss = call("GET", "/me/study-sessions?days=30", N)
check("focus session history", st == 200 and isinstance(ss, list))

st, _ = call("POST", "/auth/delete-account", N, {"password": "longpassword1"})
check("personal account deletion", st in (200, 204))
st, _ = call("GET", "/personal/overview", N)
check("deleted account's token is dead (%d)" % st, st == 401)

print("\n%d failed" % fails if fails else "\nAll separation checks passed")
sys.exit(1 if fails else 0)
