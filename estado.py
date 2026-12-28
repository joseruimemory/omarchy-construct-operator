#!/usr/bin/env python3
"""Uma linha JSON a cada 2 s com o estado da máquina, para a consola do Operator. Só lê /proc e /sys."""
import json, os, time, glob, subprocess, threading, socket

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

PROJECTOS = os.path.expanduser("~/Projects")
def projectos(vivos):
    """Os projectos git em ~/Projects: nome, último commit, alterações por gravar e agente na pasta."""
    lista = []
    for g in sorted(glob.glob(PROJECTOS + "/*/.git")):
        d = os.path.dirname(g)
        try:
            ultimo = int(subprocess.run(["git", "-C", d, "log", "-1", "--format=%ct"], capture_output=True, text=True, timeout=5).stdout.strip() or 0)
            sujo = bool(subprocess.run(["git", "-C", d, "status", "--porcelain"], capture_output=True, text=True, timeout=5).stdout.strip())
        except Exception:
            ultimo, sujo = 0, False
        agente = next((a["nome"] for a in vivos if a["pasta"] == d or a["pasta"].startswith(d + "/")), None)
        lista.append({"nome": os.path.basename(d), "ultimo": ultimo, "sujo": sujo, "agente": agente})
    lista.sort(key=lambda p: -p["ultimo"])
    return lista

_actualizacoes = None
def contar_actualizacoes():
    """O checkupdates vai à rede: corre à parte, de meia em meia hora."""
    global _actualizacoes
    while True:
        try:
            r = subprocess.run(["checkupdates"], capture_output=True, text=True, timeout=120)
            if r.returncode in (0, 2): _actualizacoes = len([l for l in r.stdout.splitlines() if l.strip()])
        except Exception: pass
        time.sleep(1800)
threading.Thread(target=contar_actualizacoes, daemon=True).start()

def rede():
    try:
        r=subprocess.run(["nmcli","-t","-f","ACTIVE,SSID","dev","wifi"],capture_output=True,text=True,timeout=5).stdout
        for l in r.splitlines():
            if l.startswith("yes:"): return l[4:]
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
        for p in proj: p["agente"]=next((a["nome"] for a in vivos if a["pasta"].startswith(PROJECTOS+"/"+p["nome"])), None)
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
        "actualizacoes":_actualizacoes, "projectos":proj,
        "agora":int(time.time()), "nome":socket.gethostname(), "ligado":le("/proc/uptime",lambda s:int(float(s.split()[0])))
    }), flush=True)
