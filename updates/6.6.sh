#!/usr/bin/bash
# eshOS 6.6
# - YouTube and Twitch videos grow to fullscreen and back in one movement. Restart Zen, then reload open video tabs.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/shell/plugins/smooth-fullscreen/Fullscreen.qml
put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/Fullscreen.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// Listens for a browser. Only while one has a YouTube or Twitch video to talk about is
// Movement.qml there: its window keeps a few hundred MB of pictures in the GPU.
Item {
    id: root

    // Lets the browsers reach this plugin, and tells Hyprland to leave their fullscreen to it (see setup).
    // A reload of Hyprland's settings forgets the second.
    readonly property string folder: Qt.resolvedUrl(".").toString().replace("file://", "").replace(/\/$/, "")
    Process {
        id: setup
        command: ["bash", root.folder + "/setup"]
        running: true
    }
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "configreloaded")
                setup.running = true;
        }
    }

    // One connection for each browser: see host.py.
    property var browsers: []

    SocketServer {
        active: true
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/smooth-fullscreen.sock"
        handler: Socket {
            id: browser
            property int pid: 0 // of the browser at the other end
            property string rest: ""
            // Everything is small and plain ASCII (see host.py). Pieces as they come: a parser
            // that waits for the end of a line would keep all of one that has none.
            parser: SplitParser {
                splitMarker: ""
                onRead: data => {
                    if (!browser.connected)
                        return;
                    const lines = (browser.rest + data).split("\n");
                    browser.rest = lines.pop();
                    if (browser.rest.length > root.longest || lines.some(line => line.length > root.longest)) {
                        browser.rest = "";
                        browser.connected = false;
                        return;
                    }
                    for (const line of lines)
                        root.hear(browser, line);
                }
            }
            onConnectedChanged: root.count(browser, connected)
            Component.onCompleted: root.count(browser, connected)
            Component.onDestruction: root.count(browser, false)
        }
    }

    readonly property int longest: 2048
    readonly property int most: 8 // browsers at a time

    function hear(browser, line) {
        let message;
        try {
            message = JSON.parse(line);
        } catch (e) {
            return;
        }
        if (typeof message !== "object" || message === null)
            return;
        if (!browser.pid)
            browser.pid = Number.isInteger(message.browser) ? message.browser : -1;
        else
            movement.item?.hear(message, browser);
    }

    function count(browser, connected) {
        const others = browsers.filter(one => one !== browser);
        if (connected && others.length >= most) {
            browser.connected = false;
            return;
        }
        browsers = connected ? [...others, browser] : others;
        if (!connected && movement.item?.client === browser)
            movement.item.client = null;
        load();
    }

    // A movement under way finishes first: taking its window down in the middle crashes the shell.
    function load() {
        movement.active = browsers.length > 0 || (movement.item?.mapped ?? false);
    }

    Loader {
        id: movement
        active: false
        source: "Movement.qml"
    }
    Connections {
        target: movement.item
        function onMappedChanged() {
            Qt.callLater(root.load);
        }
    }
}
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/LICENSE
put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/LICENSE <<'ESHOS_FILE'
MIT License

Copyright (c) 2026 beyondDREADFUL

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/Movement.qml
put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/Movement.qml <<'ESHOS_FILE'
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
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/README.md
put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/README.md <<'ESHOS_FILE'
# Smooth Fullscreen

Videos grow to fullscreen and back in one movement, on any website.
Based on https://github.com/beyondDREADFUL/omarchy-smooth-fullscreen 1.3.1
(commit 53e22f9) by beyondDREADFUL, MIT. The desktop part is unchanged.

The add-on in `browser/` is changed for eshOS (1.4.0): every website, players in
frames and web components, and plain fullscreen when the page is not showing one
video (a call, a game).

Chromium-based browsers: load `browser/extension` unpacked.

