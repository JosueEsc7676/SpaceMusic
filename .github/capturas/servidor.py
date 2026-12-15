# Servidor de mentira para las capturas: música sintética, sin datos de nadie.
import json, base64, os, re, struct, subprocess, wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import numpy as np
SR = 44100
C = {1: ("Canción de prueba uno", "Artista A", 104, "3A", 64), 2: ("Otra canción con un título bastante largo", "Artista B", 108, "4A", 64),
     5: ("Con voz", "Artista F", 104, "3A", 40), 6: ("Solo voz", "Artista F", 104, "3A", 40),
     3: ("Tercera", "Artista C, Artista D", 140, "8B", 64), 4: ("Cuarta prueba", "Artista E", 138, "9B", 64)}
def audio(i):
    _, _, bpm, _, dur = C[i]; n = int(dur * SR); t = np.arange(n) / SR; T = 60 / bpm; rng = np.random.default_rng(i)
    ph = t % T; b = (t / T).astype(int)
    kick = np.sin(2 * np.pi * (45 * ph + 12 * (1 - np.exp(-ph * 25)))) * np.exp(-ph * 9) * (b >= 16)
    h = t % (T / 2); hat = rng.standard_normal(n) * np.exp(-h * 60) * 0.35 * (b >= 8)
    nota = 55 * 2 ** (np.array([0, 3, 5, 7])[(b // 4) % 4] / 12)
    pad = sum(np.sin(2 * np.pi * nota * k * t) for k in (4, 5, 6)) * 0.12 * (0.6 + 0.4 * np.sin(2 * np.pi * t / T / 4))
    cl = ((b % 4 == 1) | (b % 4 == 3)) * rng.standard_normal(n) * np.exp(-ph * 22) * 0.5 * (b >= 16)
    x = kick * 0.7 + hat * 0.5 + pad + cl * 0.5
    return x / np.abs(x).max() * 0.8
def onda(x):
    h = SR // 50; m = len(x) // h; w = x[:m * h].reshape(m, h); F = np.abs(np.fft.rfft(w * np.hanning(h), axis=1)); f = np.fft.rfftfreq(h, 1 / SR)
    B = np.stack([np.sqrt((F[:, s] ** 2).sum(1)) for s in (f < 180, (f >= 180) & (f < 2500), f >= 2500)], 1)
    return (np.clip(B / B.max(), 0, 1) * 255).astype("uint8").tobytes()
D = {}
for i, (nom, art, bpm, cam, dur) in C.items():
    x = audio(i)
    if i in (5, 6):
        subprocess.run(["say", "-o", "/tmp/voz.wav", "--data-format=LEI16@44100", "esta es una prueba de voz para separar la música de la persona que habla, " * 8], check=True)
        with wave.open("/tmp/voz.wav") as w: v = np.frombuffer(w.readframes(w.getnframes()), "<i2") / 32768
        v = np.pad(v, (0, len(x)))[:len(x)]; v = v / np.abs(v).max() * 0.5
        x = v if i == 6 else x * 0.35 + v
    wv = f"/tmp/c{i}.wav"; m4 = f"/tmp/c{i}.m4a"
    with wave.open(wv, "wb") as w: w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes(np.repeat((x * 32000).astype("<i2"), 2).tobytes())
    subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", wv, m4], check=True)
    T = 60 / bpm; barra = 4 * T
    D[i] = dict(audio=open(m4, "rb").read(), onda=onda(x), an=dict(valido=True, duracion=dur, bpm=bpm, periodo=T, entrada=4 * barra, salida=barra * int(dur * 0.6 / barra),
        camelot=cam, introCompases=4, largoSalida=8, compases=[round(k * barra, 4) for k in range(int(dur / barra))], graves=[0.6] * int(dur / barra), onda=[abs(float(v)) for v in x[::SR // 4]]))
S = [dict(cancion=1, nombre="Batería · Uno", inicio=16 * 60 / 104, beats=4, bpm=104, en=4, veces=2), dict(cancion=2, nombre="Melodía · Otra", inicio=20 * 60 / 108, beats=4, bpm=108, en=16, tono=3, eco=True),
     dict(cancion=3, nombre="Golpe · Tercera", inicio=16 * 60 / 140, beats=2, bpm=140, en=28, cortes=4), dict(cancion=1, nombre="Final · Uno", inicio=32 * 60 / 104, beats=4, bpm=104, en=20, reves=True)]
TR = {"1-2": {"estilo": "personalizada", "compases": 8, "volumen": "puente", "samples": S}, "2-3": {"estilo": "personalizada", "compases": 8, "volumen": "cruzado", "ecualizador": "graves", "filtro": "ninguno", "efecto": "eco", "bucle": 4}, "3-4": {"estilo": "fundido", "compases": 8}}
def png(i):
    import zlib
    n = 300; y, z = np.mgrid[0:n, 0:n]; c = [(230, 60, 90), (40, 120, 240), (250, 180, 40), (60, 200, 120), (9, 9, 9), (9, 9, 9)][i - 1]
    f = (0.5 + 0.5 * np.sin((z + y * (1 if i % 2 else -1)) / 22))[..., None]; a = (np.array(c) * (0.45 + 0.55 * f)).astype("uint8")
    d = b"".join(b"\0" + r.tobytes() for r in a); k = lambda t, b: struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b))
    return b"\x89PNG\r\n\x1a\n" + k(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, 2, 0, 0, 0)) + k(b"IDAT", zlib.compress(d)) + k(b"IEND", b"")
P = {i: png(i) for i in C}
def cancion(i): return dict(id=i, portadaUrl=f"/portada/{i}.png", nombre=C[i][0], artista=C[i][1], album="Pruebas", genero="Prueba", duracionSegundos=C[i][4], reproducciones=0, letraSincronizada=True, tieneLetra=True)
class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(s, *a): pass
    def fin(s, cod, tipo, b, extra={}):
        s.send_response(cod); s.send_header("Content-Type", tipo); s.send_header("Content-Length", str(len(b)))
        for k, v in extra.items(): s.send_header(k, v)
        s.end_headers()
        if s.command != "HEAD": s.wfile.write(b)
    def j(s, o): s.fin(200, "application/json", json.dumps(o).encode())
    def do_GET(s):
        p = s.path.split("?")[0]; m = re.match(r"/api/canciones/(\d+)/(audio|onda)", p)
        if p == "/api/playlists/1": return s.j(dict(id=1, nombre="Playlist de prueba", publica=False, propia=True, portadas=[], cancionesCount=4, duracionTotal=256, canciones=[cancion(i) for i in (1, 2, 3, 4)]))
        if p.startswith("/portada/"): return s.fin(200, "image/png", P[int(p[9])])
        if p == "/api/playlists/1/mezcla": return s.j(dict(transiciones=TR, activo=True, editable=True))
        if p == "/api/mezcla/lote": return s.j(dict(analisis={str(i): D[i]["an"] for i in D}))
        if p.startswith("/api/radio"): return s.j([])
        if m and m[2] == "onda": return s.j(dict(porSegundo=50, datos=base64.b64encode(D[int(m[1])]["onda"]).decode()))
        if m:
            b = D[int(m[1])]["audio"]; r = re.match(r"bytes=(\d+)-(\d*)", s.headers.get("Range", ""))
            if r:
                a = int(r[1]); z = min(int(r[2] or len(b) - 1), len(b) - 1)
                return s.fin(206, "audio/mp4", b[a:z + 1], {"Content-Range": f"bytes {a}-{z}/{len(b)}", "Accept-Ranges": "bytes"})
            return s.fin(200, "audio/mp4", b, {"Accept-Ranges": "bytes"})
        s.fin(404, "application/json", b"{}")
    do_HEAD = do_GET
    def cuerpo(s):
        b = s.rfile.read(int(s.headers.get("Content-Length", 0)))
        if "mezcla" in s.path: print("PUT", s.path, b.decode(), flush=True)
        s.j({})
    do_PUT = do_POST = do_DELETE = cuerpo
print("listo", flush=True)
ThreadingHTTPServer(("127.0.0.1", 8099), H).serve_forever()
