"""Builds Solvio's list of real universities and colleges, by country and state, from open data.

Sources (all free and openly licensed; fetched once, then everything lives in your own database):
  * Wikidata (CC0), queried through QLever - higher-education institutions: name, country, campus coordinates, website
  * Hipo university-domains-list (MIT)  - official email domains for ~10,000 universities
  * Natural Earth admin-1 (public domain) - state/province boundaries, to place each campus in its state

Output: src/main/resources/catalog/institutions.json.gz, which the server loads into its database on start-up.

    python -I scripts/import_universities.py <work-dir>          # downloads into <work-dir>, then builds
    python -I scripts/import_universities.py <work-dir> --offline   # rebuild from files already downloaded

Re-run it whenever you want a fresh list. It makes two queries in total.
"""
import gzip, json, os, re, sys, time, urllib.parse, urllib.request

UA = "SolvioImporter/1.0 (self-hosted campus app; occasional bulk import)"
# QLever (University of Freiburg) answers SPARQL over the full Wikidata data set much faster than the
# public Wikidata endpoint, so the whole world comes back in one query.
QLEVER = "https://qlever.dev/api/wikidata"
HIPO = "https://raw.githubusercontent.com/Hipo/university-domains-list/master/world_universities_and_domains.json"
ADMIN1 = "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/ne_10m_admin_1_states_provinces.geojson"

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "src", "main", "resources", "catalog", "institutions.json.gz")

PREFIXES = """PREFIX wd: <http://www.wikidata.org/entity/>
PREFIX wdt: <http://www.wikidata.org/prop/direct/>
PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
"""

# Every higher-education institution (any subclass: universities, colleges, institutes of technology,
# medical schools...), with its country, English name, campus coordinates and website. Closed ones are left out.
INSTITUTIONS = PREFIXES + """SELECT ?u ?label ?iso ?coord ?site WHERE {
  ?u wdt:P31/wdt:P279* wd:Q38723 .
  ?u wdt:P17 ?c . ?c wdt:P297 ?iso .
  ?u rdfs:label ?label . FILTER(LANG(?label) = "en")
  MINUS { ?u wdt:P576 ?closed }
  OPTIONAL { ?u wdt:P625 ?coord }
  OPTIONAL { ?u wdt:P856 ?site }
}"""

# The state/province (first-level division) each institution is recorded as being in.
STATES = PREFIXES + """SELECT ?u ?siso ?slabel WHERE {
  ?u wdt:P31/wdt:P279* wd:Q38723 .
  ?u wdt:P17 ?c . ?c wdt:P297 ?siso .
  ?u wdt:P131+ ?s . ?s wdt:P31/wdt:P279* wd:Q10864048 . ?s wdt:P17 ?c .
  MINUS { ?s wdt:P576 ?abolished }
  ?s rdfs:label ?slabel . FILTER(LANG(?slabel) = "en")
}"""

# Everyday names for countries whose Wikidata label is the formal one.
COUNTRY_NAMES = {"CN": "China", "KP": "North Korea", "KR": "South Korea", "CD": "DR Congo", "CG": "Republic of the Congo",
                 "FM": "Micronesia", "LA": "Laos", "MD": "Moldova", "SY": "Syria", "TZ": "Tanzania", "VN": "Vietnam",
                 "BO": "Bolivia", "VE": "Venezuela", "IR": "Iran", "RU": "Russia", "BN": "Brunei", "TW": "Taiwan",
                 "PS": "Palestine", "VA": "Vatican City", "CV": "Cape Verde", "SZ": "Eswatini", "TL": "Timor-Leste"}

COUNTRIES = PREFIXES + """SELECT ?iso ?label WHERE {
  ?c wdt:P297 ?iso . ?c wdt:P31/wdt:P279* wd:Q6256 .
  ?c rdfs:label ?label . FILTER(LANG(?label) = "en")
  MINUS { ?c wdt:P576 ?ended }
}"""


def fetch(url, path, data=None, accept=None, timeout=600):
    req = urllib.request.Request(url, data=data, headers={"User-Agent": UA, **({"Accept": accept} if accept else {})})
    with urllib.request.urlopen(req, timeout=timeout) as r, open(path, "wb") as f:
        f.write(r.read())


def tsv_query(query, path):
    fetch(QLEVER, path, data=urllib.parse.urlencode({"query": query}).encode(), accept="text/tab-separated-values")


def unquote(v):
    """QLever TSV values: <iri>, "text"@en, "text", POINT(...) or empty."""
    v = v.strip()
    if v.startswith("<") and v.endswith(">"):
        return v[1:-1]
    m = re.match(r'^"(.*)"(@[\w-]+|\^\^<[^>]*>)?$', v)
    if m:
        return m.group(1).replace('\\"', '"').replace("\\\\", "\\")
    return v


