# Demo-playlist + nagebootste provider-API voor de screenshot-workflow (draait alleen op GitHub).
import http.server, json, time, base64, urllib.parse, datetime

B = "http://127.0.0.1:8000"
FILMS = ["Midnight Harbor", "The Last Signal", "Crimson Valley", "Northern Lights", "Echoes of Tomorrow", "Silent Orbit",
         "Paper Kingdoms", "The Glass Garden", "Wild Coast", "Iron Meridian", "Hollow Creek", "Starfall", "Velvet Storm",
         "Blue Summit", "The Quiet Hours", "Lost Frequencies", "Golden Hour", "Desert Bloom", "Night Train", "After the Rain"]
SERIES = ["De Brug", "Kustwacht", "Stad van Licht", "Het Archief", "Grensgebied", "Wintervlucht"]
CHANNELS = ["NPO 1", "NPO 2", "NPO 3", "RTL 4", "RTL 5", "SBS 6", "Veronica", "Net5", "Ziggo Sport", "ESPN 1", "Discovery", "National Geographic"]

def m3u():
    L = ["#EXTM3U"]
    for i, c in enumerate(CHANNELS):
        L.append(f'#EXTINF:-1 tvg-logo="https://picsum.photos/seed/ch{i}/200/120" group-title="NL | Algemeen",{c} HD')
        L.append(f"{B}/live/demo/demo/{100+i}.ts")
    for i, f in enumerate(FILMS):
        g = "Films | Actie" if i % 2 else "Films | Drama"
        L.append(f'#EXTINF:-1 tvg-logo="https://picsum.photos/seed/film{i}/400/600" group-title="{g}",{f} ({2026 - i % 3})')
        L.append(f"{B}/movie/demo/demo/{1000+i}.mkv")
    for i, s in enumerate(SERIES):
        for se in (1, 2):
            for ep in range(1, 5):
                L.append(f'#EXTINF:-1 tvg-logo="https://picsum.photos/seed/serie{i}/400/600" group-title="Series | NL",{s} S0{se}E0{ep}')
                L.append(f"{B}/series/demo/demo/{2000+i*100+se*10+ep}.mp4")
    return "\n".join(L) + "\n"

class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, body, ctype):
        b = body.encode() if isinstance(body, str) else body
        self.send_response(200); self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        u = urllib.parse.urlparse(self.path); q = urllib.parse.parse_qs(u.query)
        if u.path == "/demo.m3u":
            return self.send(m3u(), "audio/x-mpegurl")
        if u.path == "/player_api.php":
            now = int(time.time()); action = q.get("action", [""])[0]
            sid = int(q.get("stream_id", ["100"])[0])
            names = ["Journaal", "Het Weer", "Talkshow", "Voetbal Live", "Documentaire", "Film: Night Train", "Quiz", "Nieuws en Sport"]
            if action in ("get_short_epg", "get_simple_data_table"):
                base = now - now % 1800 - (14 * 1800 if action == "get_simple_data_table" else 0)
                n = 30 if action == "get_simple_data_table" else 3
                L = []
                for k in range(n):
                    st = base + k * 1800
                    t = names[(k + sid) % len(names)]
                    L.append({"title": base64.b64encode(t.encode()).decode(),
                              "description": base64.b64encode(f"{t} met het laatste nieuws en mooie beelden.".encode()).decode(),
                              "start": datetime.datetime.fromtimestamp(st).strftime("%Y-%m-%d %H:%M:%S"),
                              "start_timestamp": str(st), "stop_timestamp": str(st + 1800),
                              "has_archive": 1 if st + 1800 < now else 0})
                return self.send(json.dumps({"epg_listings": L}), "application/json")
            return self.send(json.dumps({"user_info": {"status": "Active", "exp_date": str(now + 86400 * 52),
                                                       "max_connections": "2", "active_cons": "0", "is_trial": "0"}}), "application/json")
        self.send_response(404); self.end_headers()

http.server.ThreadingHTTPServer(("127.0.0.1", 8000), H).serve_forever()
