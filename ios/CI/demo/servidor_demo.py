"""Servidor de demostración: responde como SpaceMusic con música y chats inventados.
Solo sirve para sacar capturas de las pantallas (web e iPhone) sin tocar el servidor real ni datos de nadie.
Uso: python3 servidor_demo.py [puerto] [carpeta con los archivos de la web]"""
import base64, io, json, math, mimetypes, os, random, sys, time, wave
from datetime import datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlparse, parse_qs
from PIL import Image, ImageDraw, ImageFilter

PUERTO = int(sys.argv[1]) if len(sys.argv) > 1 else 8099
WEB = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else None
PALETAS = [("#ff5f6d", "#ffc371"), ("#2193b0", "#6dd5ed"), ("#41295a", "#c31432"), ("#0f2027", "#2c7744"), ("#fc4a1a", "#f7b733"), ("#654ea3", "#eaafc8"),
           ("#1d2b64", "#f8cdda"), ("#0b486b", "#f56217"), ("#232526", "#a8a8b3"), ("#de6262", "#ffb88c"), ("#06beb6", "#48b1bf"), ("#3a1c71", "#ffaf7b"),
           ("#e9e4f0", "#8e9eab"), ("#283c86", "#45a247"), ("#c94b4b", "#4b134f"), ("#ffe259", "#ffa751")]
_portadas = {}


def rgb(h): return tuple(int(h[i:i + 2], 16) for i in (1, 3, 5))


def portada(n):
    if n in _portadas: return _portadas[n]
    r = random.Random(n * 7919 + 3); a, b = map(rgb, PALETAS[n % len(PALETAS)]); L = 640
    fila = Image.new("RGB", (1, L))
    for y in range(L): fila.putpixel((0, y), tuple(int(a[i] + (b[i] - a[i]) * y / L) for i in range(3)))
    im = fila.resize((L, L)).rotate(r.choice([0, 90, 180])); capa = Image.new("RGBA", (L, L), (0, 0, 0, 0)); d = ImageDraw.Draw(capa)
    t = n % 6
    if t == 0:
        d.ellipse((150, 150, 490, 490), fill=(255, 255, 255, 215)); d.rectangle((0, 400, L, L), fill=(*a, 235))
    elif t == 1:
        for i in range(9): d.arc((40 + i * 32, 40 + i * 32, 600 - i * 32, 600 - i * 32), i * 35, 220 + i * 35, fill=(255, 255, 255, 200), width=9)
    elif t == 2:
        for i in range(7): d.polygon([(i * 110 - 60, L), (i * 110 + 60, 220 + r.randint(-120, 160)), (i * 110 + 200, L)], fill=(10, 10, 25, 90 + i * 14))
        d.ellipse((400, 70, 520, 190), fill=(255, 240, 210, 235))
    elif t == 3:
        for i in range(16): d.rectangle((i * 40, 320 - r.randint(30, 230), i * 40 + 22, 320 + r.randint(30, 230)), fill=(255, 255, 255, 190))
    elif t == 4:
        for _ in range(26):
            x, y, s = r.randint(0, L), r.randint(0, L), r.randint(20, 110); d.ellipse((x - s, y - s, x + s, y + s), fill=(*r.choice([a, b, (255, 255, 255)]), 85))
    else:
        d.rectangle((90, 90, 550, 550), outline=(255, 255, 255, 230), width=10); d.line((90, 550, 550, 90), fill=(255, 255, 255, 230), width=10)
    im = Image.alpha_composite(im.convert("RGBA"), capa).convert("RGB"); f = io.BytesIO(); im.save(f, "JPEG", quality=86)
    _portadas[n] = f.getvalue(); return _portadas[n]


def P(n): return f"/api/portada/demo/{n}.jpg"


TITULOS = ["Luz de medianoche", "Carretera al mar", "Tu nombre en neón", "Domingo lento", "Café con lluvia", "Kilómetro cero", "Bailar sin prisa", "Papel y fuego",
           "La última función", "Verano prestado", "Satélites", "Casa vacía", "Olas de cristal", "Mapa del tesoro", "Tormenta eléctrica", "Cuando vuelvas",
           "Jardín secreto", "Trenes nocturnos", "Azul profundo", "Mil ventanas", "Fuera de foco", "Desvelo", "Polvo de estrellas", "Marea alta", "Volver a empezar",
           "Sin señal", "Sala de espera", "Norte", "Canción para Lía", "Fin de semana", "Corazón de cinta", "Azotea", "Primera nevada", "Radio pirata", "Humo blanco", "Isla", "Pulso",
           "Tierra roja", "Manual de vuelo", "Ruido rosa"]