def read_tsv(path):
    with open(path, encoding="utf-8") as f:
        lines = f.read().split("\n")
    head = [h.lstrip("?") for h in lines[0].split("\t")]
    for line in lines[1:]:
        if line.strip():
            yield dict(zip(head, [unquote(x) for x in line.split("\t")]))


def download(work):
    os.makedirs(work, exist_ok=True)
    if not os.path.exists(os.path.join(work, "hipo.json")):
        print("Downloading email domains list...", flush=True)
        fetch(HIPO, os.path.join(work, "hipo.json"))
    if not os.path.exists(os.path.join(work, "admin1.geojson")):
        print("Downloading state/province boundaries...", flush=True)
        fetch(ADMIN1, os.path.join(work, "admin1.geojson"))
    print("Querying Wikidata (via QLever) for countries...", flush=True)
    tsv_query(COUNTRIES, os.path.join(work, "countries.tsv"))
    print("Querying Wikidata (via QLever) for universities and colleges...", flush=True)
    tsv_query(INSTITUTIONS, os.path.join(work, "institutions.tsv"))
    print("Querying Wikidata (via QLever) for their states and provinces...", flush=True)
    tsv_query(STATES, os.path.join(work, "states.tsv"))


# ---- States from coordinates ------------------------------------------------------------------

class Admin1:
    def __init__(self, path):
        with open(path, encoding="utf-8") as f:
            feats = json.load(f)["features"]
        self.by_country = {}
        self.postal = {}
        for ft in feats:
            p, g = ft["properties"], ft["geometry"]
            if not g:
                continue
            polys = g["coordinates"] if g["type"] == "MultiPolygon" else [g["coordinates"]]
            rings = [poly[0] for poly in polys]
            xs = [x for r in rings for x, _ in r]
            ys = [y for r in rings for _, y in r]
            iso = (p.get("iso_a2") or "").upper()
            # Several spellings: the division itself, and the larger unit it belongs to (e.g. a UK county -> England).
            names = [x for x in (p.get("name"), p.get("name_en"), p.get("geonunit"), p.get("region")) if x]
            if p.get("postal"):
                self.postal[(iso, p["postal"].upper())] = names
            self.by_country.setdefault(iso, []).append((names, (min(xs), min(ys), max(xs), max(ys)), rings))

    @staticmethod
    def _inside(x, y, ring):
        inside, j = False, len(ring) - 1
        for i in range(len(ring)):
            xi, yi = ring[i]
            xj, yj = ring[j]
            if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / ((yj - yi) or 1e-12) + xi:
                inside = not inside
            j = i
        return inside

    def state(self, iso, lng, lat):
        """Candidate names of the state/province containing the point (most specific first)."""
        for names, (x0, y0, x1, y1), rings in self.by_country.get(iso, []):
            if x0 <= lng <= x1 and y0 <= lat <= y1 and any(self._inside(lng, lat, r) for r in rings):
                return names
        return []


# ---- Merge -------------------------------------------------------------------------------------

def host(url):
    if not url:
        return ""
    h = urllib.parse.urlparse(url if "://" in url else "http://" + url).hostname or ""
    return re.sub(r"^www\d?\.", "", h.lower())


def norm(name):
    return re.sub(r"[^a-z0-9]+", " ", name.lower()).strip()


