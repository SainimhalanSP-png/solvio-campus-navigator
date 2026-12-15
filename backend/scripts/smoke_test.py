import time
# End-to-end smoke test against a running backend with the demo data (python backend/scripts/smoke_test.py).
import json, urllib.request, urllib.error
B="http://localhost:8080/api/v1"
def call(method, path, token=None, body=None):
    req=urllib.request.Request(B+path, method=method, data=None if body is None else json.dumps(body).encode(),
        headers={"Content-Type":"application/json", **({"Authorization":"Bearer "+token} if token else {})})
    try:
        with urllib.request.urlopen(req) as r:
            raw=r.read(); return r.status, (json.loads(raw) if raw else None)
    except urllib.error.HTTPError as e:
        raw=e.read(); 
        try: return e.code, json.loads(raw)
        except Exception: return e.code, raw[:200]
IID=next(i["id"] for i in call("GET","/institutions?q=Northfield")[1])
def login(e): return call("POST","/auth/login",body={"institutionId":IID,"email":e,"password":"demo1234"})[1]["token"]
S,S2,T,T2=login("student@demo.edu"),login("student2@demo.edu"),login("teacher@demo.edu"),login("arjun.mehta@demo.edu")
def check(label, cond): print(("PASS " if cond else "FAIL ")+label)

st,tt=call("GET","/student/timetable",S); check("student timetable default week %d (%d classes)"%(st,len(tt)), st==200 and len(tt)>5)
st,tt=call("GET","/teacher/timetable",T); check("teacher timetable default week", st==200)
st,cal=call("GET","/me/calendar",S); check("calendar default week", st==200)

courses=call("GET","/teacher/courses",T)[1]; cs301=[c for c in courses if c["code"]=="CS301"][0]
st,detail=call("GET","/teacher/courses/"+cs301["id"],T); check("teacher sees roster", st==200 and len(detail["roster"])==24)
st,_=call("GET","/teacher/courses/"+cs301["id"],T2); check("other teacher cannot open CS301 (%d)"%st, st in (403,404))
# mark attendance for most recent slot occurrence in the past
slot=detail["slots"][0]
import datetime
d=datetime.date.today()
while d.isoweekday()!=slot["weekday"] or d>=datetime.date.today(): d-=datetime.timedelta(days=1)
recs=[{"studentId":r["studentId"],"present":True} for r in detail["roster"]]
st,res=call("POST","/teacher/courses/%s/attendance"%cs301["id"],T,{"slotId":slot["id"],"date":d.isoformat(),"records":recs}); check("mark attendance %d"%st, st==200)
fut=(datetime.date.today()+datetime.timedelta(days=7)).isoformat()
st,_=call("POST","/teacher/courses/%s/attendance"%cs301["id"],T,{"slotId":slot["id"],"date":fut,"records":recs}); check("future attendance rejected %d"%st, st==400)
st,_=call("POST","/teacher/courses/%s/attendance"%cs301["id"],S,{"slotId":slot["id"],"date":d.isoformat(),"records":recs}); check("student cannot mark attendance %d"%st, st==403)
nxt=datetime.date.today()
while nxt.isoweekday()!=slot["weekday"] or nxt<=datetime.date.today(): nxt+=datetime.timedelta(days=1)
nxt+=datetime.timedelta(days=7)
st,ch=call("POST","/teacher/courses/%s/schedule-changes"%cs301["id"],T,{"slotId":slot["id"],"date":nxt.isoformat(),"type":"cancelled","note":"Test cancellation"}); check("teacher cancels a class %d"%st, st==200)
st,inbox=call("GET","/me/notifications",S); check("student got notification", st==200 and any("ancel" in (n.get("title","")+n.get("body","")) for n in (inbox if isinstance(inbox,list) else inbox.get("items",[]))))

# Privacy between students
call("POST","/me/notes",S,{"title":"Private note","body":"secret"})
st,notes2=call("GET","/me/notes",S2); check("student2 can't see student1 notes", st==200 and not any(n["title"]=="Private note" for n in notes2))
st,ac=call("GET","/student/academics",S2); check("student2 academics are their own", st==200)

# Community: post, anonymous, poll, flagging
st,p=call("POST","/community/posts",S,{"category":"question","title":"Anon test","body":"x","anonymous":True}); check("anonymous post", st==200 and p["author"].get("anonymous"))
st,_=call("POST","/community/posts",S,{"category":"announcement","title":"Fake announcement"}); check("student cannot post announcement %d"%st, st==403)
for tok in (S2, T2, T):
    call("POST","/community/posts/%s/flag"%p["id"],tok)
st,_=call("GET","/community/posts/"+p["id"],S2); check("post hidden after 3 flags (%d)"%st, st==404)
st,q=call("GET","/community/moderation",T); check("moderation queue shows real author", st==200 and any(x["id"]==p["id"] and x.get("realAuthor") for x in q))
st,_=call("GET","/community/moderation",S); check("student has no moderation %d"%st, st==403)

# Lost and found claim -> private thread
# A fresh listing each run, so the test can be repeated against the same database.
st,card=call("POST","/community/lost-found",T,{"type":"found","title":"Smoke test umbrella %d"%time.time_ns(),"category":"Other","verificationQuestion":"What colour is it?"})
check("teacher reports found item %d"%st, st==200)
st,c=call("POST","/community/lost-found/%s/claim"%card["id"],S,{"message":"I think this is mine","answer":"Green"}); check("claim creates thread %d"%st, st==200 and c.get("threadId"))
st,_=call("GET","/community/threads/%s/messages"%c["threadId"],S2); check("third student can't read thread %d"%st, st==404)
st,m=call("GET","/community/threads/%s/messages"%c["threadId"],S); check("claimant reads thread", st==200 and len(m)==1)

# Groups
st,gs=call("GET","/community/groups",S); check("student groups (%d)"%len(gs), st==200 and len(gs)>=3)
g=[x for x in gs if x["kind"]=="course"][0]
st,_=call("POST","/community/groups/%s/messages"%g["id"],S,{"body":"Hello class"}); check("send group message %d"%st, st==200)
st,gt=call("GET","/community/groups",T2); check("teacher Mehta groups exclude CS301 group", st==200 and not any(x["id"]==g["id"] for x in gt if x["name"].startswith("CS301")))
st,_=call("GET","/community/groups/%s/messages"%g["id"],login("zoe.adams@demo.edu")); check("non-member can't read course group %d"%st, st==404)

# Campus
st,graph=call("GET","/campus/graph",S); check("graph %d nodes %d edges"%(len(graph["nodes"]),len(graph["edges"])), st==200 and len(graph["nodes"])>100)
st,sc=call("POST","/campus/checkpoints/scan",S,{"code":"solvio://checkpoint/NF-LIB-0-ENT"}); check("QR scan resolves %s"%(sc.get("label") if isinstance(sc,dict) else sc), st==200)
check("QR scan gives the sign's map position for camera navigation", isinstance(sc,dict) and isinstance(sc.get("x"),(int,float)) and isinstance(sc.get("y"),(int,float)))
st,h=call("GET","/campus/heatmap",S); check("heatmap", st==200)
st,tr=call("GET","/campus/transport",S); check("transport routes %d"%len(tr["routes"]), st==200 and len(tr["routes"])==2)
st,_=call("POST","/campus/reports",S,{"kind":"elevatorBroken","targetId":"SCI-2-E"}); check("report broken elevator %d"%st, st==200)