ARTISTAS = ["Marea Norte", "Los Faroles", "Vera Luna", "Costa Eléctrica", "Dúo Papel", "Nico Arce", "Las Orillas", "Sol Mayor"]
ALBUMES = ["Mapa de noches", "Cinta uno", "Agua dulce", "Edificios", "Lo que queda", "Postales", "Hora azul", "Pequeños incendios"]
GENEROS = ["Pop", "Rock", "Electrónica", "Indie", "Reguetón", "Jazz", "Bachata", "Lo-fi"]
CANCIONES = [dict(id=i + 1, nombre=t, artista=ARTISTAS[i % 8], album=ALBUMES[i % 8], genero=GENEROS[i % 8], duracionSegundos=150 + (i * 37) % 130, reproducciones=(97 * (i + 3)) % 900,
                  portadaUrl=P(i), formato="mp3", anio=2015 + i % 11, letraSincronizada=i % 2 == 0, tieneLetra=True) for i, t in enumerate(TITULOS)]
AL = [dict(nombre=n, artista=ARTISTAS[i], anio=2018 + i, totalCanciones=9 + i, duracionTotal=2400, portadaUrl=P(40 + i)) for i, n in enumerate(ALBUMES)]
AR = [dict(nombre=n, totalCanciones=20 + i, totalAlbumes=3, totalReproducciones=5000 - i * 300, portadaUrl=P(50 + i)) for i, n in enumerate(ARTISTAS)]
MIX = [dict(id=f"m{i}", titulo=t, subtitulo=s, total=50, portadas=[P(i * 4 + k) for k in range(4)], artistas=ARTISTAS[i:i + 3]) for i, (t, s) in enumerate(
    [("Mix diario", "Marea Norte, Vera Luna y más"), ("Para concentrarte", "Tranquilo y sin sorpresas"), ("Energía", "Para mover el día"), ("Noche", "Luces bajas"), ("Viaje", "Kilómetros de música")])]
PL = [dict(id=i + 1, nombre=n, descripcion="Lista de demostración", portadas=[P(20 + i * 3 + k) for k in range(4)], cancionesCount=24 + i, duracionTotal=5400, publica=True, propia=i < 4,
           autor="Lucía" if i >= 4 else "Demo", autorUsername="lucia" if i >= 4 else "demo") for i, n in enumerate(["Favoritas del año", "Para correr", "Lluvia", "Cena con amigos", "Descubrimientos", "Clásicos", "Playa"])]
GENTE = [dict(id=10 + i, username=u, nombre=n, fotoPerfil=P(60 + i), yoSigo=True, meSigue=True, amigos=True) for i, (u, n) in enumerate(
    [("lucia", "Lucía Prado"), ("mateo", "Mateo Ríos"), ("vale", "Valeria Soto"), ("dani", "Daniel Cruz"), ("sofi", "Sofía Marín"), ("leo", "Leo Paz")])]
AHORA = datetime.now()
def hace(m): return (AHORA - timedelta(minutes=m)).isoformat(timespec="seconds")
ACT = [dict(ahora=i < 3, cancion=CANCIONES[5 + i * 3], hace=hace(i * 40), usuario=u) for i, u in enumerate(GENTE)]
USUARIO = dict(id=1, username="demo", nombreDisplay="Alex Demo", rol="USER", fotoPerfil=P(70), emailVerificado=True, activo=True)
_n = [100]
def msj(mio, texto, m, **k):
    _n[0] += 1
    return dict(id=_n[0], mio=mio, texto=texto, fecha=hace(m), leido=True, borrado=False, reacciones=[], **k) if "reacciones" not in k else dict(dict(id=_n[0], mio=mio, texto=texto, fecha=hace(m), leido=True, borrado=False), **k)
CHAT = [msj(False, "¿Viste que salió el disco nuevo?", 1700), msj(True, "Sí, lo escuché anoche completo", 1696), msj(True, "La tercera es buenísima", 1695, reacciones=[dict(emoji="🔥", mia=False)]),
        msj(False, "Esta me recordó al viaje", 95, cancion=CANCIONES[1]), msj(False, "Ponla con volumen", 94), msj(True, "Uff, qué recuerdos", 60, reacciones=[dict(emoji="❤️", mia=False), dict(emoji="😍", mia=True)]),
        msj(True, "¿Armamos una lista para el sábado?", 58), msj(False, "¡Va! Yo pongo las de bailar", 22, respuesta=dict(id=107, mio=True, texto="¿Armamos una lista para el sábado?")),
        msj(False, "Te mando la primera", 21), msj(True, "🎵", 4, cancion=CANCIONES[6])]