def build(work):
    country_name = {}
    for r in read_tsv(os.path.join(work, "countries.tsv")):
        iso = r["iso"].upper()
        country_name.setdefault(iso, COUNTRY_NAMES.get(iso, r["label"]))
    wd_states = {}
    for r in read_tsv(os.path.join(work, "states.tsv")):
        wd_states.setdefault(r["u"].rsplit("/", 1)[1], {}).setdefault(r["siso"].upper(), set()).add(r["slabel"])
    admin1 = Admin1(os.path.join(work, "admin1.geojson"))
    with open(os.path.join(work, "hipo.json"), encoding="utf-8") as f:
        hipo = json.load(f)
    hipo_by_host = {}
    for h in hipo:
        for d in h.get("domains", []):
            hipo_by_host.setdefault(d.lower(), h)
        for w in h.get("web_pages", []):
            hipo_by_host.setdefault(host(w), h)

    merged = {}
    for r in read_tsv(os.path.join(work, "institutions.tsv")):
        qid = r["u"].rsplit("/", 1)[1]
        iso = r["iso"].upper()
        if not r["label"] or iso not in country_name:
            continue
        m = merged.setdefault(qid, {"name": r["label"], "iso": iso, "coord": None, "site": None})
        if r.get("coord") and not m["coord"]:
            mt = re.match(r"POINT\(([-\d.eE]+) ([-\d.eE]+)\)", r["coord"], re.I)
            if mt:
                m["coord"] = (float(mt.group(1)), float(mt.group(2)))
        if r.get("site") and not m["site"]:
            m["site"] = r["site"]

    # State names per country as Wikidata spells them, so boundary-based guesses use the same names.
    known = {}
    for qid, m in merged.items():
        for st in wd_states.get(qid, {}).get(m["iso"], ()):
            known.setdefault(m["iso"], set()).add(st)

    def same_name(iso, guesses):
        """The Wikidata spelling of the first guess that is a real state of this country, else ""."""
        names = known.get(iso, set())
        if isinstance(guesses, str):
            guesses = admin1.postal.get((iso, guesses.strip().upper()), []) + [guesses] if guesses else []
        for guess in guesses:
            guess = guess.split(",")[-1].strip() if guess else ""
            if not guess:
                continue
            if guess in names:
                return guess
            g = norm(guess)
            for n in names:
                k = norm(n)
                if k == g or k.startswith(g + " ") or k.replace(" state", "").replace(" province", "") == g:
                    return n
        return ""

    out, used_hipo, seen = [], set(), set()
    for i, (qid, m) in enumerate(merged.items()):
        iso, cname = m["iso"], country_name[m["iso"]]
        key = (iso, norm(m["name"]))
        if key in seen:
            continue
        seen.add(key)
        h = hipo_by_host.get(host(m["site"])) if m["site"] else None
        if h is not None:
            used_hipo.add(id(h))
        geo = same_name(iso, admin1.state(iso, m["coord"][0], m["coord"][1]) if m["coord"] else [])
        candidates = wd_states.get(qid, {}).get(iso)
        if candidates:
            # Recorded in Wikidata; if it lists more than one, prefer the one the campus coordinates fall in.
            region = geo if geo in candidates else sorted(candidates)[0]
        else:
            region = geo
        if not region and h is not None:
            region = same_name(iso, h.get("state-province") or "")
        rec = {"name": m["name"], "country": cname, "iso2": iso, "region": region, "wikidata": qid}
        if m["coord"]:
            rec["lng"], rec["lat"] = round(m["coord"][0], 6), round(m["coord"][1], 6)
        if m["site"]:
            rec["website"] = m["site"]
        if h is not None:
            rec["domains"] = sorted({d.lower() for d in h.get("domains", [])})
        out.append(rec)
        if i % 20000 == 0:
            print("  placed %d..." % i, flush=True)

    # Universities in the domains list that Wikidata didn't give us.
    for h in hipo:
        if id(h) in used_hipo:
            continue
        iso = (h.get("alpha_two_code") or "").upper()
        cname = country_name.get(iso, h.get("country") or "")
        key = (iso, norm(h["name"]))
        if not cname or key in seen:
            continue
        seen.add(key)
        rec = {"name": h["name"], "country": cname, "iso2": iso, "region": same_name(iso, h.get("state-province") or ""),
               "domains": sorted({d.lower() for d in h.get("domains", [])})}
        if h.get("web_pages"):
            rec["website"] = h["web_pages"][0]
        out.append(rec)

    # Merge a short state name into a longer one it ends with ("Delhi" -> "National Capital Territory of Delhi")
    # when the longer one is the more common spelling in that country.
    counts = {}
    for r in out:
        if r["region"]:
            counts.setdefault(r["iso2"], {}).setdefault(r["region"], 0)
            counts[r["iso2"]][r["region"]] += 1
    alias = {}
    for iso, c in counts.items():
        for a in c:
            for b in c:
                na, nb = norm(a), norm(b)
                if a != b and nb.endswith(" " + na) and c[b] > c[a]:
                    alias[(iso, a)] = b
    for r in out:
        r["region"] = alias.get((r["iso2"], r["region"]), r["region"])

    out.sort(key=lambda r: (r["country"], r["region"], r["name"]))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    import hashlib
    digest = hashlib.sha1(json.dumps(out, sort_keys=True).encode()).hexdigest()[:10]
    payload = {"version": time.strftime("%Y-%m-%d") + "-" + digest,
               "sources": ["Wikidata (CC0)", "Hipo university-domains-list (MIT)", "Natural Earth admin-1 (public domain)"],
               "institutions": out}
    with gzip.open(OUT, "wt", encoding="utf-8") as f:
        json.dump(payload, f, ensure_ascii=False, separators=(",", ":"))
    with_region = sum(1 for r in out if r["region"])
    print("Wrote %d institutions in %d countries (%d with a state/region) to %s"
          % (len(out), len({r["iso2"] for r in out}), with_region, os.path.normpath(OUT)))


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    work = sys.argv[1]
    if "--offline" not in sys.argv:
        download(work)
    build(work)