Zen and Firefox: `smooth-fullscreen-firefox.xpi` is still the author's signed
1.3.1, for YouTube and Twitch only. To ship 1.4.0, have Mozilla sign a zip of
`browser/extension/*.js` with `browser/manifest-firefox.json` as its
`manifest.json`, replace the xpi, and change the add-on ID in `setup` and in the
two `policies.json` files to `smooth-fullscreen@eshos`.
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/browser/extension/bridge.js
put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/browser/extension/bridge.js <<'ESHOS_FILE'
// Between the page and the desktop. A page can say anything here, so only what the desktop
// needs goes on, checked, and a video goes in only for someone who has just pressed something.
(() => {
  const api = globalThis.browser ?? globalThis.chrome;
  const ASK = "smooth-fullscreen-page";
  const TOLD = "smooth-fullscreen-desk";
  const OPS = ["enter", "leave", "away", "cancel", "move", "track", "ready", "clean"];
  let port = null;
  // Only what has happened: the page is not told what else the desktop says, like the size of the
  // screen, which the browser may hide from it.
  const told = ({ op }) =>
    document.dispatchEvent(new CustomEvent(TOLD, { detail: JSON.stringify({ op }) }));
  function connect() {
    if (port) return port;
    port = api.runtime.connect();
    port.onMessage.addListener(told);
    port.onDisconnect.addListener(() => {
      port = null;
      told({ op: "no" });
    });
    return port;
  }
  const number = (value) => typeof value === "number" && Math.abs(value) < 1e5; // nor NaN
  // Where the page begins in the window: Zen has its tabs beside it. Only Firefox and its kin tell;
  // without it the desktop takes the page to be in the middle, at the bottom.
  const place = () => {
    const at = [window.mozInnerScreenX - window.screenX, window.mozInnerScreenY - window.screenY];
    return at.every(number) ? { at } : {};
  };
  // The message as the desktop knows it, or null.
  function read(text) {
    let from;
    try {
      from = JSON.parse(text);
    } catch {
      return null;
    }
    if (!OPS.includes(from?.op)) return null;
    const message = { op: from.op };
    if (from.op !== "enter" && from.op !== "leave") return message;
    if (from.turn) return { ...message, turn: true };
    const { x, y, width, height } = from.box ?? {};
    if (![x, y, width, height].every(number)) return null;
    return {
      ...message,
      box: { x, y, width, height },
      radius: number(from.radius) ? from.radius : 0,
      ...(from.hold === true ? { hold: true } : {}),
      // A video in a frame says where the top page is.
      inner: from.frame?.inner?.every?.(number) ? from.frame.inner.slice(0, 2) : [innerWidth, innerHeight],
      dpr: devicePixelRatio,
      ...(from.frame ? (from.frame.at?.every?.(number) ? { at: from.frame.at.slice(0, 2) } : {}) : place()),
    };
  }
  document.addEventListener(ASK, (event) => {
    const message = read(event.detail);
    if (!message) return told({ op: "no" });
    if (message.op === "enter" && !message.turn) {
      if (!document.hasFocus() || !navigator.userActivation.isActive) return told({ op: "no" });
      navigator.keyboard?.lock?.(["Escape"]).catch(() => {});
    }
    try {
      connect().postMessage(message);
    } catch {
      told({ op: "no" });
    }
  });
  // Ready before it is needed, but only on pages that play something.
  // Not for every small clip on a page.
  let greeted = false;
  addEventListener(
    "playing",
    (event) => {
      const video = event.target;
      if (greeted || !(video?.clientWidth >= 300 && video.clientHeight >= 160)) return;
      greeted = true;
      try {
        connect().postMessage({ op: "hello" });
      } catch {}
    },
    { capture: true },
  );
})();
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/browser/extension/fullscreen.js
put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/browser/extension/fullscreen.js <<'ESHOS_FILE'
// A video goes in and out of fullscreen in one even movement, and plays on all the way.
//
// Three things would stop it: the website, which lays itself out again for the new size
// (YouTube needs about 0.1 s for that), the browser's window, which changes in one jump, and
// the video's place in the page, which changes with both. So:
//  - the video is lifted out of the page, into the browser's top layer, where only the
//    stylesheet below decides its place: home in the window, or all of the screen;
//  - the website hears of the switch a moment later (`holding`);
//  - the desktop (the smooth-fullscreen plugin of the shell) films the window, finds the
//    video in it by a small marker, and draws the movement above everything.
// Without the desktop's part, fullscreen works as it always did.
(() => {
  "use strict";
  const FADE = 50; // ms in which the player's buttons go
  const BACK = 140; // and come back
  const LAG = 45; // ms the desktop's film is behind
  const REST = 300; // ms from the start in which the website is left alone, so that it does its work under a video that has nearly landed
  const ASK = "smooth-fullscreen-page";
  const TOLD = "smooth-fullscreen-desk";
  const request = Element.prototype.requestFullscreen;
  const exit = Document.prototype.exitFullscreen;
  const measure = Element.prototype.getBoundingClientRect;
  const rectOf = (node) => measure.call(node);
  const nextFrame = window.requestAnimationFrame.bind(window);
  const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
  // The next one, or a moment later if the browser draws none of a page that is covered.
  const frame = () =>
    new Promise((done) => {
      nextFrame(done);
      setTimeout(done, 100);
    });
  const frames = async (n) => {
    while (n--) await frame();
  };
  const tell = (message) => document.dispatchEvent(new CustomEvent(ASK, { detail: JSON.stringify(message) }));
  const note = (what) => window.__log?.push([Date.now(), what]); // only a test has it
  const lessMotion = () => matchMedia("(prefers-reduced-motion: reduce)").matches;

  const waits = new Map(); // what the desktop is to say next
  let desktop = false; // the desktop is with us
  let astray = false; // the window came back in another place: no use in waiting
  // Ask for the answer before the question: a "no" may come at once.
  // Only time in which the page is awake counts: a busy one hears late what was said in time.
  const answer = (op, ms) =>
    new Promise((done) => {
      const stop = performance.now() + 3 * ms;
      let left = ms;
      const tick = setInterval(() => {
        left -= 50;
        if (left <= 0 || performance.now() > stop) end(false);
      }, 50);
      const end = (yes) => {
        clearInterval(tick);
        done(yes);
      };
      waits.set(op, end);
    });
  document.addEventListener(TOLD, (event) => {
    const { op } = JSON.parse(event.detail);
    if (op === "no") {
      desktop = false;
      for (const done of waits.values()) done(false);
    } else if (op === "moved") astray = true;
    else waits.get(op)?.(true);
  });

  // ---- What the website may not hear yet.
  const element = Object.getOwnPropertyDescriptor(Document.prototype, "fullscreenElement").get;
  const full = () => element.call(document);
  let holding = false;
  let believed; // the fullscreen element it still believes in meanwhile
  const toTell = new Map(); // what it is told afterwards
  const toMeasure = new Map(); // and what it has to measure again
  for (const name of [
    "fullscreenElement",
    "webkitFullscreenElement",
    "webkitCurrentFullScreenElement",
    "mozFullScreenElement",
  ])
    if (name in Document.prototype)
      Object.defineProperty(Document.prototype, name, {
        configurable: true,
        enumerable: true,
        get() {
          return this === document && holding ? believed : element.call(this);
        },
      });
  for (const name of ["webkitIsFullScreen", "mozFullScreen"])
    if (name in Document.prototype)
      Object.defineProperty(Document.prototype, name, {
        configurable: true,
        enumerable: true,
        get() {
          return !!this.fullscreenElement;
        },
      });
  const keepBack = (key, target, make) => (event) => {
    if (!holding || !event.isTrusted) return;
    event.stopImmediatePropagation();
    toTell.set(key, () => target.dispatchEvent(make(event)));
  };
  addEventListener(
    "resize",
    keepBack("window", window, () => new Event("resize")),
    true,
  );
  if (window.visualViewport)
    visualViewport.addEventListener(
      "resize",
      keepBack("viewport", visualViewport, () => new Event("resize")),
      true,
    );
  for (const type of ["fullscreenchange", "webkitfullscreenchange", "mozfullscreenchange"])
    addEventListener(
      type,
      (event) => {
        if (event.isTrusted && type === "fullscreenchange") {
          note("FS" + !!full());
          if (lifted) raise(); // what goes to fullscreen comes above it
          if (running && askedFor !== null && !!full() !== askedFor) {
            // not our doing: a new window took its place
            want = askedFor = !!full();
            tell({ op: "cancel" });
          } else if (!full() && !running) home = null; // out by the browser itself
        }
        if (!holding || !event.isTrusted) return;
        event.stopImmediatePropagation();
        const at = event.target;
        toTell.set(type, () => at.dispatchEvent(new Event(type, { bubbles: true, composed: true })));
      },
      true,
    );
  const Watcher = window.ResizeObserver;
  window.ResizeObserver = class ResizeObserver extends Watcher {
    #how = new WeakMap();
    constructor(call) {
      super((entries, me) => {
        if (!holding) return call.call(me, entries, me);
        if (!toMeasure.has(me)) toMeasure.set(me, new Set());
        for (const one of entries) toMeasure.get(me).add(one.target);
      });
    }
    observe(node, how) {
      this.#how.set(node, how);
      return super.observe(node, how);
    }
    unobserve(node) {
      toMeasure.get(this)?.delete(node);
      return super.unobserve(node);
    }
    disconnect() {
      toMeasure.delete(this);
      return super.disconnect();
    }
    static again(me, node) {
      if (!node.isConnected) return;
      Watcher.prototype.unobserve.call(me, node);
      Watcher.prototype.observe.call(me, node, me.#how.get(node));
    }
  };
  const again = window.ResizeObserver.again;
  delete window.ResizeObserver.again;
  // Only while the website listens: a list with a listener is kept by the browser for good.
  const List = MediaQueryList.prototype;
  const heard = new WeakMap();
  const add = EventTarget.prototype.addEventListener;
  const remove = EventTarget.prototype.removeEventListener;
  const wrapped = (list, call) => {
    if (!heard.has(list)) heard.set(list, new Map());
    const mine = heard.get(list);
    if (!mine.has(call))
      mine.set(call, function (event) {
        const pass = (one) => (typeof call === "function" ? call.call(list, one) : call.handleEvent(one));
        if (!holding || !event.isTrusted) return pass(event);
        toTell.set(mine.get(call), () => {
          if (mine.has(call))
            pass(new MediaQueryListEvent("change", { matches: list.matches, media: list.media }));
        });
      });
    return mine.get(call);
  };
  List.addEventListener = function addEventListener(type, call, how) {
    return add.call(this, type, type === "change" && call ? wrapped(this, call) : call, how);
  };
  List.removeEventListener = function removeEventListener(type, call, how) {
    const mine = type === "change" && heard.get(this);
    const one = mine && mine.get(call);
    if (one) mine.delete(call);
    return remove.call(this, type, one || call, how);
  };
  List.addListener = function addListener(call) {
    if (call) this.addEventListener("change", call);
  };
  List.removeListener = function removeListener(call) {
    if (call) this.removeEventListener("change", call);
  };
  const hold = () => {
    believed = full();
    holding = true;
  };
  // One after the other, as the browser itself does it, with room for the website's promises between.
  async function letGo() {
    if (!holding) return;
    holding = false;
    believed = undefined;
    const all = [
      ...toTell.values(),
      ...[...toMeasure].map(([me, nodes]) => () => {
        for (const node of nodes) again(me, node);
      }),
    ];
    toTell.clear();
    toMeasure.clear();
    for (const one of all) {
      try {
        one();
      } catch (error) {
        console.error(error);
      }
      await null;
    }
    note("told " + all.length);
  }

  // ---- The video, above its page.
  const liftSheet = new CSSStyleSheet();
  const mark = document.createElement("div");
  mark.setAttribute("popover", "manual");
  let lifted = null; // the video, while it is lifted
  let liftRoot = document; // and the document or component it is in
  function lift(video, to, marked) {
    const r = home.rect;
    const b = home.box;
    // Fullscreen, as large as fits.
    const w = `min(100vw, 100vh * ${b.width / b.height})`;
    const h = `min(100vh, 100vw * ${b.height / b.width})`;
    liftSheet.replaceSync(`
      [data-sf-up] { position: fixed !important; inset: auto !important; left: ${r.x}px !important; top: ${r.y}px !important; width: ${r.width}px !important; height: ${r.height}px !important;
        margin: 0 !important; border: 0 !important; padding: 0 !important; max-width: none !important; max-height: none !important; min-width: 0 !important; min-height: 0 !important;
        transform: none !important; translate: none !important; scale: none !important; object-fit: contain !important; display: block !important; opacity: 1 !important; visibility: visible !important;
        background: #000 !important; overflow: clip !important; transition: none !important; border-radius: 0 !important; pointer-events: none !important }
      [data-sf-mark] { position: fixed !important; inset: auto !important; margin: 0 !important; border: 0 !important; padding: 0 !important; width: 12px !important; height: 4px !important;
        left: ${b.x}px !important; top: ${b.y}px !important; overflow: clip; display: block; background: linear-gradient(90deg, #0f0 4px, #00f 4px, #00f 8px, #f00 8px) !important; pointer-events: none !important }
      @media (min-width: ${screen.width - 2}px) and (min-height: ${screen.height - 2}px) {
        :root, body { scrollbar-width: none !important }
        ${up ? `[data-sf-up=home] { left: ${r.x + up.x}px !important; top: ${r.y + up.y}px !important } [data-sf-mark=home] { left: ${b.x + up.x}px !important; top: ${b.y + up.y}px !important }` : ""}
        [data-sf-up=full] { left: 0 !important; top: 0 !important; width: 100vw !important; height: 100vh !important }
        [data-sf-mark=full] { left: calc((100vw - ${w}) / 2) !important; top: calc((100vh - ${h}) / 2) !important } }`);
    liftRoot = video.getRootNode();
    sheetIn(document, liftSheet);
    sheetIn(liftRoot, liftSheet);
    lifted = video;
    video.setAttribute("popover", "manual");
    if (marked) document.body.append(mark);
    moveTo(to);
  }
  function moveTo(to, marked) {
    if (marked && !mark.isConnected) document.body.append(mark);
    lifted.setAttribute("data-sf-up", to);
    mark.setAttribute("data-sf-mark", to);
    raise();
  }
  function raise() {
    for (const one of [lifted, mark])
      if (one.isConnected)
        try {
          if (one.matches(":popover-open")) one.hidePopover();
          one.showPopover();
        } catch (error) {
          note("raise " + error.message);
        }
  }
  function drop() {
    if (!lifted) return;
    const video = lifted;
    lifted = null;
    // The marker stays until the cover goes: by it the desktop knows which picture is next.
    try {
      video.hidePopover();
    } catch {}
    video.removeAttribute("popover");
    video.removeAttribute("data-sf-up");
    note("dropped");
  }
  function wipe() {
    try {
      mark.hidePopover();
    } catch {}
    mark.remove();
    sheetOut(document, liftSheet);
    sheetOut(liftRoot, liftSheet);
  }

  // Twitch makes its player as large as the window at the press, before there is a fullscreen
  // and before the desktop has covered it. It stays where it is until the video is lifted.
  const pinSheet = new CSSStyleSheet();
  function pinTwitch(video) {
    const box = video.closest(".persistent-player");
    if (!box) return;
    const r = rectOf(box);
    const z = getComputedStyle(box).zIndex;
    pinSheet.replaceSync(
      `.persistent-player { position: fixed !important; inset: auto !important; left: ${r.x}px !important; top: ${r.y}px !important; width: ${r.width}px !important; height: ${r.height}px !important; max-height: none !important; z-index: ${z} !important; transform: none !important; transition: none !important }`,
    );
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, pinSheet];
  }
  const unpinTwitch = () => {
    if (document.adoptedStyleSheets.includes(pinSheet))
      document.adoptedStyleSheets = document.adoptedStyleSheets.filter((one) => one !== pinSheet);
  };

  // ---- A video in a frame. The pages around it keep the frame's place, lift it over
  // everything of theirs, move it with the video and hold back their own events.
  const FRAME = "smooth-fullscreen-frame";
  const framed = window !== window.parent;
  const frameSheet = new CSSStyleSheet();
  let child = null; // the lifted frame: its element, window, place and root
  let up = null; // what this frame knows of its place in the top page
  // Every element of one kind, also inside open web components.
  function deep(root, selector, found = [], depth = 0) {
    if (root.matches?.(selector)) found.push(root);
    if (root.shadowRoot && depth < 8) deep(root.shadowRoot, selector, found, depth + 1);
    for (const node of root.querySelectorAll("*")) {
      if (node.matches(selector)) found.push(node);
      if (node.shadowRoot && depth < 8) deep(node.shadowRoot, selector, found, depth + 1);
    }
    return found;
  }
  const calls = new Map();
  let called = 0;
  // Asks the page around this one; null if it does not answer.
  function outer(op, ms = 600) {
    return new Promise((done) => {
      const id = `${Date.now()}.${++called}`;
      const end = (value) => {
        clearTimeout(timer);
        calls.delete(id);
        done(value);
      };
      const timer = setTimeout(end, ms, null);
      calls.set(id, end);
      window.parent.postMessage({ [FRAME]: op, id }, "*");
    });
  }
  const sheetIn = (root, sheet) => {
    if (!root.adoptedStyleSheets.includes(sheet)) root.adoptedStyleSheets = [...root.adoptedStyleSheets, sheet];
  };
  const sheetOut = (root, sheet) => {
    if (root.adoptedStyleSheets.includes(sheet))
      root.adoptedStyleSheets = root.adoptedStyleSheets.filter((one) => one !== sheet);
  };
  // Puts the frame where it is wanted, over everything. Not as a popover, as the video is:
  // making a frame one, or ending that, while it is fullscreen freezes Chromium. So it is
  // laid there by style, and what is around it may not clip it, move it or cover it.
  function placeFrame(to) {
    const r = child.rect;
    const place =
      to === "full"
        ? "left: 0 !important; top: 0 !important; width: 100vw !important; height: 100vh !important"
        : `left: ${r.x}px !important; top: ${r.y}px !important; width: ${r.width}px !important; height: ${r.height}px !important`;
    frameSheet.replaceSync(
      `[data-sf-frame] { position: fixed !important; inset: auto !important; ${place}; z-index: 2147483647 !important; margin: 0 !important; max-width: none !important; max-height: none !important; min-width: 0 !important; min-height: 0 !important; transform: none !important; translate: none !important; scale: none !important; transition: none !important; opacity: 1 !important; visibility: visible !important }
      [data-sf-around] { z-index: 2147483647 !important; transform: none !important; translate: none !important; scale: none !important; filter: none !important; backdrop-filter: none !important; perspective: none !important; contain: none !important; container-type: normal !important; will-change: auto !important; clip-path: none !important; mask: none !important; opacity: 1 !important; transition: none !important; animation: none !important }`,
    );
    child.node.setAttribute("data-sf-frame", "");
    sheetIn(child.node.getRootNode(), frameSheet);
    for (let at = child.node.parentNode; at && at !== document; at = at.parentNode || at.host)
      if (at instanceof Element && at !== document.body && at !== document.documentElement) {
        at.setAttribute("data-sf-around", "");
        sheetIn(at.getRootNode(), frameSheet);
        child.around.add(at);
      }
  }
  function dropFrame() {
    if (!child) return;
    const { node, around, timer } = child;
    clearTimeout(timer);
    child = null;
    node.removeAttribute("data-sf-frame");
    sheetOut(node.getRootNode(), frameSheet);
    for (const one of around) {
      one.removeAttribute("data-sf-around");
      sheetOut(one.getRootNode(), frameSheet);
    }
  }
  // What a frame inside this page asks for.
  async function serve(op, source) {
    if (op === "where") {
      const node = child?.source === source ? child.node : deep(document, "iframe").find((one) => one.contentWindow === source);
      if (!node || node.hasAttribute("popover")) return null;
      // Only a frame the page lets go fullscreen, and only just after a press: else any
      // advertisement could have itself laid over the page.
      if (!(node.allowFullscreen || /fullscreen/.test(node.allow)) || !navigator.userActivation.isActive)
        return null;
      const r = child?.node === node ? child.rect : rectOf(node);
      if (!inSight(r)) return null;
      const s = getComputedStyle(node);
      // Borders and padding would have to shrink with it: leave such a frame alone.
      for (const side of ["Left", "Top", "Right", "Bottom"])
        if (parseFloat(s[`border${side}Width`]) || parseFloat(s[`padding${side}`])) return null;
      const around = framed ? await outer("where") : null;
      if (framed && !around) return null;
      const top = around || {
        x: 0,
        y: 0,
        inner: [innerWidth, innerHeight],
        ...(window.mozInnerScreenX === undefined
          ? {}
          : { at: [window.mozInnerScreenX - window.screenX, window.mozInnerScreenY - window.screenY] }),
      };
      if (child && child.node !== node) dropFrame();
      child = { node, source, rect: r, around: child?.around ?? new Set() };
      return { x: top.x + r.x, y: top.y + r.y, inner: top.inner, at: top.at };
    }
    if (child?.source !== source) return null;
    if (op === "home" || op === "full") {
      placeFrame(op);
    } else if (op === "hold") {
      hold();
      // Should the frame go away meanwhile, the page gets its own back.
      clearTimeout(child.timer);
      child.timer = setTimeout(() => {
        letGo();
        dropFrame();
      }, 5000);
    } else if (op === "release") {
      clearTimeout(child.timer);
      await letGo();
    }
    else if (op === "drop") dropFrame();
    if (framed) await outer(op);
    return true;
  }
  addEventListener("message", (event) => {
    const data = event.data;
    if (!data || typeof data !== "object" || !data[FRAME]) return;
    event.stopImmediatePropagation(); // not for the website
    if (data[FRAME] === "reply") {
      if (event.source === window.parent) calls.get(data.id)?.(data.value);
      return;
    }
    const source = event.source;
    if (!source || source === window) return;
    serve(data[FRAME], source).then(
      (value) => source.postMessage({ [FRAME]: "reply", id: data.id, value }, "*"),
      (error) => note("frame " + error.message),
    );
  });
  const around = (op) => (up ? outer(op) : Promise.resolve());

  // ---- Where things are.
  // The picture itself, without the bars beside it.
  function picture(video) {
    const r = rectOf(video);
    const shape = video.videoWidth / video.videoHeight || r.width / r.height;
    const width = Math.min(r.width, r.height * shape);
    const height = width / shape;
    return { x: r.x + (r.width - width) / 2, y: r.y + (r.height - height) / 2, width, height };
  }
  function videoIn(root) {
    let best = null;
    let most = 100 * 100;
    for (const one of deep(root, "video")) {
      const r = rectOf(one);
      const size = r.width * r.height;
      if (size > most) {
        most = size;
        best = one;
      }
    }
    return best;
  }
  // The part of the page that is the player: a website may take the whole page into fullscreen.
  function partOf(player, video) {
    const most = rectOf(video).height * 1.15;
    let part = video;
    for (let at = video; at; at = at.parentElement) {
      if (rectOf(at).height > most) break;
      part = at;
      if (at === player) break;
    }
    return part;
  }
  function corner(video) {
    // the radius, wherever the site has put it
    for (let at = video, n = 0; at && n < 6; at = at.parentElement, n++) {
      const r = parseFloat(getComputedStyle(at).borderTopLeftRadius);
      if (r) return Math.min(r, 40);
    }
    return 0;
  }
  const shape = (video) => video.videoWidth / video.videoHeight || 0; // 0: not known yet
  const siteOf = (video) => video.closest(".html5-video-player") || video.parentElement;
  const boxOf = (video) => (shape(video) ? picture(video) : rectOf(siteOf(video))); // not loaded yet: YouTube keeps it outside the player
  // The desktop films the window: it can't show what is scrolled out of it.
  const inSight = (r) =>
    r.x > -2 && r.y > -2 && r.x + r.width < innerWidth + 2 && r.y + r.height < innerHeight + 2;
  // Can it be lifted? Not one that is a popover already, nor inside a web component, where the stylesheet does not reach.
  // And on Twitch not while the channel is off: a banner is shown over an empty video.
  const fits = (player, video) =>
    video &&
    (shape(video) || !video.closest(".persistent-player")) &&
    video !== player &&
    !video.hasAttribute("popover") &&
    "showPopover" in video;

  // Something of the page, not of the player, lies over the video: Twitch's chat and messages do.
  function hidden(video) {
    const b = home.box;
    const over = (x, y) => {
      const top = document.elementFromPoint(b.x + b.width * x, b.y + b.height * y);
      if (!top || home.part.contains(top)) return false;
      for (let at = video; at; at = at.parentNode || at.host) if (at === top) return false;
      return true;
    };
    return [0.05, 0.3, 0.5, 0.7, 0.95].some((x) => [0.1, 0.5, 0.9].some((y) => over(x, y)));
  }

  // ---- The player's buttons are out of sight while the video moves.
  const veiled = [];
  let veiling = 0;
  function veil(video) {
    const mine = ++veiling;
    const hide = (node) => {
      const now = getComputedStyle(node).opacity;
      for (const own of node.getAnimations())
        if (own instanceof CSSTransition && own.transitionProperty === "opacity") own.finish();
      veiled.push(node.animate([{ opacity: now }, { opacity: 0 }], { duration: FADE, fill: "both" }));
    };
    // Only in what was the player at home: in fullscreen YouTube has it in another part of the page, beside the one it returns to.
    for (let at = video; home.chain.has(at.parentElement); at = at.parentElement)
      for (const other of at.parentElement.children) if (other !== at) hide(other);
    // The label of the button just pressed is often in another part of the page.
    for (const other of document.querySelectorAll('[role="tooltip"]'))
      if (!home.part.contains(other)) hide(other);
    setTimeout(() => {
      if (mine === veiling) unveil();
    }, 8000); // never for good
  }
  function unveil() {
    veiling++;
    for (const one of veiled.splice(0)) {
      const node = one.effect.target;
      one.cancel();
      node?.animate([{ opacity: 0, offset: 0 }], { duration: BACK, easing: "ease-out" });
    }
  }
  // The website's own movements around the player (YouTube slides its top bar away) end now, out of sight.
  const atOnce = () => {
    for (const one of document.getAnimations())
      if (
        one instanceof CSSTransition &&
        one.playState === "running" &&
        !home.part.contains(one.effect.target)
      )
        one.finish();
  };

  // The browser has drawn the page at its new size.
  async function arrived(inside) {
    const stop = performance.now() + 1500;
    while (performance.now() < stop && !astray) {
      await frame();
      if (
        !!full() === inside &&
        (inside ? innerHeight >= screen.height - 2 : innerWidth === home.inner[0] && innerHeight === home.inner[1])
      )
        break;
    }
    if (!astray) await frames(2);
    note("arrived");
  }
  // The website is done when its own place for the video is where it was at home, or fills the
  // screen, and stays there. Some end up elsewhere: then when nothing has changed for a while.
  async function settled(video, inside) {
    const stop = performance.now() + 2500;
    const near = (a, b) => Math.abs(a - b) < 1.5;
    let last = "";
    let same = 0;
    while (performance.now() < stop && want === inside && !astray) {
      await frame();
      atOnce();
      const r = rectOf(home.site);
      const s = video.style;
      const now = [r.x, r.y, r.width, r.height, s.width, s.height, s.left, s.top].join();
      same = now === last ? same + 1 : 0;
      last = now;
      if (!!full() !== inside) continue;
      const there = inside
        ? r.width > innerWidth - 3 || r.height > innerHeight - 3
        : near(r.x, home.at.x) &&
          near(r.y, home.at.y) &&
          near(r.width, home.at.width) &&
          near(r.height, home.at.height) &&
          s.width === home.style[0] &&
          s.height === home.style[1];
      if (same >= (there ? 2 : 20)) break;
    }
    note("settled");
  }

  // ---- In and out.
  let home = null; // where the video was before it went in
  let running = null;
  let want = false;
  let pressed = 0;
  let turnable = false; // a turn midway is still possible
  let ending = false;
  let afterwards = null; // it is only being cleared away; what was asked for since
  let unaware = false; // the website has not heard yet
  let askedFor = null; // what the browser was last asked for
  // The keyboard went elsewhere: to a menu, or to another window. The desktop knows which.
  addEventListener(
    "blur",
    (event) => {
      if (event.target === window && running && desktop) {
        note("blur");
        tell({ op: "away" });
      }
    },
    true,
  );
  const gone = () => {
    if (running && desktop) {
      note("hidden");
      tell({ op: "cancel" });
    }
  };
  addEventListener("pagehide", gone, true);
  document.addEventListener(
    "visibilitychange",
    () => {
      if (document.hidden) gone();
    },
    true,
  );
  let firstKey = null; // the key that began it
  function turn(inside) {
    want = inside;
    if (turnable && desktop) say({ turn: true });
  }
  const keyNow = () =>
    window.event?.type === "keydown" && window.event.key !== "Escape" ? window.event.code : null;
  function go(inside, player, how, code = keyNow()) {
    const now = performance.now();
    const since = now - pressed;
    pressed = now;
    if (running && ending) {
      // too late to turn: straight after
      if (want === inside) return running;
      return (afterwards ||= running
        .catch(() => {})
        .then(() => {
          afterwards = null;
          return !!full() === inside ? undefined : go(inside, player, how, code);
        }));
    }
    if (running) {
      // It asks for the same thing again, as it does not know yet: a press to turn back. Not when it asks twice for one press.
      if (unaware && want === inside && since > 120) inside = !inside;
      if (want !== inside) turn(inside);
      return running;
    }
    want = inside;
    firstKey = code;
    return (running = work(player, how).finally(() => {
      running = null;
      turnable = unaware = ending = false;
      askedFor = null;
    }));
  }
  // Firefox and Zen have no navigator.keyboard.lock: there Escape comes to the page by an option of
  // the request itself. A website that uses that option for its own ends keeps the key.
  const settle = (how) => {
    if (lock) return how;
    ownLock = (how?.keyboardLock ?? "none") !== "none";
    return ownLock ? how : { ...how, keyboardLock: "browser" };
  };
  const plainly = (player, how) =>
    (askedFor = want) ? request.call(player, settle(how)) : exit.call(document);
  const say = (extra) => tell({ op: want ? "enter" : "leave", ...extra });

  // All that is needed to bring it back to where it is now.
  function remember(player, video) {
    const site = siteOf(video);
    home = {
      player,
      video,
      site,
      at: rectOf(site),
      style: [video.style.width, video.style.height],
      part: partOf(player, video),
      rect: rectOf(shape(video) ? video : site),
      box: boxOf(video),
      inner: [innerWidth, innerHeight],
      dpr: devicePixelRatio,
      shape: shape(video),
      chain: new Set(),
    };
    for (let at = video.parentElement; at && home.part.contains(at); at = at.parentElement)
      home.chain.add(at);
  }
  // It is on another screen since, or it is another video of another shape.
  const changed = (video) =>
    home.dpr !== devicePixelRatio ||
    (home.shape && shape(video) && Math.abs(shape(video) / home.shape - 1) > 0.01);
  // A call, a game or a page of many videos is not one video going to fullscreen.
  function alone(player, video) {
    if (player === video) return true;
    const big = deep(player, "video").filter((one) => {
      const r = rectOf(one);
      return r.width * r.height > 100 * 100 && getComputedStyle(one).visibility !== "hidden";
    });
    // The video is most of its player; of a whole page, a good part of what is in the window.
    const page = player === document.documentElement || player === document.body;
    const r = rectOf(player);
    const v = rectOf(video);
    const area = page ? Math.min(r.width * r.height, innerWidth * innerHeight) : r.width * r.height;
    return big.length === 1 && v.width * v.height > (page ? 0.2 : 0.4) * area;
  }
  function canMove(player, video) {
    if (lessMotion()) return false;
    if (want) return fits(player, video) && inSight(boxOf(video)) && alone(player, video);
    return video?.isConnected && !changed(video);
  }

  // Everything up to the first `await` happens in the press itself: the browser gives fullscreen
  // only to that, and Twitch changes its page right after.
  async function work(player, how) {
    const video = want ? videoIn(player) : home?.video;
    if (!canMove(player, video)) {
      home = null;
      askedFor = want;
      return want ? request.call(player, how) : exit.call(document);
    }
    if (want) {
      up = null;
      if (framed) {
        up = await outer("where");
        if (!up) return ((askedFor = want), request.call(player, settle(how)));
      }
      remember(player, video);
    }
    const began = performance.now();
    const first = want;
    note("ask");
    desktop = unaware = true;
    astray = false;
    // Above all that before it moves, still in its place. On Twitch always: its page changes already at the press.
    // The desktop covers the page at once, and holds the movement until this is drawn.
    const liftFirst = !!(want && (up || video.closest(".persistent-player") || hidden(video)));
    const covered = answer("covered", 1500);
    const b = home.box;
    say({
      box: up ? { x: b.x + up.x, y: b.y + up.y, width: b.width, height: b.height } : b,
      radius: corner(video),
      hold: liftFirst,
      ...(up ? { frame: { inner: up.inner, at: up.at } } : {}),
    });
    veil(video);
    if (want) pinTwitch(video);
    let drawn = null;
    if (liftFirst) {
      lift(video, "full", false);
      drawn = around("full").then(shown).then(() => {
        if (desktop) tell({ op: "move" });
      });
    }
    if (!(await covered)) {
      // the desktop itself gives up sooner
      giveUp();
      return plainly(player, how);
    }
    let refused = null;
    try {
      await drawn;
      if (want !== first) say({ turn: true });
      turnable = true;
      await sleep(Math.max(0, FADE - (performance.now() - began)));
      await setOff(video);
      refused = await change(player, how, video, began);
      await land();
    } finally {
      await putBack(); // whatever has happened, the page is its own again
    }
    if (refused) throw refused;
  }
  const placeNow = () => (want ? "full" : "home");
  // What was just changed is on the screen, and in the desktop's film.
  async function shown() {
    await frames(2);
    await sleep(LAG);
  }
  function giveUp() {
    around("drop");
    drop();
    wipe();
    unveil();
    unpinTwitch();
    if (desktop) tell({ op: "cancel" });
    unaware = false;
    if (!want) home = null;
  }
  // The video leaves its page, and the desktop finds it by its marker from now on.
  async function setOff(video) {
    if (lifted) moveTo(placeNow(), true);
    else lift(video, placeNow(), true);
    unpinTwitch();
    note("lifted");
    await around(placeNow());
    await shown();
    hold();
    await around("hold");
    tell({ op: "track" });
    await sleep(8);
  }
  // Browser and website change under the cover, as often as it is turned back. Says why, if the browser refused.
  async function change(player, how, video, began) {
    let refused = null;
    for (;;) {
      while (!!full() !== want) {
        const to = want;
        if (lifted.getAttribute("data-sf-up") !== placeNow()) {
          moveTo(placeNow());
          await around(placeNow());
          await shown();
          if (want !== to) continue;
        }
        note("request " + to);
        try {
          await plainly(player, how);
        } catch (error) {
          refused = error;
          want = !!full();
          if (desktop) say({ turn: true });
          break;
        }
        await arrived(to);
      }
      if (!astray) await sleep(Math.max(0, REST - (performance.now() - began)));
      if (!!full() !== want) continue;
      const to = want;
      await around("release");
      await letGo();
      unaware = false;
      await settled(video, to);
      if (want === to) return refused;
      hold();
      await around("hold");
      unaware = true;
    }
  }
  // The desktop keeps its last picture while the video goes back into its page.
  async function land() {
    turnable = false;
    ending = true;
    if (!desktop || astray) return;
    const locked = answer("locked", 1500);
    tell({ op: "ready" });
    await locked;
  }
  async function putBack() {
    turnable = false;
    ending = true;
    await around("release");
    await letGo();
    atOnce();
    drop();
    await around("drop");
    unpinTwitch();
    await frames(2);
    wipe();
    await frames(1);
    unveil();
    if (desktop) tell({ op: "clean" });
    if (!full()) home = null;
    note("end");
  }

  const define = (on, names, value) => {
    for (const name of names)
      if (name in on)
        Object.defineProperty(on, name, { value, configurable: true, writable: true, enumerable: true });
  };
  function enter(player, how) {
    return !running && full()
      ? request.call(player, settle(how))
      : go(true, running ? home?.player || player : player, how);
  }
  function leave(doc) {
    return doc === document && (running || (home && full())) ? go(false, home?.player) : exit.call(doc);
  }
  define(Element.prototype, ["requestFullscreen"], function requestFullscreen(options) {
    return enter(this, options);
  });
  define(
    Element.prototype,
    ["webkitRequestFullscreen", "webkitRequestFullScreen", "mozRequestFullScreen"],
    function webkitRequestFullscreen() {
      enter(this).catch(() => {});
    },
  );
  define(Document.prototype, ["exitFullscreen"], function exitFullscreen() {
    return leave(this);
  });
  define(
    Document.prototype,
    ["webkitExitFullscreen", "webkitCancelFullScreen", "mozCancelFullScreen"],
    function webkitExitFullscreen() {
      leave(this).catch(() => {});
    },
  );

  // Escape comes to the page (see bridge.js and `settle` above), or the browser would be out
  // before the desktop knows. A website that asked for the key itself, such as a game, keeps it.
  const keyboard = window.Keyboard?.prototype;
  const lock = keyboard?.lock;
  let ownLock = false;
  if (lock)
    keyboard.lock = function (...keys) {
      ownLock = true;
      return lock.apply(this, keys);
    };
  addEventListener(
    "keydown",
    (event) => {
      // The same key again, before it is over: the website may well ignore it, not knowing of the
      // switch yet or having only just heard, so it is not asked.
      if (
        running &&
        home &&
        event.isTrusted &&
        event.code === firstKey &&
        !event.ctrlKey &&
        !event.altKey &&
        !event.metaKey
      ) {
        event.stopImmediatePropagation();
        event.preventDefault();
        if (event.repeat) return;
        if (ending) go(!want, home.player, undefined, event.code).catch(() => {});
        else turn(!want);
        return;
      }
      if (event.key !== "Escape" || !event.isTrusted || ownLock || !(full() || running)) return;
      event.stopImmediatePropagation();
      event.preventDefault();
      if (event.repeat || (running && !want)) return; // held, or on its way out already: it never turns back in
      leave(document).catch(() => {});
    },
    true,
  );
})();
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/browser/extension/manifest.json
put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/browser/extension/manifest.json <<'ESHOS_FILE'
{
  "manifest_version": 3,
  "name": "eshOS Smooth Fullscreen",
  "version": "1.4.0",
  "description": "Videos grow to fullscreen and back in one movement, drawn by the desktop.",
  "key": "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAoPlP5a9hjZPSDO2wVhJWfP+TylWRwi9Yk1MFlLIPpSGaLQiUXfF4Lx2zrPP1neeppkvCDnoQq4FWCsdIKJA4bEW2fbVUv16lnvJiTqMt8nR6GLmICpzaxdOpXRdZDhWb2XdGMzfk9uW69Ef6QkdUy74XkuviNCcjEotFSt2tMaOvVrUNuvuReEJM7jFylpE33HlFEFIqz2sFgwZ9BPjHEC/z6BdjjKFgFIyb0yIIZjKyhZwedBBHpmRIAMg+Ntfix2kxlII5e+y9y3km1b8hDTscybCZMBKb8MUYX2nQ7iRP/yxtyn2wxDvmeQ4Z59ZuqYMoShUnfRcilAM1Tu4fkwIDAQAB",
  "permissions": [
    "nativeMessaging"
  ],
  "background": {
    "service_worker": "worker.js"
  },
  "content_scripts": [
    {
      "matches": [
        "http://*/*",
        "https://*/*"
      ],
      "js": [
        "fullscreen.js"
      ],
      "run_at": "document_start",
      "world": "MAIN",
      "all_frames": true
    },
    {
      "matches": [
        "http://*/*",
        "https://*/*"
      ],
      "js": [
        "bridge.js"
      ],
      "run_at": "document_start",
      "all_frames": true
    }
  ]
}
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/browser/extension/worker.js
put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/browser/extension/worker.js <<'ESHOS_FILE'
// Between the pages and the desktop's plugin. One video moves at a time, and only the page it
// is in is heard and answered: the one that asked, while its tab is the one in front.
const api = globalThis.browser ?? globalThis.chrome;
let native = null;
let mover = null;
let moving = false;
const pages = new Set();
const answer = (page, message) => {
  if (pages.has(page)) page.postMessage(message);
};
function desk() {
  if (native) return native;
  native = api.runtime.connectNative("smooth_fullscreen");
  native.onMessage.addListener((message) => {
    if (message.op === "no" || message.op === "done") moving = false;
    answer(mover, message);
  });
  native.onDisconnect.addListener(() => {
    console.log(api.runtime.lastError?.message);
    native = null;
    moving = false;
    answer(mover, { op: "no" });
  });
  return native;
}
// The last video is gone: so is the desktop's part, until there is one again.
function leave() {
  native?.disconnect();
  native = null;
}

