#!/usr/bin/env python3
"""Uma linha JSON a cada 2 s com o estado da máquina, para a consola do Operator. Só lê /proc e /sys."""
import json, os, time, glob, subprocess, threading, socket, selectors, signal

def cpu_tempos():
    with open("/proc/stat") as f: v=[int(x) for x in f.readline().split()[1:]]
    return sum(v), v[3]+v[4]

def le(p, conv=str):
    try:
        with open(p) as f: return conv(f.read().strip())
    except Exception: return None

def temperatura():
    for h in glob.glob("/sys/class/hwmon/hwmon*"):
        if le(h+"/name")=="coretemp":
            t=le(h+"/temp1_input",int)
            if t: return round(t/1000)
    t=le("/sys/class/thermal/thermal_zone0/temp",int)
    return round(t/1000) if t else None

def memoria():
    m={}
    with open("/proc/meminfo") as f:
        for l in f:
            k,v=l.split(":"); m[k]=int(v.split()[0])
    return (m["MemTotal"]-m["MemAvailable"])*1024, m["MemTotal"]*1024

AGENTES = {"claude", "codex", "opencode", "aider", "gemini", "crush", "goose", "llama-server", "ollama"}
_tempos = {}
_desde = {}      # nome do agente -> quando começou a trabalhar sem parar
_ultimo = {}     # nome do agente -> última vez que trabalhou
def agentes():
    """Os agentes de IA vivos: nome, pasta e se gastaram mais de 10 % de processador desde a última leitura."""
    global _tempos
    novos, vivos = {}, []
    passo = os.sysconf("SC_CLK_TCK") * 2  # 2 s em tiques
    agora = time.time()
    for pid in os.listdir("/proc"):
        if not pid.isdigit(): continue
        try:
            with open(f"/proc/{pid}/stat") as f: st = f.read()
            nome = st[st.index("(")+1:st.rindex(")")]
            if nome not in AGENTES: continue
            campos = st[st.rindex(")")+2:].split()
            t = int(campos[11]) + int(campos[12])
            pasta = os.readlink(f"/proc/{pid}/cwd")
        except Exception:
            continue
        novos[pid] = t
        vivos.append({"nome": nome, "pasta": pasta, "ocupado": pid in _tempos and (t - _tempos[pid]) > passo * 0.10})
    _tempos = novos
    for a in vivos:
        if a["ocupado"]:
            if agora - _ultimo.get(a["nome"], 0) > 60: _desde[a["nome"]] = agora
            _ultimo[a["nome"]] = agora
    return vivos

LIMITE = 65536          # bytes que se lêem, no máximo, de um comando
def corre(cmd, prazo, limite=LIMITE):
    """Corre um comando até ao prazo, sem guardar mais do que `limite` bytes: (saída, código); o código é None se foi interrompido.

    Lê aos bocados, com o prazo à vista, e no fim mata o grupo inteiro: um filho que fique com a saída aberta não prende nada."""
    fim = time.monotonic() + prazo
    p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, start_new_session=True)
    saida, acabou = b"", False
    try:
        with selectors.DefaultSelector() as sel:
            sel.register(p.stdout, selectors.EVENT_READ)
            while len(saida) < limite:
                resta = fim - time.monotonic()
                if resta <= 0 or not sel.select(resta): break
                bocado = os.read(p.stdout.fileno(), min(65536, limite - len(saida)))
                if not bocado: acabou = True; break
                saida += bocado
        if acabou:
            try: p.wait(max(0.05, fim - time.monotonic()))
            except subprocess.TimeoutExpired: acabou = False
    finally:
        try: os.killpg(p.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError): pass
        p.stdout.close(); p.wait()
    return saida.decode("utf-8", "replace"), p.returncode if acabou else None

