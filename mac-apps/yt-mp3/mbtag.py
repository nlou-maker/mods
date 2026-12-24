#!/usr/bin/python3
"""Fill in album details for an MP3 from MusicBrainz (open music database)
and Cover Art Archive.

  mbtag.py tag FILE.mp3             look up FILE's artist/title, write tags in place
  mbtag.py lookup ARTIST TITLE DIR  print what was found as JSON (cover saved in DIR)

Never fails loudly: if nothing confident is found, the file is left as it is.
"""
import http.client, json, os, re, shutil, subprocess, sys, tempfile, time, unicodedata
import urllib.parse, urllib.request, urllib.error

UA = "yt-mp3/1.0 (personal music tagging script)"
SKIP_TYPES = {"Compilation", "Live", "Remix", "DJ-mix", "Demo"}
TYPE_RANK = {"Album": 0, "EP": 1, "Single": 2}
_last = [0.0]


def get(url, binary=False, tries=25):
    for attempt in range(tries):
        wait = 1.1 - (time.time() - _last[0])  # MusicBrainz asks for <= 1 request/second
        if wait > 0:
            time.sleep(wait)
        _last[0] = time.time()
        req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=20) as r:
                data = r.read()
            return data if binary else json.loads(data)
        except urllib.error.HTTPError as e:
            if e.code not in (429, 502, 503, 504) or attempt == tries - 1:
                raise
        except (OSError, http.client.HTTPException, ValueError):
            if attempt == tries - 1:
                raise
        time.sleep(1.5)


def strip_feat(s):
    s = re.sub(r"\s*[(\[]\s*(feat|ft|featuring|with)\b.*?[)\]]", "", s, flags=re.I)
    s = re.sub(r"\s+(feat|ft|featuring)\.?\s.*$", "", s, flags=re.I)
    return s.strip()


def norm(s):
    s = unicodedata.normalize("NFKD", strip_feat(s)).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9$]+", "", s.lower())


def main_artist(a):
    return re.split(r"\s*(?:,|&|\bx\b|\band\b|\bfeat\.?|\bft\.?|\bwith\b)\s*", a, flags=re.I)[0].strip()