CONV = [dict(usuario=GENTE[0], ultimo=CHAT[-1], noLeidos=0, puedeEscribir=True), dict(usuario=GENTE[1], ultimo=msj(False, "¿Salimos el viernes o qué?", 12), noLeidos=3, puedeEscribir=True),
        dict(usuario=GENTE[3], ultimo=msj(False, "Jajaja no puede ser", 190), noLeidos=1, puedeEscribir=True), dict(usuario=GENTE[2], ultimo=msj(True, "Mañana te paso la lista", 600), noLeidos=0, puedeEscribir=True),
        dict(usuario=GENTE[4], ultimo=msj(False, "🎤 Mensaje de voz", 1500, tipo="AUDIO", duracion=14), noLeidos=0, puedeEscribir=True), dict(usuario=GENTE[5], ultimo=msj(True, "Gracias por la recomendación", 4300), noLeidos=0, puedeEscribir=True)]
INICIO = dict(totalCanciones=1284, recientes=CANCIONES[:14], mixes=MIX, tusFavoritas=CANCIONES[14:22], tendencias=CANCIONES[22:32], top=CANCIONES[5:15], recienAgregadas=CANCIONES[30:40], albumesRecientes=AL, artistas=AR,
              generos=[dict(nombre=g, totalCanciones=40 + i * 9, portadaUrl=P(8 + i)) for i, g in enumerate(GENEROS)], playlistsPublicas=PL[4:], olvidadas=CANCIONES[34:37],
              porqueTeGusta=[dict(semilla=CANCIONES[0], cancion=CANCIONES[33]), dict(semilla=CANCIONES[2], cancion=CANCIONES[38])], djVisible=True)
RESUMEN = dict(suficiente=True, anio=2026, minutos=18420, canciones=CANCIONES[:5], topArtistas=[dict(nombre=a["nombre"], portadaUrl=a["portadaUrl"], minutos=900) for a in AR[:5]], topCanciones=[dict(cancion=c, veces=40) for c in CANCIONES[:5]], aura=dict(nombre="Azul con lila", colores=["#4f7cff", "#c07cff"]))


def audio():
    f = io.BytesIO(); w = wave.open(f, "wb"); w.setnchannels(1); w.setsampwidth(1); w.setframerate(8000); w.writeframes(b"\x80" * 8000 * 200); w.close(); return f.getvalue()
AUDIO = audio()


def responder(ruta, q):
    p = ruta.split("/")[2:]
    fijas = {"/api/inicio": INICIO, "/api/amigos/actividad": ACT, "/api/mensajes": CONV, "/api/mensajes/amigos": GENTE, "/api/usuario/favoritos": CANCIONES[:18], "/api/usuario/favoritos/ids": [c["id"] for c in CANCIONES[:18]],
             "/api/playlists": PL[:4], "/api/playlists/mias": PL[:4], "/api/albumes": AL, "/api/artistas": AR, "/api/generos": INICIO["generos"], "/api/usuario/perfil": USUARIO, "/api/usuario/yo": USUARIO, "/api/auth/estado": dict(ok=True), "/api/resumen": RESUMEN,
             "/api/mixes": MIX, "/api/albumes/guardados": AL[:5], "/api/playlists/guardadas": [], "/api/usuario/guardados": [], "/api/usuario/recientes": CANCIONES[:14], "/api/juntos": [], "/api/usuario/fragmentos": [], "/api/albumes/detalle": dict(AL[1], canciones=CANCIONES[:9]),
             "/api/notificaciones/resumen": dict(mensajes=4, notificaciones=1), "/api/dj/visible": dict(visible=True), "/api/artistas/detalle": dict(AR[2], populares=CANCIONES[:6], albumes=AL[:4], canciones=CANCIONES[:12], relacionados=AR[1:5]),
              "/api/canciones": CANCIONES, "/api/externo/estado": dict(disponible=False), "/api/notificaciones": [], "/api/mensajes/resumen": dict(mensajes=4, notificaciones=1), "/api/historial": CANCIONES[:14],
             "/api/auth/refresh": dict(token=token(), usuario=USUARIO), "/api/shuffle/diario": CANCIONES, "/api/shuffle/cola": CANCIONES,
             "/api/buscar": dict(canciones=CANCIONES[:8], artistas=AR[:4], albumes=AL[:4], playlists=PL[:3], personas=GENTE[:2])}
    if ruta in fijas: return fijas[ruta]
    if p[0] == "mensajes" and len(p) == 2:
        u = next((g for g in GENTE if g["username"] == p[1]), GENTE[0]); return dict(usuario=u, mensajes=CHAT, puedeEscribir=True, hayMas=False, bloqueado=False)
    if p[0] == "mensajes" and p[-1] == "reaccion": return dict(CHAT[0], reacciones=[dict(emoji="🔥", mia=True)])
    if p[0] == "mixes": return CANCIONES[:20]
    if p[0] == "playlists" and len(p) == 2 and p[1].isdigit(): return dict(PL[int(p[1]) - 1], canciones=CANCIONES[:16])
    if p[0] in ("albumes", "album") and len(p) == 2: return dict(AL[0], canciones=CANCIONES[:9])
    if p[0] in ("artistas", "artista") and len(p) == 2: return dict(AR[0], populares=CANCIONES[:6], albumes=AL[:4], canciones=CANCIONES[:12], relacionados=AR[1:5])
    if p[0] == "perfiles": return dict(usuario=USUARIO, **USUARIO, nombre="Alex Demo", seguidores=12, siguiendo=9, playlists=PL[:4], topArtistas=AR[:4])
    if p[-1] == "letra": return dict(sincronizada=True, letra="\n".join(f"[00:{i * 6:02d}.00]Una línea de ejemplo número {i + 1}" for i in range(10)))
    return None