async function inFront(page) {
  try {
    const tab = await api.tabs.get(page.sender.tab.id);
    return tab.active && (await api.windows.get(tab.windowId)).focused;
  } catch {
    return false;
  } // closed meanwhile
}
async function hear(page, message) {
  const starts = (message.op === "enter" || message.op === "leave") && !message.turn;
  if (starts) {
    const may = page === mover || (message.op === "enter" && !moving);
    if (!may || !(await inFront(page)) || !pages.has(page)) return answer(page, { op: "no" });
    mover = page;
    moving = true;
  } else if (message.op !== "hello" && page !== mover) return;
  if (message.op === "clean" || message.op === "cancel") moving = false;
  desk().postMessage(message);
}
// One after the other: looking whether a tab is in front takes a moment, and nothing may overtake it.
let last = Promise.resolve();
api.runtime.onConnect.addListener((page) => {
  pages.add(page);
  page.onMessage.addListener((message) => {
    last = last.then(() => hear(page, message)).catch((error) => console.log(error.message));
  });
  page.onDisconnect.addListener(() => {
    pages.delete(page);
    if (page === mover) {
      if (moving) native?.postMessage({ op: "cancel" });
      mover = null;
      moving = false;
    }
    if (!pages.size) leave();
  });
});
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/browser/manifest-firefox.json
put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/browser/manifest-firefox.json <<'ESHOS_FILE'
{
  "manifest_version": 3,
  "name": "eshOS Smooth Fullscreen",
  "version": "1.4.0",
  "description": "Videos grow to fullscreen and back in one movement, drawn by the desktop.",
  "permissions": [
    "nativeMessaging"
  ],
  "background": {
    "scripts": [
      "worker.js"
    ]
  },
  "content_scripts": [
    {
      "matches": [
        "http://*/*",
        "https://*/*"
      ],
      "js": [
        "fullscreen.js"
      ],
      "run_at": "document_start",
      "world": "MAIN",
      "all_frames": true
    },
    {
      "matches": [
        "http://*/*",
        "https://*/*"
      ],
      "js": [
        "bridge.js"
      ],
      "run_at": "document_start",
      "all_frames": true
    }
  ],
  "browser_specific_settings": {
    "gecko": {
      "id": "smooth-fullscreen@eshos",
      "strict_min_version": "140.0",
      "data_collection_permissions": {
        "required": [
          "none"
        ]
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/host.py
put 755 /usr/share/eshos/shell/plugins/smooth-fullscreen/host.py <<'ESHOS_FILE'
#!/usr/bin/python3 -I
# Passes messages between the browser and the desktop's shell: small ones, one JSON object a line,
# in plain ASCII. The first line names the browser that started this, so the shell can see that a
# window is that browser's. Whatever is larger or not JSON ends it.
import json, os, socket, struct, sys, threading
MOST = 2048
def line(data):
    message = json.loads(data)
    if not isinstance(message, dict) or "browser" in message: raise ValueError
    return json.dumps(message, allow_nan=False).encode()
def back(shell):
    try:
        lines = shell.makefile("rb")
        while (data := lines.readline(MOST + 1)) and len(data) <= MOST:
            data = line(data); sys.stdout.buffer.write(struct.pack("=I", len(data)) + data); sys.stdout.buffer.flush()
    finally: os._exit(0)
def main():
    shell = socket.socket(socket.AF_UNIX); shell.connect(os.environ["XDG_RUNTIME_DIR"] + "/smooth-fullscreen.sock")
    shell.sendall(b'{"browser": %d}\n' % os.getppid())
    threading.Thread(target=back, args=(shell,), daemon=True).start()
    while len(head := sys.stdin.buffer.read(4)) == 4:
        size = struct.unpack("=I", head)[0]
        if size > MOST: sys.exit("smooth fullscreen: a message was too long")
        data = line(sys.stdin.buffer.read(size))
        if len(data) >= MOST: sys.exit("smooth fullscreen: a message was too long")
        shell.sendall(data + b"\n")
try: main()
except (OSError, ValueError) as error: sys.exit("smooth fullscreen: %s" % type(error).__name__)
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/hyprland.lua
put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/hyprland.lua <<'ESHOS_FILE'
-- The cover is there at once, or the browser's jump shows through it. The browser's own window
-- is not named here: Movement.qml stops its animation for the one it moves, while it moves it.
hl.layer_rule({ name = "smooth-fullscreen", match = { namespace = "^smooth-fullscreen$" }, no_anim = true, animation = "none" })
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/manifest.json
base64 -d <<'ESHOS_FILE' | put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/manifest.json
ewogICJzY2hlbWFWZXJzaW9uIjogMSwKICAiaWQiOiAiaW8uZ2l0aHViLmJleW9uZGRyZWFkZnVs
LnNtb290aC1mdWxsc2NyZWVuIiwKICAibmFtZSI6ICJTbW9vdGggRnVsbHNjcmVlbiIsCiAgInZl
cnNpb24iOiAiMS4zLjEiLAogICJhdXRob3IiOiAiYmV5b25kRFJFQURGVUwiLAogICJkZXNjcmlw
dGlvbiI6ICJZb3VUdWJlIGFuZCBUd2l0Y2ggdmlkZW9zIGdyb3cgdG8gZnVsbHNjcmVlbiBhbmQg
YmFjayBpbiBvbmUgbW92ZW1lbnQsIGFuZCBrZWVwIHBsYXlpbmcgYWxsIHRoZSB3YXkuIiwKICAi
bGljZW5zZSI6ICJNSVQiLAogICJraW5kcyI6IFsKICAgICJwYW5lbCIKICBdLAogICJrZWVwTG9h
ZGVkIjogdHJ1ZSwKICAiZW50cnlQb2ludHMiOiB7CiAgICAicGFuZWwiOiAiRnVsbHNjcmVlbi5x
bWwiCiAgfQp9
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/pick.frag
put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/pick.frag <<'ESHOS_FILE'
#version 440
// Cuts the video out of the film that pick.vert chose, with round corners.
layout(location = 0) in vec2 at_;
layout(location = 1) flat in vec4 place;
layout(location = 2) flat in vec2 grown;
layout(location = 3) flat in float film;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix; float qt_Opacity;
    float cell; float fallback;
    vec2 sizeA; vec2 sizeB; vec2 sizeC;
    vec2 homeSize; vec2 fullSize;
    vec4 r0; vec4 r1; vec4 r2;
    float turn;
    vec2 size; float radius;
};
layout(binding = 1) uniform sampler2D filmA;
layout(binding = 3) uniform sampler2D filmB;
layout(binding = 4) uniform sampler2D filmC;
layout(binding = 2) uniform sampler2D before;
void main() {
    vec4 c;
    if (film < -.5) c = vec4(texture(before, at_).rgb, 1);
    else {
        vec2 p = clamp(at_ * place.zw, 1.2 * grown, place.zw - 1.2 * grown);
        if (p.x < (cell * 3. + 1.5) * grown.x && p.y < (cell + 1.5) * grown.y) p.y = (cell + 1.5) * grown.y; // not the marker itself
        p = (p + place.xy) / fullSize; // each film lies in a picture as large as the screen
        c = vec4(film < .5 ? texture(filmA, p).rgb : film < 1.5 ? texture(filmB, p).rgb : texture(filmC, p).rgb, 1);
    }
    if (radius > 0.) {
        vec2 q = abs(at_ - .5) * size - size * .5 + radius;
        c *= clamp(.5 + radius - length(max(q, 0.)) - min(max(q.x, q.y), 0.), 0., 1.);
    }
    fragColor = c * qt_Opacity;
}
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/pick.frag.qsb
base64 -d <<'ESHOS_FILE' | put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/pick.frag.qsb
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
xetYBw==
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/pick.vert
put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/pick.vert <<'ESHOS_FILE'
#version 440
// Finds the video in a picture of the browser's window. The page marks the corner of its
// video with three small squares; there are only three places where it can be. In a picture
// that is none of them (the window is just changing) the one before stays.
// One film gets only every other frame, and it arrives just as the desktop draws: now in time,
// now a hair too late. So three take turns, and the one is shown that was asked two turns ago:
// that one is always there.
// The answer is the same for the whole picture, so it is looked for here, at the four corners,
// and not for every pixel.
layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;
layout(location = 0) out vec2 at_;
layout(location = 1) flat out vec4 place; // of the video in the film, in its pixels
layout(location = 2) flat out vec2 grown; // how much that film is stretched
layout(location = 3) flat out float film; // which: 0, 1, 2; -1: the picture before
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix; float qt_Opacity;
    float cell;     // one square of the marker, in the film's pixels
    float fallback; // place to use without a marker: 0, 1, 2; -1: none
    vec2 sizeA; vec2 sizeB; vec2 sizeC; // of the films
    vec2 homeSize; vec2 fullSize; // of the window, in the film's pixels
    vec4 r0; vec4 r1; vec4 r2;
    float turn;     // which film to show: 0, 1, 2
    vec2 size; float radius; // of what is drawn
};
layout(binding = 1) uniform sampler2D filmA;
layout(binding = 3) uniform sampler2D filmB;
layout(binding = 4) uniform sampler2D filmC;
bool is(sampler2D film, vec2 size, vec2 p, vec3 c) { if (p.x > size.x || p.y > size.y) return false; vec4 s = textureLod(film, p / fullSize, 0.); return s.a > .9 && distance(s.rgb, c) < .35; }
bool at(sampler2D film, vec2 size, vec4 r, vec2 k) { vec2 o = r.xy + cell * .5 * k; float c = cell * k.x; return is(film, size, o, vec3(0,1,0)) && is(film, size, o + vec2(c, 0), vec3(0,0,1)) && is(film, size, o + vec2(c * 2., 0), vec3(1,0,0)); }
// Where the video is in this film; nowhere if it does not show it.
void find(sampler2D film, vec2 size, out vec4 r, out vec2 k) {
    r = vec4(0); k = vec2(1);
    if (size.x < 2.) return;
    // Hyprland stretches the old picture over a window that is already larger (or smaller).
    vec2 grown = fullSize / homeSize; vec4 g0 = r0 * grown.xyxy, g1 = r1 / grown.xyxy, g2 = r2 / grown.xyxy;
    if (at(film, size, r2, k)) r = r2; else if (at(film, size, r1, k)) r = r1; else if (at(film, size, r0, k)) r = r0;
    else if (at(film, size, g0, grown)) { r = g0; k = grown; } else if (at(film, size, g1, 1. / grown)) { r = g1; k = 1. / grown; } else if (at(film, size, g2, 1. / grown)) { r = g2; k = 1. / grown; }
    else if (fallback > 1.5) r = r2; else if (fallback > .5) r = r1; else if (fallback > -.5) r = r0;
    if (any(greaterThan(r.xy + r.zw, size + 2.)) || textureLod(film, (r.xy + r.zw * .5) / fullSize, 0.).a < .9) r = vec4(0); // not all of it is there
}
void main() {
    gl_Position = qt_Matrix * qt_Vertex; at_ = qt_MultiTexCoord0;
    int one = int(turn + .5); film = -1.; place = vec4(0); grown = vec2(1);
    for (int n = 0; n < 3; n++) { // not to be seen in it: then the one after, or before
        int i = (one + n) % 3; vec4 r; vec2 k;
        if (i == 0) find(filmA, sizeA, r, k); else if (i == 1) find(filmB, sizeB, r, k); else find(filmC, sizeC, r, k);
        if (r.z >= 1.) { place = r; grown = k; film = float(i); break; }
    }
}
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/pick.vert.qsb
base64 -d <<'ESHOS_FILE' | put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/pick.vert.qsb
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
vwI6SyRl
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/setup
put 755 /usr/share/eshos/shell/plugins/smooth-fullscreen/setup <<'ESHOS_FILE'
#!/bin/bash
# Smooth Fullscreen runs this itself when the shell starts. It needs no root.
#   setup           lets each installed browser reach host.py, and loads hyprland.lua
#   setup --remove  takes the first away again; the second goes with `hyprctl reload`
# It only ever touches a file of its own: a link, or a file of the same name that lets another
# extension in, is left as it is.
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
config=${XDG_CONFIG_HOME:-$HOME/.config}
extension=famgloljpeaehejneppdiknjopiappgn # follows from "key" in browser/extension/manifest.json
gecko=smooth-fullscreen@beyonddreadful.github.io # follows from browser_specific_settings.gecko.id in browser/manifest-firefox.json
browsers=(chromium google-chrome google-chrome-beta google-chrome-unstable net.imput.helium BraveSoftware/Brave-Browser microsoft-edge vivaldi)

ours() {
  [[ -f $1 && ! -L $1 ]] && jq -e --arg from "chrome-extension://$extension/" \
    '.name == "smooth_fullscreen" and .allowed_origins == [$from]' "$1" >/dev/null 2>&1
}
ours_firefox() {
  [[ -f $1 && ! -L $1 ]] && jq -e --arg id "$gecko" \
    '.name == "smooth_fullscreen" and .type == "stdio" and .allowed_extensions == [$id]' "$1" >/dev/null 2>&1
}
# Whole or not at all: written beside it, then moved into its place.
write() {
  local new
  new=$(mktemp "${1%/*}/.smooth_fullscreen.XXXXXX") || return
  if printf '%s\n' "$2" >"$new" && chmod 644 "$new" && mv -fT "$new" "$1"; then return; fi
  rm -f "$new"
  return 1
}

if [[ $1 != --remove ]]; then
  host=$(jq -n --arg path "$here/host.py" --arg from "chrome-extension://$extension/" \
    '{name: "smooth_fullscreen", description: "Tells the desktop when a video goes in or out of fullscreen", path: $path, type: "stdio", allowed_origins: [$from]}') || exit
  host_firefox=$(jq -n --arg path "$here/host.py" --arg id "$gecko" \
    '{name: "smooth_fullscreen", description: "Tells the desktop when a video goes in or out of fullscreen", path: $path, type: "stdio", allowed_extensions: [$id]}') || exit
fi
for browser in "${browsers[@]}"; do
  [[ -d $config/$browser ]] || continue
  folder=$config/$browser/NativeMessagingHosts file=$folder/smooth_fullscreen.json
  if [[ -L $folder ]] || { [[ -e $file || -L $file ]] && ! ours "$file"; }; then
    [[ $1 == --remove ]] || echo "smooth fullscreen: left $file alone, it is a link or someone else's" >&2
    continue
  fi
  if [[ $1 == --remove ]]; then rm -f "$file"; continue; fi
  [[ -f $file && $(<"$file") == "$host" ]] && continue
  mkdir -p "$folder" && write "$file" "$host" || echo "smooth fullscreen: could not write $file" >&2
done
# Firefox and Zen look here for it, wherever they keep their profiles.
if [[ -d $config/zen || -d $HOME/.zen || -d $config/mozilla/firefox || -d $HOME/.mozilla/firefox ]]; then
  folder=$HOME/.mozilla/native-messaging-hosts file=$folder/smooth_fullscreen.json
  if [[ -L $folder ]] || { [[ -e $file || -L $file ]] && ! ours_firefox "$file"; }; then
    [[ $1 == --remove ]] || echo "smooth fullscreen: left $file alone, it is a link or someone else's" >&2
  elif [[ $1 == --remove ]]; then
    rm -f "$file"
  else
    [[ -f $file && $(<"$file") == "$host_firefox" ]] || { mkdir -p "$folder" && write "$file" "$host_firefox" || echo "smooth fullscreen: could not write $file" >&2; }
  fi
fi
[[ $1 == --remove ]] || hyprctl eval "dofile([[$here/hyprland.lua]])" >/dev/null
ESHOS_FILE

# source: desktop/shell/plugins/smooth-fullscreen/smooth-fullscreen-firefox.xpi
base64 -d <<'ESHOS_FILE' | put 644 /usr/share/eshos/shell/plugins/smooth-fullscreen/smooth-fullscreen-firefox.xpi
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
ANBMAAAAAA==
ESHOS_FILE

# source: desktop/default/firefox/policies.json
put 644 /usr/share/eshos/default/firefox/policies.json <<'ESHOS_FILE'
{
  "policies": {
    "DisableAppUpdate": true,
    "DontCheckDefaultBrowser": true,
    "ExtensionSettings": {
      "smooth-fullscreen@beyonddreadful.github.io": {
        "installation_mode": "normal_installed",
        "install_url": "file:///usr/share/eshos/shell/plugins/smooth-fullscreen/smooth-fullscreen-firefox.xpi",
        "updates_disabled": true
      }
    },
    "Preferences": {
      "apz.overscroll.enabled": {
        "Value": true,
        "Status": "default"
      },
      "media.ffmpeg.vaapi.enabled": {
        "Value": true,
        "Status": "default"
      },
      "media.hardware-video-decoding.force-enabled": {
        "Value": true,
        "Status": "default"
      },
      "widget.disable-swipe-tracker": {
        "Value": false,
        "Status": "default"
      },
      "widget.wayland.fractional-scale.enabled": {
        "Value": true,
        "Status": "default"
      }
    }
  }
}
ESHOS_FILE

# Zen gets the add-on from a policy. Its package owns the policy file beside the
# program and replaces it on every update, so this one lives in /etc. Someone's
# own file there is left alone.
zen=/etc/zen/policies/policies.json
if [[ ! -e $zen ]]; then
  put 644 "$zen" <<'ESHOS_POLICY'
{
  "policies": {
    "DisableAppUpdate": true,
    "DefaultSerialGuardSetting": 3,
    "ExtensionSettings": {
      "smooth-fullscreen@beyonddreadful.github.io": {
        "installation_mode": "normal_installed",
        "install_url": "file:///usr/share/eshos/shell/plugins/smooth-fullscreen/smooth-fullscreen-firefox.xpi",
        "updates_disabled": true
      }
    }
  }
}
ESHOS_POLICY
fi

# Firefox installed from the menu has eshOS's policy file: add the add-on to it.
firefox=/usr/lib/firefox/distribution/policies.json
id=smooth-fullscreen@beyonddreadful.github.io
if [[ -f $firefox && ! -L $firefox ]] && jq -e --arg id "$id" '.policies | .ExtensionSettings[$id] == null' "$firefox" >/dev/null 2>&1; then
  new=$(mktemp)
  if jq --arg id "$id" --slurpfile ours /usr/share/eshos/default/firefox/policies.json \
    '.policies.ExtensionSettings[$id] = $ours[0].policies.ExtensionSettings[$id]' "$firefox" >"$new"; then
    install -m644 "$new" "$firefox"
  else
    echo "Could not add Smooth Fullscreen to Firefox; left its settings as they were."
  fi
  rm -f "$new"
fi