def q(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def lookup(artist, title, outdir):
    title_c, artist_c = strip_feat(title), main_artist(artist)
    if not title_c or not artist_c:
        return None
    query = "recording:%s AND artist:%s" % (q(title_c), q(artist_c))
    res = get("https://musicbrainz.org/ws/2/recording?fmt=json&limit=10&query=" + urllib.parse.quote(query))

    want = norm(artist_c)

    def credited(credit):  # is the song's main artist named in this credit?
        return any(want in (norm(c.get("name", "")), norm(c.get("artist", {}).get("name", ""))) for c in credit)

    best = None
    for rec in res.get("recordings", []):
        if int(rec.get("score", 0)) < 70 or norm(rec.get("title", "")) != norm(title_c):
            continue
        if not credited(rec.get("artist-credit", [])):
            continue
        for rel in rec.get("releases", []):
            if rel.get("status", "Official") != "Official":
                continue
            rg = rel.get("release-group", {})
            rank = TYPE_RANK.get(rg.get("primary-type"))
            # Only the artist's own albums/EPs/singles: no compilations, live or remix records.
            if rank is None or SKIP_TYPES & set(rg.get("secondary-types", [])):
                continue
            if not credited(rel.get("artist-credit") or rec.get("artist-credit", [])):
                continue
            fmt = ((rel.get("media") or [{}])[0].get("format") or "")
            fmt_rank = {"Digital Media": 0, "CD": 1}.get(fmt, 2)  # vinyl sides make odd disc/track numbers
            disc = int((rel.get("media") or [{}])[0].get("position") or 1)
            key = (rank, rel.get("date") or "9999", fmt_rank, disc, rel.get("track-count") or 999)
            if best is None or key < best[0]:
                best = (key, rec, rel)
    if not best:
        return None

    _, rec, rel = best
    rg = rel["release-group"]
    media = (rel.get("media") or [{}])[0]
    track = (media.get("track") or [{}])[0]
    rel_credit = rel.get("artist-credit") or rec.get("artist-credit", [])
    info = {
        "album": rel.get("title", ""),
        "album_artist": "".join(c.get("name", "") + c.get("joinphrase", "") for c in rel_credit).strip(),
        "year": (rel.get("date") or "")[:4],
        "track": str(track.get("number", "")),
        "track_count": str(media.get("track-count", "")),
        "disc": str(media.get("position", "")) if str(media.get("position", "1")) != "1" else "",
        "genre": "",
        "cover": "",
    }
    if info["album_artist"] == "Various Artists":
        info["album_artist"] = ""

    # Genre: from the album, else from the artist.
    try:
        genres = get("https://musicbrainz.org/ws/2/release-group/%s?fmt=json&inc=genres" % rg["id"]).get("genres", [])
        if not genres and rec.get("artist-credit"):
            aid = rec["artist-credit"][0]["artist"]["id"]
            genres = get("https://musicbrainz.org/ws/2/artist/%s?fmt=json&inc=genres" % aid).get("genres", [])
        if genres:
            g = max(genres, key=lambda g: g.get("count", 0))["name"]
            info["genre"] = " ".join(w if w.isupper() else w.capitalize() for w in g.split())
    except Exception:
        pass

    # Official cover: this release, else any release of the album.
    for url in ["https://coverartarchive.org/%s/%s/front-%d" % (kind, mbid, size)
                for kind, mbid in (("release", rel["id"]), ("release-group", rg["id"]))
                for size in (1200, 500)]:
        try:
            img = get(url, binary=True)
            if img[:3] == b"\xff\xd8\xff":
                path = os.path.join(outdir, "cover.jpg")
                with open(path, "wb") as f:
                    f.write(img)
                info["cover"] = path
                break
        except Exception:
            continue
    return info


def tool(name):
    return shutil.which(name) or "/opt/homebrew/bin/" + name


def tag(path):
    probe = subprocess.run([tool("ffprobe"), "-v", "quiet", "-of", "json", "-show_entries",
                            "format_tags=artist,title", path], capture_output=True, text=True)
    tags = {k.lower(): v for k, v in json.loads(probe.stdout or "{}").get("format", {}).get("tags", {}).items()}
    artist, title = tags.get("artist", ""), tags.get("title", "")
    if not artist or not title:
        return
    work = tempfile.mkdtemp(prefix="mbtag")
    try:
        info = lookup(artist, title, work)
        if not info:
            return
        cmd = [tool("ffmpeg"), "-y", "-v", "error", "-i", path]
        if info["cover"]:
            cmd += ["-i", info["cover"], "-map", "0:a", "-map", "1:v"]
        else:
            cmd += ["-map", "0"]
        cmd += ["-c", "copy", "-id3v2_version", "3", "-map_metadata", "0"]
        meta = {"album": info["album"], "album_artist": info["album_artist"], "date": info["year"],
                "genre": info["genre"], "disc": info["disc"],
                "track": info["track"] + ("/" + info["track_count"] if info["track_count"] else "")
                if info["track"] else ""}
        for k, v in meta.items():
            if v:
                cmd += ["-metadata", "%s=%s" % (k, v)]
        if info["cover"]:
            cmd += ["-metadata:s:v", "title=Album cover", "-metadata:s:v", "comment=Cover (front)",
                    "-disposition:v", "attached_pic"]
        out = os.path.join(work, "out.mp3")
        subprocess.run(cmd + [out], check=True)
        shutil.move(out, path)
        print(info["album"])
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    try:
        if sys.argv[1] == "tag":
            tag(sys.argv[2])
        elif sys.argv[1] == "lookup":
            print(json.dumps(lookup(sys.argv[2], sys.argv[3], sys.argv[4]) or {}))
    except Exception as e:
        print("mbtag: %s" % e, file=sys.stderr)
    sys.exit(0)