PROJECTOS = os.path.expanduser("~/Projects")
MAX_VISTOS = 40         # pastas git de que se lê o último commit
MAX_LINHAS = 6          # as que cabem no painel, e as únicas que vão no relatório
MAX_ENTRADAS = 2000     # entradas lidas em ~/Projects
PRAZO = 10              # segundos, no total, para uma ronda pelos projectos
def projectos(vivos):
    """Os projectos git mais recentes em ~/Projects: nome, último commit, alterações por gravar e agente na pasta."""
    fim = time.monotonic() + PRAZO
    pastas = []
    try:
        with os.scandir(PROJECTOS) as it:
            for n, e in enumerate(it):
                if n >= MAX_ENTRADAS: break
                try: pastas.append((os.stat(e.path + "/.git").st_mtime, e.path))
                except OSError: pass
    except OSError: return []
    lista = []
    for _, d in sorted(pastas, reverse=True)[:MAX_VISTOS]:
        resta = fim - time.monotonic()
        if resta <= 0: break
        try: ultimo = int(corre(["git", "-C", d, "log", "-1", "--format=%ct"], min(2, resta), 64)[0].strip() or 0)
        except Exception: ultimo = 0
        lista.append({"nome": os.path.basename(d)[:80], "pasta": d, "ultimo": ultimo, "sujo": False, "agente": None})
    lista.sort(key=lambda p: -p["ultimo"])
    lista = lista[:MAX_LINHAS]
    for p in lista:
        resta = fim - time.monotonic()
        if resta <= 0: break
        try: p["sujo"] = bool(corre(["git", "-C", p["pasta"], "status", "--porcelain"], min(4, resta), 1)[0])   # um byte chega
        except Exception: pass
    poe_agentes(lista, vivos)
    return lista

def poe_agentes(lista, vivos):
    for p in lista:
        p["agente"] = next((a["nome"] for a in vivos if a["pasta"] == p["pasta"] or a["pasta"].startswith(p["pasta"] + "/")), None)

_actualizacoes = None
def contar_actualizacoes():
    """O checkupdates vai à rede: corre à parte, de meia em meia hora."""
    global _actualizacoes
    while True:
        try:
            saida, codigo = corre(["checkupdates"], 120, 1 << 20)
            if codigo in (0, 2): _actualizacoes = len([l for l in saida.splitlines() if l.strip()])
        except Exception: pass
        time.sleep(1800)
threading.Thread(target=contar_actualizacoes, daemon=True).start()

def rede():
    try:
        r=corre(["nmcli","-t","-f","ACTIVE,SSID","dev","wifi"],5)[0]
        for l in r.splitlines():
            if l.startswith("yes:"): return l[4:][:80]
    except Exception: pass
    return None

t0,i0=cpu_tempos(); ssid=rede(); n=0; proj=[]
while True:
    time.sleep(2); n+=1
    t1,i1=cpu_tempos(); cpu=round(100*(1-(i1-i0)/max(1,t1-t0))); t0,i0=t1,i1
    if n%15==0: ssid=rede()
    vivos=agentes()
    if n%15==1: proj=projectos(vivos)
    else:
        poe_agentes(proj, vivos)
    ocupados=[a["nome"] for a in vivos if a["ocupado"]]
    nome=ocupados[0] if ocupados else None
    usada,total=memoria(); d=os.statvfs("/")
    print(json.dumps({
        "cpu":cpu, "temp":temperatura(),
        "memUsada":usada, "memTotal":total,
        "discoUsado":(d.f_blocks-d.f_bavail)*d.f_frsize, "discoTotal":d.f_blocks*d.f_frsize,
        "corrente":le("/sys/class/power_supply/ADP1/online")=="1",
        "bateria":le("/sys/class/power_supply/BAT0/capacity",int),
        "rede":ssid, "agente":bool(ocupados), "agenteNome":nome,
        "agenteMin": round((time.time()-_desde.get(nome,time.time()))/60) if nome else None,
        "actualizacoes":_actualizacoes, "projectos":[{k:v for k,v in p.items() if k!="pasta"} for p in proj],
        "agora":int(time.time()), "nome":socket.gethostname(), "ligado":le("/proc/uptime",lambda s:int(float(s.split()[0])))
    }), flush=True)
