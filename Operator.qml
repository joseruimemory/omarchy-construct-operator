import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import QtQuick
import QtQuick.Shapes

// A consola do Construct: painéis de vidro branco por cima do fundo e por baixo das janelas.
// O do meio está de frente; os outros viram-se para quem olha. Só aparece com um fundo do Construct.
Item {
  id: root
  property var shell: null
  readonly property string home: Quickshell.env("HOME")
  readonly property string pasta: Qt.resolvedUrl(".").toString().replace("file://", "")
  readonly property color tinta: "#0c1c14"
  readonly property color ambar: "#8a3d00"
  property var estado: ({})
  property string fundo: ""
  readonly property bool nosso: /^\d-construct-/.test(fundo)

  // ---- o arranque: espera que a cascata congele e acende os painéis um a um
  property real tempo: -1
  property real pedido: 0
  property real visto: 0
  onNossoChanged: { ligar.stop(); tempo = -1; visto = 0; pedido = Date.now(); vigia.running = nosso }
  NumberAnimation { id: ligar; target: root; property: "tempo"; from: 0; to: 2.6; duration: 2600 }
  function acende() { if (nosso && tempo < 0 && !ligar.running) { vigia.running = false; ligar.start() } }
  Timer {
    id: vigia
    interval: 250; repeat: true
    onTriggered: {
      if (root.visto > 0 && Date.now() - root.visto > 4900) { root.acende(); return }
      if (!owe.running) owe.running = true
    }
  }
  Process {
    id: owe
    command: ["owe", "status"]
    stdout: StdioCollector {
      onStreamFinished: {
        let e = {}
        try { e = JSON.parse(text) } catch (x) {}
        const toca = e.intro === true && e.engine === "renderer"
        if (toca && root.visto === 0) root.visto = Date.now()
        else if (!e.intro && root.visto > 0) root.acende()
        else if (!e.intro && root.visto === 0 && Date.now() - root.pedido > 3500) root.acende()
      }
    }
  }

  Process {
    id: lerFundo
    command: ["readlink", "-f", root.home + "/.local/state/omarchy/current/background"]
    stdout: StdioCollector { onStreamFinished: root.fundo = text.trim().split("/").pop() }
  }
  Timer { interval: 2000; running: true; repeat: true; triggeredOnStart: true; onTriggered: lerFundo.running = true }

  Process {
    running: root.nosso
    command: ["python3", "-I", root.pasta + "estado.py"]
    stdout: SplitParser { onRead: data => { try { root.estado = JSON.parse(data) } catch (e) {} } }
  }

  property date agora: new Date()
  Timer { interval: 1000; running: root.nosso; repeat: true; onTriggered: root.agora = new Date() }

  // ---- música e som
  readonly property var leitores: Mpris.players ? Mpris.players.values : []
  readonly property var leitor: {
    for (let i = 0; i < leitores.length; i++) if (leitores[i].isPlaying) return leitores[i]
    return leitores.length > 0 ? leitores[0] : null
  }
  property real pos: 0
  Timer {
    interval: 1000; repeat: true; triggeredOnStart: true; running: root.nosso && root.leitor !== null
    onTriggered: { try { root.leitor.positionChanged() } catch (e) {} ; root.pos = root.leitor ? (root.leitor.position || 0) : 0 }
  }
  onLeitorChanged: if (!leitor) pos = 0
  readonly property real dura: leitor ? (leitor.length || 0) : 0
  // sem leitor aberto, o play abre o cliamp com a pasta Música, num espaço escondido
  Process {
    id: abreLeitor
    command: ["hyprctl", "eval", 'hl.exec_cmd("xdg-terminal-exec --app-id=construct.music sh -c \'exec cliamp --auto-play \\"$HOME/Music\\"\'", { workspace = "special:musica silent" })']
  }
  function toca() {
    if (leitor) { if (leitor.canTogglePlaying) leitor.togglePlaying() }
    else if (!abreLeitor.running) abreLeitor.running = true
  }
  readonly property var saida: Pipewire.defaultAudioSink
  PwObjectTracker { objects: root.saida ? [root.saida] : [] }
  readonly property real volume: saida && saida.audio ? saida.audio.volume : 0
  function poeVolume(v) { if (saida && saida.audio) saida.audio.volume = Math.max(0, Math.min(1, v)) }

  // ---- textos
  function gb(b) { return ((b || 0) / 1073741824).toFixed(1) }
  function minSeg(s) { s = Math.max(0, Math.floor(s)); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0") }
  function duracao(s) {
    if (s < 3600) return Math.max(1, Math.round(s / 60)) + " min"
    if (s < 86400) return Math.floor(s / 3600) + " h " + Math.floor((s % 3600) / 60) + " min"
    return Math.floor(s / 86400) + " d " + Math.floor((s % 86400) / 3600) + " h"
  }
  function idade(t) {
    if (!t) return "no commits"
    const s = (estado.agora || Date.now() / 1000) - t
    return s < 86400 ? (s < 3600 ? Math.max(1, Math.round(s / 60)) + " min ago" : Math.round(s / 3600) + " h ago") : Math.round(s / 86400) + " d ago"
  }
  readonly property var sistema: [
    ["Power", estado.bateria == null ? "plugged in" : estado.bateria + "%, " + (estado.corrente ? "plugged in" : "battery")],
    ["Network", estado.rede || "offline"],
    ["Agent", estado.agenteNome ? estado.agenteNome + ", " + estado.agenteMin + " min" : "idle"],
    ["Updates", estado.actualizacoes == null ? "checking" : estado.actualizacoes === 0 ? "none" : estado.actualizacoes + " pending"],
    ["Disk", gb(estado.discoUsado) + " of " + gb(estado.discoTotal) + " GB"],
    ["Uptime", duracao(estado.ligado || 0)]
  ]
  // seis linhas no máximo: cada projecto e, por baixo, o que nele se passa
  readonly property var projectos: {
    const l = []
    for (const p of (estado.projectos || [])) {
      const nota = p.agente != null ? p.agente + " at work" : p.sujo ? "uncommitted changes" : ""
      if (l.length + (nota ? 2 : 1) > 6) break
      l.push([p.nome, idade(p.ultimo), false])
      if (nota) l.push([nota, "", p.agente == null])
    }
    return l.length ? l : [["No projects in ~/Projects", "", false]]
  }

  component Letra: Text {
    textFormat: Text.PlainText
    color: root.tinta
    font.family: "Adwaita Sans"; font.pixelSize: 11
    font.features: ({ "tnum": 1 })
    renderType: Text.QtRendering
  }

  // um valor: quando muda, os algarismos que mudaram rodam até se fixarem
  component Valor: Letra {
    id: v
    property string valor: ""
    property string antes: ""
    property int passos: 0
    text: valor
    function baralha() {
      let s = ""
      for (let i = 0; i < valor.length; i++) {
        const c = valor[i]
        s += (c >= "0" && c <= "9" && antes[i] !== c) ? String(Math.floor(Math.random() * 10)) : c
      }
      return s
    }
    onValorChanged: { passos = 7; roda.restart(); text = baralha() }
    Timer {
      id: roda
      interval: 45; repeat: true
      onTriggered: {
        v.passos--
        if (v.passos <= 0) { stop(); v.antes = v.valor; v.text = v.valor } else v.text = v.baralha()
      }
    }
    function recomeca() { antes = ""; passos = 14; roda.restart() }
  }

  component Linha: Item {
    id: li
    property string rotulo: ""
    property string valor: ""
    property bool aviso: false
    width: parent ? parent.width : 0; height: 16
    Letra { text: li.rotulo; color: li.aviso ? root.ambar : root.tinta; font.weight: li.aviso ? Font.Medium : Font.Normal; elide: Text.ElideRight; width: parent.width - (li.valor ? va.width + 8 : 0); anchors.verticalCenter: parent.verticalCenter }
    Valor { id: va; valor: li.valor; font.weight: Font.Medium; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; elide: Text.ElideRight; width: Math.min(implicitWidth, 104) }
  }

  component Botao: Rectangle {
    id: b
    property bool cheio: false
    signal carregado()
    width: 26; height: width; radius: width / 2; antialiasing: true
    color: cheio ? root.tinta : Qt.rgba(1, 1, 1, rato.containsMouse ? 0.85 : 0.4)
    border.width: 1; border.color: cheio ? root.tinta : Qt.rgba(0.05, 0.11, 0.08, 0.5)
    scale: rato.pressed ? 0.9 : 1
    Behavior on scale { NumberAnimation { duration: 90 } }
    MouseArea { id: rato; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: b.carregado() }
  }

  component Corredor: Item {
    id: co
    property real parte: 0
    signal pousado(real f)
    signal rodado(real d)
    height: 10
    Rectangle { y: 4; width: parent.width; height: 2; color: root.tinta; opacity: 0.28; antialiasing: true }
    Rectangle { y: 4; width: parent.width * Math.max(0, Math.min(1, co.parte)); height: 2; color: root.tinta; antialiasing: true }
    Rectangle { x: parent.width * Math.max(0, Math.min(1, co.parte)) - 5; width: 10; height: 10; radius: 5; color: root.tinta; antialiasing: true }
    MouseArea {
      anchors.fill: parent; anchors.margins: -8; cursorShape: Qt.PointingHandCursor
      function f(m) { return Math.max(0, Math.min(1, (m.x - 8) / co.width)) }
      onPressed: m => co.pousado(f(m))
      onPositionChanged: m => { if (pressed) co.pousado(f(m)) }
      onWheel: w => co.rodado(w.angleDelta.y / 120)
    }
  }

  // um painel: px, py na mesa de 604 × 280; lado -1 (esquerda), 0 (frente) ou 1 (direita)
  component Painel: Item {
    id: p
    property real px: 0
    property real py: 0
    property int lado: 0
    property real quando: 0
    default property alias dentro: miolo.data
    readonly property real u: root.tempo - quando
    readonly property bool pronto: u >= 0.22
    onProntoChanged: if (pronto) acorda(miolo)
    function acorda(i) { if (i.recomeca) i.recomeca(); for (const c of i.children) acorda(c) }
    function suave(a, b, x) { x = Math.max(0, Math.min(1, (x - a) / (b - a))); return x * x * (3 - 2 * x) }
    visible: u > 0
    // a perspectiva é a mesma para todos (ponto de fuga no centro da mesa); o z passa tal e qual: a zero, a matriz não tem inversa e o Qt não desenha as curvas
    transform: Matrix4x4 {
      readonly property real a: -p.lado * 38 * Math.PI / 180
      readonly property real c: Math.cos(a)
      readonly property real s: Math.sin(a) / 760
      readonly property real vx: 302
      readonly property real vy: 128
      readonly property real pv: p.lado < 0 ? p.px + p.width : p.px
      readonly property real k: p.px - pv
      matrix: Qt.matrix4x4(vx * s + c, 0, 0, vx * s * k + pv + c * k,
                           vy * s, 1, 0, vy * s * k + p.py,
                           0, 0, 1, 0,
                           s, 0, 0, 1 + s * k)
    }
    Rectangle {
      anchors.fill: parent; radius: 9; antialiasing: true
      visible: p.pronto
      border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.95)
      gradient: Gradient {
        GradientStop { position: 0; color: Qt.rgba(1, 1, 1, 0.90) }
        GradientStop { position: 1; color: Qt.rgba(0.93, 0.98, 0.95, 0.80) }
      }
    }
    Item { id: miolo; anchors.fill: parent; visible: p.pronto }
    Rectangle {   // o traço de luz que se abre em painel e se apaga
      anchors.centerIn: parent; antialiasing: true; color: "white"
      visible: opacity > 0
      width: parent.width * (0.08 + 0.92 * p.suave(0, 0.08, p.u))
      height: 2 + (parent.height - 2) * p.suave(0.05, 0.22, p.u)
      radius: Math.min(9, height / 2)
      opacity: p.u < 0.2 ? 1 : (1 - p.suave(0.2, 0.5, p.u)) * (p.u > 0.27 && p.u < 0.31 ? 0.45 : 1)
    }
  }

  Variants {
    model: Quickshell.screens
    PanelWindow {
      id: janela
      required property var modelData
      screen: modelData
      visible: root.nosso
      anchors { top: true; bottom: true; left: true; right: true }
      color: "transparent"
      WlrLayershell.namespace: "construct-operator"
      WlrLayershell.layer: WlrLayer.Bottom
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
      exclusionMode: ExclusionMode.Ignore
      readonly property var monitor: Hyprland.monitorFor(modelData)
      readonly property int espaco: monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : 1
      readonly property real esc: height / 800
      // só os botões, os espaços, a música e o volume recebem o rato
      mask: Region {
        x: mesa.x + 10 * mesa.scale; y: mesa.y + 222 * mesa.scale
        width: root.tempo > 0 ? 584 * mesa.scale : 0; height: root.tempo > 0 ? 78 * mesa.scale : 0
        Region { x: mesa.x + 410 * mesa.scale; y: mesa.y + 162 * mesa.scale; width: root.tempo > 0 ? 190 * mesa.scale : 0; height: root.tempo > 0 ? 64 * mesa.scale : 0 }
      }

      Item {
        id: mesa
        width: 604; height: 280
        transformOrigin: Item.TopLeft
        scale: janela.esc
        x: (janela.width - width * scale) / 2
        y: janela.height * 0.2775

        Painel {
          width: 176; height: 84; px: 8; py: 0; lado: -1; quando: 0.42
          Valor { x: 11; y: 6; valor: Qt.formatTime(root.agora, "HH:mm"); font.pixelSize: 38; font.weight: Font.ExtraLight; font.letterSpacing: -1 }
          Letra { x: 12; y: 57; text: Qt.locale("en_GB").toString(root.agora, "dddd d MMMM") }
        }
        Painel {
          width: 176; height: 128; px: 8; py: 92; lado: -1; quando: 0.74
          Column {
            x: 12; y: 9; width: 152; spacing: 2.8
            Repeater { model: 6; Linha { required property int index; rotulo: root.sistema[index][0]; valor: root.sistema[index][1] } }
          }
        }

        Painel {
          id: meio
          width: 220; height: 220; px: 192; py: 0; quando: 0
          readonly property real enche: suave(0.28, 1.0, u)
          readonly property var arcos: [
            [86, (root.estado.cpu ?? 0) / 100],
            [72, root.estado.memTotal ? root.estado.memUsada / root.estado.memTotal : 0],
            [58, Math.max(0, Math.min(1, ((root.estado.temp ?? 20) - 20) / 80))]
          ]
          Repeater {
            model: 41
            Item {
              required property int index
              x: 110; y: 104; rotation: -135 + 270 * index / 40
              Rectangle { x: -0.4; y: index % 10 ? -97 : -100; width: 0.8; height: index % 10 ? 3 : 6; color: root.tinta; opacity: 0.6; antialiasing: true }
            }
          }
          Repeater {
            model: 3
            Item {
              id: arco
              required property int index
              readonly property real raio: meio.arcos[index][0]
              property real parte: meio.arcos[index][1]
              Behavior on parte { NumberAnimation { duration: 600; easing.type: Easing.OutCubic } }
              readonly property real grau: 270 * parte * meio.enche
              anchors.fill: parent
              Shape {
                anchors.fill: parent; preferredRendererType: Shape.CurveRenderer
                ShapePath { strokeColor: Qt.rgba(0.05, 0.11, 0.08, 0.4); strokeWidth: 1; fillColor: "transparent"
                  PathAngleArc { centerX: 110; centerY: 104; radiusX: arco.raio; radiusY: arco.raio; startAngle: 135; sweepAngle: 270 } }
                ShapePath { strokeColor: root.tinta; strokeWidth: 4; fillColor: "transparent"; capStyle: ShapePath.RoundCap
                  PathAngleArc { centerX: 110; centerY: 104; radiusX: arco.raio; radiusY: arco.raio; startAngle: 135; sweepAngle: Math.max(0.1, arco.grau) } }
              }
              Item { x: 110; y: 104; rotation: -135 + arco.grau
                Rectangle { x: -5; y: -arco.raio - 5; width: 10; height: 10; radius: 5; color: root.tinta; antialiasing: true } }
            }
          }
          Valor { anchors.horizontalCenter: parent.horizontalCenter; y: 74; valor: (root.estado.cpu ?? 0) + "%"; font.pixelSize: 34; font.weight: Font.ExtraLight; font.letterSpacing: -1 }
          Letra { anchors.horizontalCenter: parent.horizontalCenter; y: 114; text: "CPU" }
          Letra { x: 80 - width / 2; y: 179; text: "Memory" }
          Valor { x: 80 - width / 2; y: 194; valor: root.gb(root.estado.memUsada) + " GB"; font.weight: Font.Medium }
          Letra { x: 142 - width / 2; y: 179; text: "Temp" }
          Valor { x: 142 - width / 2; y: 194; valor: (root.estado.temp ?? "–") + " °C"; font.weight: Font.Medium }
        }

        Painel {
          width: 176; height: 160; px: 420; py: 0; lado: 1; quando: 0.58
          Column {
            x: 12; y: 11; width: 152; spacing: 8
            Repeater { model: root.projectos.length; Linha { required property int index; rotulo: root.projectos[index] ? root.projectos[index][0] : ""; valor: root.projectos[index] ? root.projectos[index][1] : ""; aviso: root.projectos[index] ? root.projectos[index][2] : false } }
          }
        }
        Painel {
          width: 176; height: 52; px: 420; py: 168; lado: 1; quando: 0.90
          Row {
            anchors.centerIn: parent; spacing: 5.5
            Repeater {
              model: 5
              Botao {
                required property int index
                cheio: janela.espaco === index + 1
                onCarregado: Hyprland.dispatch('hl.dsp.focus({ workspace = "' + (index + 1) + '" })')
                Letra { anchors.centerIn: parent; text: index + 1; color: parent.cheio ? "white" : root.tinta }
              }
            }
          }
        }

        Painel {
          width: 176; height: 52; px: 8; py: 228; lado: -1; quando: 1.06
          Row {
            anchors.centerIn: parent; spacing: 17
            Botao { anchors.verticalCenter: parent.verticalCenter; onCarregado: if (root.leitor && root.leitor.canGoPrevious) root.leitor.previous()
              Icone { tipo: "antes" } }
            Botao { width: 34; cheio: true; onCarregado: root.toca()
              Icone { tipo: root.leitor && root.leitor.isPlaying ? "pausa" : "toca"; cor: "white"; scale: 1.2 } }
            Botao { anchors.verticalCenter: parent.verticalCenter; onCarregado: if (root.leitor && root.leitor.canGoNext) root.leitor.next()
              Icone { tipo: "depois" } }
          }
        }
        Painel {
          width: 220; height: 52; px: 192; py: 228; quando: 1.40
          Letra { x: 12; y: 10; width: 150; elide: Text.ElideRight
            text: root.leitor ? [root.leitor.trackArtist, root.leitor.trackTitle].filter(s => s).join(", ") || "Unknown track" : "Nothing playing" }
          Valor { anchors.right: parent.right; anchors.rightMargin: 12; y: 10; valor: root.leitor ? root.minSeg(root.pos) : ""; font.weight: Font.Medium }
          Corredor { x: 12; y: 31; width: 196; parte: root.dura > 0 ? root.pos / root.dura : 0
            onPousado: f => { if (root.leitor && root.leitor.canSeek && root.dura > 0) { root.leitor.position = f * root.dura; root.pos = f * root.dura } } }
        }
        Painel {
          width: 176; height: 52; px: 420; py: 228; lado: 1; quando: 1.22
          Letra { x: 12; y: 10; text: "Volume" }
          Valor { anchors.right: parent.right; anchors.rightMargin: 12; y: 10; valor: Math.round(root.volume * 100) + "%"; font.weight: Font.Medium }
          Corredor { x: 12; y: 31; width: 152; parte: root.volume; onPousado: f => root.poeVolume(f); onRodado: d => root.poeVolume(root.volume + d * 0.02) }
        }
      }
    }
  }

  component Icone: Shape {
    property string tipo: ""
    property color cor: root.tinta
    width: 10; height: 10; anchors.centerIn: parent
    preferredRendererType: Shape.CurveRenderer
    ShapePath { strokeWidth: 0; strokeColor: "transparent"; fillColor: cor
      PathSvg { path: ({ antes: "M9.4 .6V9.4L3.1 5zM1.2 .6H2.5V9.4H1.2z", depois: "M.6 .6V9.4L6.9 5zM7.5 .6H8.8V9.4H7.5z", pausa: "M1.8 .6H4.3V9.4H1.8zM5.7 .6H8.2V9.4H5.7z", toca: "M2 .6V9.4L9 5z" })[tipo] || "" } }
  }
}
