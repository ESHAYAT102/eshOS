import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

// A browser's video grows to fullscreen and back in one even movement, and plays on.
//
// The browser's extension says where the video is (through host.py) and lifts it out of its
// page, so that it has one of three places in the browser's window and nothing over it. This
// films the window, whatever size it has just now, cuts the video out of the film (pick.frag)
// and moves it above everything, over a picture of the screen. Underneath, browser and website
// switch. Then the cover goes.
Item {
    id: root
    readonly property int time: 300
    readonly property real depth: 0.035
    property var client: null
    readonly property var browsers: /^(helium|chrom|google-chrome|brave|microsoft-edge|vivaldi|firefox|zen(-|$))/i
                                    readonly property bool debug: Quickshell.env("SMOOTH_FULLSCREEN_LOG") === "1"
    property bool busy: false
    // A moment longer: the effects must let go of the window before it is taken down, or the shell crashes.
    property bool mapped: false
    property bool shown: false
    property bool warm: false   // drawn, but not to be seen: the film starts
    property bool big: false
    property bool ready: false
    property bool landing: false
    property bool isFull: false
    property bool fromFull: false
    property bool turned: false
    property bool held: false   // covered, but the video is not free of its page yet
    property var ask: null
    property var win: null
    property rect home: Qt.rect(0, 0, 0, 0)
    property rect homeWin: Qt.rect(0, 0, 0, 0)
    property var homeView: null
    property rect full: Qt.rect(0, 0, 0, 0)
    property vector4d r0
    property vector4d r1
    property vector4d r2   // where it can be in the film, in pixels
    property real fallback: -1
    property real radius: 0
    property real t: 0
    property real dark: 0
    property real corners: 1
    property real gone: 0
    property real lift: 0
    // The video is all there is to see.
    readonly property bool covering: t === 1 && full.width >= panel.width - 0.5 && full.height >= panel.height - 0.5
    property real sc: 1                  // of the screen it is on
    property string owner: ""            // the window the video went in from
    property string spotIn: ""           // and the screen and desktop it was on
    property var filming: null           // the same window, to film
    property bool over: false            // something came between: the cover goes at once

    function say(op) {
        log("> " + op);
        answer(client, op);
    }

    function answer(to, op) {
        if (!to)
            return;
        const px = [Math.round(panel.width * root.sc), Math.round(panel.height * root.sc)];
        to.write(JSON.stringify({ op: op, px: px }) + "\n");
        to.flush();
    }

    function sound(m) {
        const numbers = [m.box?.x, m.box?.y, m.box?.width, m.box?.height, m.inner?.[0], m.inner?.[1], m.dpr];
        return numbers.every(n => Number.isFinite(n) && Math.abs(n) < 1e5) && m.dpr > 0;
    }

    function log(what) {
        if (debug)
            console.info("DESK", Date.now(), what);
    }

    // from: the browser that says it. Only the one whose video it is, is heard until the next goes in.
    function hear(m, from) {
        if (m.op !== "hello")
            log("< " + m.op);
        if (m.op === "enter" || m.op === "leave") {
            const grow = m.op === "enter";
            if (from !== client && (m.turn || !grow || (busy && !out.running))) {
                if (!m.turn)
                    answer(from, "no");
                return;
            }
            if (busy && !m.turn && out.running && !over) {
                // the last one is as good as done
                gone = 1;
                close();
            }
            if (busy) {
                guard.restart();
                if (over)
                    return;
                if (shown && m.turn) {
                    log("turn");
                    ready = landing = false;
                    out.stop();
                    rise.stop();
                    gone = lift = 0;
                    turned = true;
                    big = grow;
                    go();
                } else if (!m.turn)
                    say("no");
                return;
            }
            if (m.turn)
                return;
            // A page may ask at any time: only ever film a browser, only one in front, and only the
            // one that asks (see where).
            if (!browsers.test(ToplevelManager.activeToplevel?.appId ?? "") || !sound(m))
                return answer(from, "no");
            if (!(m.box.width > 20 && m.box.height > 20) || (!grow && !homeView))
                return answer(from, "no");
            // A player in a frame of the page may be scrolled out of the window: nothing to film there.
            const [wide, high] = m.inner;
            const across = m.box.x > -2 && m.box.x + m.box.width < wide + 2;
            const down = m.box.y > -2 && m.box.y + m.box.height < high + 2;
            if (grow && !(across && down))
                return answer(from, "no");
            client = from;
            ask = m;
            big = grow;
            held = m.hold === true;
            fromFull = isFull = !grow;
            ready = landing = shown = over = turned = false;
            gone = lift = 0;
            corners = 1;
            win = null;
            filming = null;
            fallback = grow ? 0 : 2;
            const named = Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name);
            panel.screen = named ?? Quickshell.screens[0];
            sc = Hyprland.focusedMonitor?.scale ?? 1;
            mapped = true;
            busy = true;
            guard.restart();
            soon.restart();
            where.put();
            return;
        }
        if (!busy || from !== client)
            return;
        guard.restart();
        if (over)
            return;
        if (m.op === "cancel")
            giveWay("cancel");
        else if (m.op === "away")
            away.put();
        else if (m.op === "move") {
            if (held && shown)
                go();
            held = false;
        } else if (m.op === "track")
            fallback = -1;
        else if (m.op === "ready") {
            ready = true;
            settle();
        } else if (m.op === "clean" && !out.running) {
            // at once: a fade would show two moments of the video in one
            say("done");
            gone = 1;
            close();
        }
    }

    // Asks Hyprland itself: starting hyprctl for it costs far more than the answer.
    component Question: Socket {
        id: question
        property string what
        property string got
        property bool asking: false
        signal answer(var is)
        function put() {
            if (!asking) {
                asking = true;
                got = "";
                connected = true;
            }
        }
        path: Hyprland.requestSocketPath
        parser: SplitParser {
            splitMarker: ""
            onRead: data => {
                question.got += data;
                let is;
                try {
                    is = JSON.parse(question.got);
                } catch (e) {
                    return; // the rest is still to come
                }
                question.asking = question.connected = false;
                question.answer(is);
            }
        }
        onConnectedChanged: {
            if (connected) {
                write("j/" + what);
                flush();
            } else
                asking = false;
        }
    }

    Question {
        id: where
        what: "activewindow"
        onAnswer: is => root.film(is)
    }

    // The window in front must be that of the browser that asked: only then is anything filmed.
    function film(is) {
        if (!busy || shown || warm || filming)
            return;
        if (!is || !client || is.pid !== client.pid) {
            log("not its window");
            return close();
        }
        win = is;
        filming = ToplevelManager.activeToplevel;
        if (big) {
            page.captureSource = null;
            page.captureSource = panel.screen;
        }
        view.start();
        view2.start();
        view3.start();
        begin();
    }

    function begin() {
        if (!busy || shown || warm || !ask || !win || !view.hasContent || (big && !page.hasContent))
            return;
        const spot = win.monitor + " " + win.workspace?.id;
        if (!win.at || (!big && (owner !== win.address || spotIn !== spot)))
            return close(); // not the video that went in, or it was moved elsewhere since
        if (big) {
            owner = win.address;
            spotIn = spot;
            if (!measure()) {
                log("wrong sizes");
                homeView = null;
                return close();
            }
        }
        still(true);
        t = dark = big ? 0 : 1;
        warm = true;
        warming.n = 0;
        warming.running = true;
    }

    // Where the video is at home and where in fullscreen: in the film, and on the screen.
    function measure() {
        const sc = root.sc;
        const box = ask.box;
        const dpr = ask.dpr;
        homeWin = Qt.rect(win.at[0] - panel.screen.x, win.at[1] - panel.screen.y, win.size[0], win.size[1]);
        homeView = {
            inner: ask.inner,
            dpr: dpr
        };
        radius = (Number(ask.radius) || 0) * dpr / sc;
        const winWidth = homeWin.width * sc;
        const winHeight = homeWin.height * sc;
        const pageWidth = ask.inner[0] * dpr;
        const pageHeight = ask.inner[1] * dpr;
        let side = Math.max(0, (winWidth - pageWidth) / 2);
        let top = winHeight - side - pageHeight;
        // The browser knows better where its page begins, if it says so: see bridge.js.
        // [0, 0] is also what one says that keeps it to itself.
        const at = Array.isArray(ask.at) && ask.at.length === 2 ? ask.at : [0, 0];
        if (at.every(n => Number.isFinite(n) && n >= 0) && (at[0] || at[1])) {
            side = at[0] * dpr;
            top = at[1] * dpr;
        }
        // A page that does not fit its window has been given wrong sizes, as Firefox does to
        // protect one from being recognised.
        if (top < -4 || side + pageWidth > winWidth + 4 || top + pageHeight > winHeight + 4)
            return false;
        r0 = Qt.vector4d(side + box.x * dpr, top + box.y * dpr, box.width * dpr, box.height * dpr);
        r1 = Qt.vector4d(box.x * dpr, box.y * dpr, box.width * dpr, box.height * dpr);
        const wide = panel.width * sc;
        const high = panel.height * sc;
        const grown = Math.min(wide / box.width, high / box.height);
        const fullWidth = box.width * grown;
        const fullHeight = box.height * grown;
        r2 = Qt.vector4d((wide - fullWidth) / 2, (high - fullHeight) / 2, fullWidth, fullHeight);
        home = Qt.rect(homeWin.x + r0.x / sc, homeWin.y + r0.y / sc, r0.z / sc, r0.w / sc);
        full = Qt.rect(r2.x / sc, r2.y / sc, r2.z / sc, r2.w / sc);
        return true;
    }

    // Whatever the user does meanwhile comes first: the cover goes, and shows it.
    function giveWay(why) {
        if (!busy || over)
            return;
        log("gives way: " + why);
        if (!shown)
            return close();
        over = landing = true;
        say("moved");
        if (!out.running)
            out.start();
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (!root.busy)
                return;
            const what = event.name;
            const data = event.data;
            const screen = panel.screen.name;
            const left = (what === "workspace" && Hyprland.focusedMonitor?.name === screen)
                || (what === "activespecial" && data.endsWith("," + screen))
                || (what === "custom" && data === "expose.window-overview:shown:1");
            if (what === "fullscreen") {
                root.isFull = data === "1";
                root.log("window " + (root.isFull ? "full" : "home"));
                root.reveal();
                check.put();
            } else if (left)
                root.giveWay(what);
            else if (["openwindow", "closewindow", "movewindow", "changefloatingmode"].includes(what))
                check.put();
        }
    }

    // The keyboard left the page. Not to a window: then to a menu or the like, which is under the cover.
    Question {
        id: away
        what: "activewindow"
        onAnswer: is => {
            if (is && is.address === root.owner)
                root.giveWay("menu");
        }
    }

    // The windows beside it may have changed meanwhile: then it does not land where it was, or not at all.
    Question {
        id: check
        what: "clients"
        onAnswer: all => {
            if (!all || !root.busy || !root.shown)
                return;
            const w = all.find(c => c.address === root.owner);
            const on = root.homeWin;
            if (!w)
                return root.giveWay("closed");
            if (w.monitor + " " + w.workspace?.id !== root.spotIn)
                return root.giveWay("elsewhere");
            if (all.some(c => c !== w && c.fullscreen && c.workspace?.id === w.workspace.id))
                return root.giveWay("another in front");
            if (root.big || w.fullscreen)
                return;
            const moved = [w.at[0] - panel.screen.x - on.x, w.at[1] - panel.screen.y - on.y];
            const grown = [w.size[0] - on.width, w.size[1] - on.height];
            if (![...moved, ...grown].every(d => Math.abs(d) < 2))
                root.giveWay("new place");
        }
    }

    FrameAnimation {
        id: warming
        property int n: 0
        running: false
        property int all: 0
        onRunningChanged: all = 0
        onTriggered: {
            // after a slow frame, as the very first is, the film must catch up first
            n = frameTime > 0.035 && ++all < 6 ? 0 : n + 1;
            if (n >= 2) {
                running = false;
                if (!root.busy)
                    return;
                root.warm = false;
                root.shown = true;
                root.log("shown");
                if (root.held)
                    holding.restart();
                else
                    root.go();
                tellWhen.wait();
            }
        }
    }

    FrameAnimation {
        id: tellWhen
        property int n: 0
        function wait() {
            n = 0;
            running = true;
        }
        running: false
        onTriggered: {
            if (++n >= 2) {
                running = false;
                root.say("covered");
            }
        }
    }

    Timer {
        id: holding
        interval: 250
        onTriggered: {
            if (root.busy && root.shown && root.held)
                root.go();
        }
    }

    function go() {
        held = false;
        holding.stop();
        log("moves");
        run.restart();
        shade.restart();
        if (big)
            square.restart();
    }

    NumberAnimation {
        id: run
        target: root
        property: "t"
        to: root.big ? 1 : 0
        duration: root.time
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.25, 0, 0, 1, 1, 1]
        onFinished: {
            root.reveal();
            root.settle();
        }
    }

    NumberAnimation {
        id: shade
        target: root
        property: "dark"
        to: root.big ? 1 : 0
        duration: root.big ? 165 : 230
        easing.type: Easing.InOutQuad
        onFinished: {
            root.settle();
        }
    }

    NumberAnimation {
        id: square
        target: root
        property: "corners"
        to: 0
        duration: 80
        easing.type: Easing.OutCubic
    }

    NumberAnimation {
        id: out
        target: root
        property: "gone"
        to: 1
        duration: 80
        easing.type: Easing.InOutQuad
        onFinished: root.close()
    }

    NumberAnimation {
        id: rise
        target: root
        property: "lift"
        to: 1
        duration: 80
        easing.type: Easing.OutCubic
    }

    function reveal() {
        if (busy && shown && !big && fromFull && !isFull && !run.running && lift === 0) {
            log("reveal");
            rise.start();
        }
    }

    function settle() {
        if (!busy || over || !shown || held || !ready || landing || run.running || shade.running)
            return;
        landing = true;
        fallback = big ? 2 : 0;
        say("locked");
    }

    // Hyprland's own animation would move only the window's edges: the page in it changes size
    // at once. So it stays out of this one, and of no other.
    property string stilled: ""

    function still(on) {
        if (on)
            stilled = win.address;
        if (stilled)
            Hyprland.dispatch(`hl.dsp.window.set_prop({ prop = "no_anim", `
                + `value = "${on ? "1" : "unset"}", window = "address:${stilled}" })`);
        if (!on)
            stilled = "";
    }

    function close() {
        log("close");
        still(false);
        guard.stop();
        soon.stop();
        holding.stop();
        run.stop();
        shade.stop();
        square.stop();
        rise.stop();
        out.stop();
        warming.running = tellWhen.running = false;
        if (busy && gone < 1)
            say("no");
        busy = shown = landing = warm = false;
        view.captureSource = null;
        if (!big && gone === 1)
            page.captureSource = null;
        unmap.restart();
        sweep.restart();
    }

    // The graphics driver keeps what was given back for the next time, until something is given
    // back a while later: this is that.
    Timer {
        id: sweep
        interval: 2200
        onTriggered: {
            if (root.busy)
                return;
            if (view2.captureSource) {
                view2.captureSource = null;
                restart();
            } else
                view3.captureSource = null;
        }
    }

    Timer {
        id: unmap
        interval: 50
        onTriggered: {
            if (!root.busy)
                root.mapped = false;
        }
    }

    // Too slow to begin: fullscreen goes the plain way at once. The page does not decide this, or
    // it would do so when the movement has just begun.
    Timer {
        id: soon
        interval: 900
        onTriggered: {
            if (root.busy && !root.shown) {
                root.log("too slow");
                root.close();
            }
        }
    }

    Timer {
        id: guard
        interval: 4500 // longer than the page itself waits for a slow website
        onTriggered: root.close()
    }

    PanelWindow {
        id: panel
        visible: root.mapped
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "smooth-fullscreen"
        color: "transparent"
        mask: Region {}
        Item {
            visible: root.busy
            width: panel.width
            height: panel.height
            Film {
                id: view
            }
        }
        Item {
            visible: root.busy
            width: panel.width
            height: panel.height
            Film {
                id: view2
            }
        }
        Item {
            visible: root.busy
            width: panel.width
            height: panel.height
            Film {
                id: view3
            }
        }
        FrameAnimation {
            id: rota
            property int n: 0
            // For how many pictures all films have had the size the window ends with: none gets lost any more.
            property int steady: 0
            readonly property rect endWin: root.big ? Qt.rect(0, 0, panel.width, panel.height) : root.homeWin
            readonly property size end: Qt.size(endWin.width * root.sc, endWin.height * root.sc)
            readonly property var films: [view, view2, view3]
            function arrived(film) {
                const is = film.sourceSize;
                const near = Math.abs(is.width - end.width) < 1.5 && Math.abs(is.height - end.height) < 1.5;
                return film.hasContent && near;
            }
            running: root.busy && !root.over
            onTriggered: {
                n = (n + 1) % 3;
                steady = root.isFull === root.big && films.every(arrived) ? steady + 1 : 0;
                for (const film of films)
                    film.look();
                if (films[n].hasContent)
                    films[n].captureFrame();
            }
        }
        Filmed {
            id: filmed
            film: view
        }
        Filmed {
            id: filmed2
            film: view2
        }
        Filmed {
            id: filmed3
            film: view3
        }
        // The last good picture, for when a film has none.
        Pick {
            id: memory
            visible: root.busy
            width: panel.width
            height: panel.height
        }
        // It is needed while the window changes, and then shows the video as it was before.
        ShaderEffectSource {
            id: kept
            visible: false
            sourceItem: root.busy ? memory : null
            hideSource: true
            recursive: true
            live: !root.over && (!root.shown || rota.steady < 8)
            smooth: true
            textureSize: root.turned || !root.big ? Qt.size(panel.width * root.sc, panel.height * root.sc)
                : Qt.size(Math.ceil(root.r0.z), Math.ceil(root.r0.w))
        }

        Item {
            anchors.fill: parent
            opacity: root.shown ? 1 - root.gone : root.warm ? 0.004 : 0
            layer.enabled: root.gone > 0
            // The picture of the screen, on black that it sinks into. Neither is drawn once it cannot be seen.
            Rectangle {
                anchors.fill: parent
                color: "black"
                visible: root.lift === 0 && !root.covering
            }
            ScreencopyView {
                id: page
                anchors.fill: parent
                paintCursor: false
                visible: root.dark < 1 && root.lift < 1
                opacity: (1 - root.dark) * (1 - root.lift)
                scale: 1 - root.depth * root.t
                onHasContentChanged: {
                    if (hasContent) {
                        root.log("page picture");
                        root.begin();
                    }
                }
            }
            ShaderEffectSource {
                visible: root.lift > 0
                x: root.homeWin.x
                y: root.homeWin.y
                width: root.homeWin.width
                height: root.homeWin.height
                sourceItem: page
                sourceRect: root.homeWin
            }
            RectangularShadow {
                anchors.fill: vid
                visible: root.shown && root.t > 0 && root.dark < 1
                radius: vid.radius
                blur: 60
                offset.y: 14
                color: "black"
                opacity: 0.6 * Math.min(1, 6 * root.t) * (1 - root.dark)
            }
            Pick {
                id: vid
                visible: root.shown || root.warm
                still: root.over
                radius: root.fromFull ? root.radius * (1 - root.t)
                    : root.radius * root.corners * width / Math.max(1, root.home.width)
                x: root.home.x + (root.full.x - root.home.x) * root.t
                y: root.home.y + (root.full.y - root.home.y) * root.t
                width: root.home.width + (root.full.width - root.home.width) * root.t
                height: root.home.height + (root.full.height - root.home.height) * root.t
            }
        }
    }

    // The browser's window, its video cut out of it. A film asks for its next picture only when
    // it has drawn the last, and so gets every other one: three take turns, see pick.frag.
    component Film: ScreencopyView {
        function start() {
            captureSource = null;
            captureSource = root.filming;
        }
        live: false
        paintCursor: false
        width: Math.max(1, sourceSize.width) / root.sc
        height: Math.max(1, sourceSize.height) / root.sc
        onHasContentChanged: {
            root.log(hasContent ? "film " + sourceSize.width + "x" + sourceSize.height : "lost");
            if (hasContent)
                root.begin();
        }
        // A window that changes its size ends the film: ask again until there is one.
        property int blank: 0
        function look() {
            if (hasContent || !root.filming)
                blank = 0;
            else if (++blank >= 3) {
                blank = 0;
                start();
            }
        }
    }

    // As large as the screen all the time: a new one for each size the window has on its way costs memory.
    component Filmed: ShaderEffectSource {
        property Item film
        sourceItem: root.busy ? film.parent : null
        hideSource: true
        visible: false
        textureSize: Qt.size(panel.width * root.sc, panel.height * root.sc)
    }

    component Pick: ShaderEffect {
        blending: radius > 0 || !root.shown
        property real radius: 0
        property size size: Qt.size(width, height)
        property var filmA: root.busy ? filmed : null
        property var filmB: root.busy ? filmed2 : null
        property var filmC: root.busy ? filmed3 : null
        property real turn: (rota.n + 1) % 3 // asked two turns ago
        property var before: root.busy ? kept : null
        property bool still: false // only the picture before
        property real cell: 4 * (root.homeView ? root.homeView.dpr : 1)
        property real fallback: root.fallback
        // of each film, or nothing while it has none
        function sizeOf(film) {
            const on = root.busy && !still && film.hasContent;
            return on ? Qt.size(film.sourceSize.width, film.sourceSize.height) : Qt.size(0, 0);
        }
        property size sizeA: sizeOf(view)
        property size sizeB: sizeOf(view2)
        property size sizeC: sizeOf(view3)
        property size homeSize: Qt.size(root.homeWin.width * root.sc, root.homeWin.height * root.sc)
        property size fullSize: Qt.size(panel.width * root.sc, panel.height * root.sc)
        property vector4d r0: root.r0
        property vector4d r1: root.r1
        property vector4d r2: root.r2
        vertexShader: Qt.resolvedUrl("pick.vert.qsb")
        fragmentShader: Qt.resolvedUrl("pick.frag.qsb")
    }
}
