"""Abre la app en el simulador una vez por pantalla y guarda la captura.
Uso: python3 capturas.py SpaceMusic.app carpeta_de_salida [parte partes]"""
import json, os, subprocess, sys, time, urllib.request
from PIL import Image, ImageChops

APP, SALIDA = sys.argv[1], sys.argv[2]
SERVIDOR = "http://127.0.0.1:8099"
PAQUETE = "com.bpm.spacemusic.ios"
DISENOS = ["clasico", "minimal", "cristal", "panel", "editorial", "retro", "neon", "brutal", "claro"]
os.makedirs(SALIDA, exist_ok=True)


def correr(*a, **k): return subprocess.run(["xcrun", "simctl", *a], check=k.pop("check", True), capture_output=True, text=True, **k).stdout


# (nombre, diseño, modo, ruta, cuánto baja)
TOMAS = []
for d in DISENOS:
    TOMAS += [(f"inicio-{d}-1", d, "", "", 0), (f"inicio-{d}-2", d, "", "", 720), (f"inicio-{d}-3", d, "", "", 1500)]
for d in ["clasico", "minimal", "cristal", "panel", "editorial"]: TOMAS.append((f"modoclaro-inicio-{d}", d, "claro", "", 0))
for modo in ["oscuro", "claro"]:
    for ruta in ["biblioteca", "buscar", "mensajes", "mensajes/lucia", "perfil", "personalizar", "reproductor", "favoritos", "playlist/1", "album/Cinta uno", "artista/Vera Luna", "estadisticas", "notificaciones"]:
        TOMAS.append((f"modo{modo}-{ruta.replace('/', '-').replace(' ', '_')}", "clasico", modo, ruta, 0))
for d in ["minimal", "retro", "neon", "brutal"]:
    for ruta in ["biblioteca", "reproductor", "mensajes/lucia"]: TOMAS.append((f"{d}-{ruta.replace('/', '-')}", d, "", ruta, 0))

if len(sys.argv) > 4: TOMAS = TOMAS[int(sys.argv[3])::int(sys.argv[4])]

lista = json.loads(correr("list", "devices", "available", "-j"))["devices"]
moviles = [x for k, v in lista.items() if "iOS" in k for x in v if x["name"].startswith("iPhone")]
movil = next((x for n in ("iPhone 17 Pro", "iPhone 17", "iPhone 16 Pro", "iPhone 16") for x in moviles if x["name"] == n), moviles[-1])
print("Simulador:", movil["name"])
correr("boot", movil["udid"], check=False)
correr("bootstatus", movil["udid"], "-b")
U = movil["udid"]
correr("status_bar", U, "override", "--time", "9:41", "--batteryState", "charged", "--batteryLevel", "100", check=False)
correr("install", U, APP)
sesion = json.load(urllib.request.urlopen(SERVIDOR + "/demo/token"))
cancion = json.load(urllib.request.urlopen(SERVIDOR + "/api/canciones"))
cancion = json.dumps((cancion if isinstance(cancion, list) else cancion["contenido"])[2])
datos = correr("get_app_container", U, PAQUETE, "data").strip()
listo = os.path.join(datos, "tmp", "listo")


def foto():
    png = os.path.join(SALIDA, "ahora.png")
    correr("io", U, "screenshot", png, timeout=60)
    im = Image.open(png).convert("RGB"); im.thumbnail((620, 1400)); os.remove(png)
    return im


def quieta(a, b):
    """Casi iguales: ya terminó de dibujar (lo que gira o late cambia poco)."""
    h = ImageChops.difference(a.convert("L"), b.convert("L")).histogram()
    return sum(h[24:]) < a.width * a.height * 0.004


def esperar(limite):
    t = time.time()
    while not os.path.exists(listo) and time.time() - t < limite: time.sleep(0.5)
    if not os.path.exists(listo): print("::warning::la app no avisó a tiempo")
    time.sleep(3)
    antes = foto()
    for _ in range(6):
        time.sleep(1.5); ahora = foto()
        if quieta(antes, ahora): break
        antes = ahora
    return ahora


fallos = 0
for i, (nombre, diseno, modo, ruta, baja) in enumerate(TOMAS):
    env = dict(os.environ, SIMCTL_CHILD_SM_SERVIDOR=SERVIDOR, SIMCTL_CHILD_SM_TOKEN=sesion["token"], SIMCTL_CHILD_SM_USUARIO=json.dumps(sesion["usuario"]),
               SIMCTL_CHILD_SM_DISENO=diseno, SIMCTL_CHILD_SM_MODO=modo, SIMCTL_CHILD_SM_RUTA=ruta, SIMCTL_CHILD_SM_DESPLAZAR=str(baja), SIMCTL_CHILD_SM_CANCION=cancion)
    try:
        if os.path.exists(listo): os.remove(listo)
        correr("launch", "--terminate-running-process", U, PAQUETE, "-AppleLanguages", "(es)", "-AppleLocale", "es_MX", env=env, timeout=120)
        esperar(120 if i == 0 else 60).save(os.path.join(SALIDA, nombre + ".jpg"), quality=86)
    except subprocess.SubprocessError as e:
        fallos += 1; print(f"::warning::{nombre}: {e} {getattr(e, 'stderr', '')}")
print(f"{len(TOMAS) - fallos} de {len(TOMAS)} capturas")
sys.exit(1 if fallos == len(TOMAS) else 0)