def token():
    b = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip("=")
    return b(dict(alg="none")) + "." + b(dict(sub="demo", iat=int(time.time()), exp=int(time.time()) + 864000)) + ".demo"


class M(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def mandar(self, cuerpo, tipo, codigo=200, extra=None):
        self.send_response(codigo); self.send_header("Content-Type", tipo); self.send_header("Content-Length", str(len(cuerpo))); self.send_header("Cache-Control", "no-store")
        for k, v in (extra or {}).items(): self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD": self.wfile.write(cuerpo)
    def do_GET(self):
        u = urlparse(self.path); ruta = unquote(u.path)
        if ruta.startswith("/api/portada/demo/"): return self.mandar(portada(int(ruta.split("/")[-1].split(".")[0])), "image/jpeg")
        if ruta.endswith("/audio"):
            r = self.headers.get("Range"); a, b = 0, len(AUDIO) - 1
            if r:
                x, y = r.split("=")[1].split("-"); a = int(x or 0); b = min(int(y or b), b)
                return self.mandar(AUDIO[a:b + 1], "audio/wav", 206, {"Content-Range": f"bytes {a}-{b}/{len(AUDIO)}", "Accept-Ranges": "bytes"})
            return self.mandar(AUDIO, "audio/wav", 200, {"Accept-Ranges": "bytes"})
        if ruta == "/demo/token": return self.mandar(json.dumps(dict(token=token(), usuario=USUARIO)).encode(), "application/json")
        if ruta.startswith("/api/"):
            x = responder(ruta, parse_qs(u.query))
            if x is None: print("SIN DATOS", self.command, ruta, flush=True); return self.mandar(b'{"error":"Sin datos de ejemplo"}', "application/json", 404)
            return self.mandar(json.dumps(x, ensure_ascii=False).encode(), "application/json; charset=utf-8")
        if WEB:
            f = os.path.normpath(os.path.join(WEB, ruta.lstrip("/") or "index.html"))
            if f.startswith(WEB) and os.path.isfile(f):
                t = "text/javascript" if f.endswith(".js") else mimetypes.guess_type(f)[0] or "application/octet-stream"
                return self.mandar(open(f, "rb").read(), t + ("; charset=utf-8" if t.startswith("text") else ""))
        self.mandar(b"no", "text/plain", 404)
    do_HEAD = do_GET
    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0); self.rfile.read(n); ruta = unquote(urlparse(self.path).path)
        x = responder(ruta, {}) if ruta.endswith(("reaccion", "refresh")) else {}
        self.mandar(json.dumps(x if x is not None else {}).encode(), "application/json")
    do_PUT = do_DELETE = do_POST


print("Demostración en", PUERTO, flush=True)
ThreadingHTTPServer(("127.0.0.1", PUERTO), M).serve_forever()
