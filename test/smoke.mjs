import { readFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import vm from "node:vm";
import assert from "node:assert/strict";

const here = dirname(fileURLToPath(import.meta.url));
const buildFile = join(here, "../build.mjs");
const file = join(here, "../dist/Wizz.plugin.js");

// Toujours reconstruire : on ne teste jamais un dist périmé.
execFileSync(process.execPath, [buildFile], { stdio: "pipe" });
const code = readFileSync(file, "utf8");

// --- Assertions sur le texte du dist ---
assert.ok(code.startsWith("/**\n * @name Wizz"), "en-tête meta exact");
for (const bad of ["fetch(", "XMLHttpRequest", "require(", "WebSocket"]) {
  assert.ok(!code.includes(bad), "dist ne contient pas " + bad);
}
assert.ok(code.includes("0.8s"), "durée 0.8s présente");
assert.ok(!code.includes('/*@CSS*/ ""'), "marqueur CSS remplacé");
assert.ok(!code.includes("/*@SOUND*/ null"), "marqueur SOUND remplacé");

// --- Environnement factice ---
const styles = new Map();
class BdApi {
  constructor(name) { this.name = name; }
  get DOM() { return { addStyle: (id, css) => styles.set(id, css), removeStyle: (id) => styles.delete(id) }; }
  get Logger() { return { info() {}, error() {}, warn() {} }; }
  get UI() { return { showToast() {} }; }
  get Webpack() { return baseWebpack; }
}
// Stubs Flux (étape 4) : dispatcher, UserStore, ChannelStore, Webpack
function makeFlux() {
  const subs = new Map();
  const d = {
    subs,
    subscribe(t, f) { if (!subs.has(t)) subs.set(t, new Set()); subs.get(t).add(f); },
    unsubscribe(t, f) { subs.get(t)?.delete(f); },
    dispatch(t, payload) { for (const f of [...(subs.get(t) ?? [])]) f(payload); },
    count(t) { return subs.get(t)?.size ?? 0; },
  };
  return d;
}
// Étape 7 : par défaut, les modules du bouton d'envoi sont fournis (noSend: true pour les omettre).
const sendStubs = () => ({ selected: { getChannelId: () => null }, actions: { sendMessage: () => Promise.resolve({ ok: true }) } });
function makeWebpack({ dispatcher, userStore, channelStore, relStore, viaStoreDispatcher = false, noSend = false, selectedStore, messageActions } = {}) {
  const dflt = sendStubs();
  const stores = { UserStore: userStore, ChannelStore: channelStore, RelationshipStore: relStore, SelectedChannelStore: noSend ? undefined : (selectedStore ?? dflt.selected) };
  const actions = noSend ? undefined : (messageActions ?? dflt.actions);
  return {
    calls: [],
    getStore(n) { return stores[n]; },
    getByKeys(...a) {
      this.calls.push(a);
      if (a[0] === "sendMessage" || a[0] === "editMessage") return actions;
      if (a[0] === "dispatch") return viaStoreDispatcher ? undefined : dispatcher;
      return undefined; // clés inconnues : jamais le dispatcher (stub non complaisant)
    },
  };
}
// MutationObserver factice (étape 7) : le test déclenche les callbacks à la main
const allObservers = [];
class FakeMO {
  constructor(cb) { this.cb = cb; this.observing = null; this.disconnected = false; allObservers.push(this); }
  observe(target, opts) { this.observing = [target, opts]; }
  disconnect() { this.disconnected = true; this.observing = null; }
  trigger() { if (!this.disconnected) this.cb([]); }
}
const baseFlux = makeFlux();
const baseWebpack = makeWebpack({
  dispatcher: baseFlux,
  userStore: { getCurrentUser: () => ({ id: "me" }) },
  channelStore: { getChannel: () => ({ type: 1 }) },
  noSend: true, // le bouton d'envoi est testé dans sa propre section
});
const soundWebpack = makeWebpack({
  dispatcher: baseFlux,
  userStore: { getCurrentUser: () => ({ id: "me" }) },
  channelStore: { getChannel: () => ({ type: 1 }) },
});

// Timers factices
const timers = new Map();
let nextTimer = 1;
const fakeSetTimeout = (fn) => { const id = nextTimer++; timers.set(id, fn); return id; };
const fakeClearTimeout = (id) => { timers.delete(id); };
const fireTimers = () => { for (const [id, fn] of [...timers]) { timers.delete(id); fn(); } };

const classes = new Set();
let classLog = [];
const refs = new Map();
const el = {
  classList: {
    add: (...c) => c.forEach((x) => { classes.add(x); classLog.push("+" + x); }),
    remove: (...c) => c.forEach((x) => { classes.delete(x); classLog.push("-" + x); }),
    contains: (c) => classes.has(c),
  },
  addEventListener: (t, f) => { if (!refs.has(t)) refs.set(t, new Set()); refs.get(t).add(f); },
  removeEventListener: (t, f) => { refs.get(t)?.delete(f); },
  get offsetWidth() { classLog.push("reflow"); return 0; },
};
const fire = (t, ev) => [...(refs.get(t) ?? [])].forEach((f) => f({ target: el, ...ev }));
const nListeners = () => [...refs.values()].reduce((n, s) => n + s.size, 0);
const intensityClasses = () => ["wizz-weak", "wizz-medium", "wizz-strong"].filter((c) => classes.has(c));

const document = { getElementById: (id) => (id === "app-mount" ? el : null), querySelector: () => null, querySelectorAll: () => [], body: {} };
const window = {};
const module = { exports: {} };
vm.runInNewContext(code, {
  module, BdApi, document, window, console,
  MutationObserver: FakeMO, setTimeout: fakeSetTimeout, clearTimeout: fakeClearTimeout,
  Audio: class { play() { return Promise.resolve(); } pause() {} removeAttribute() {} },
  Blob: class {}, URL: { createObjectURL: () => "blob:x", revokeObjectURL() {} },
  atob: (x) => Buffer.from(x, "base64").toString("binary"), Uint8Array, Promise, Number, Math,
});
const Wizz = module.exports;

const p = new Wizz({ name: "Wizz" });
p.start();
assert.equal(styles.size, 1);
assert.match(styles.get("wizz-style"), /@keyframes wizz-shake/);
assert.equal(window.WizzPlugin, p);
assert.equal(baseFlux.count("MESSAGE_CREATE"), 1, "abonné à start()");

// déclenchement + animationend normal
assert.equal(p.triggerWizz(), true);
assert.ok(classes.has("wizz-shake") && classes.has("wizz-medium"));
assert.equal(nListeners(), 1);
assert.equal(timers.size, 1);

// filtre : autre nom, bonne cible
fire("animationend", { animationName: "autre" });
assert.ok(classes.has("wizz-shake"), "mauvais nom, bon target : ignoré");
// filtre : bon nom, mauvais target (enfant)
fire("animationend", { animationName: "wizz-shake", target: {} });
assert.ok(classes.has("wizz-shake"), "bon nom, mauvais target : ignoré");
// filtre : mauvais nom, mauvais target
fire("animationend", { animationName: "autre", target: {} });
assert.ok(classes.has("wizz-shake"), "mauvais nom, mauvais target : ignoré");
assert.equal(nListeners(), 1);
// bon nom, bon target
fire("animationend", { animationName: "wizz-shake" });
assert.ok(!classes.has("wizz-shake"));
assert.equal(classes.size, 0);
assert.equal(nListeners(), 0);
assert.equal(p.timer, null);
assert.equal(timers.size, 0, "timer annulé après animationend");

// timer de sécurité qui tire SANS animationend
assert.equal(p.triggerWizz("low"), true);
assert.ok(classes.has("wizz-weak"));
assert.equal(timers.size, 1);
fireTimers();
assert.equal(classes.size, 0, "classes retirées par le timer de sécurité");
assert.equal(nListeners(), 0, "listener retiré par le timer de sécurité");
assert.equal(p.timer, null);
assert.equal(timers.size, 0);

// restart pendant animation : retrait -> reflow -> remise
p.triggerWizz();
classLog = [];
assert.equal(p.triggerWizz("high"), true);
const iRemove = classLog.indexOf("-wizz-shake");
const iReflow = classLog.indexOf("reflow");
const iAdd = classLog.lastIndexOf("+wizz-shake");
assert.ok(iRemove >= 0, "-wizz-shake présent dans le journal");
assert.ok(iReflow >= 0, "reflow présent dans le journal");
assert.ok(iAdd >= 0, "+wizz-shake présent dans le journal");
assert.ok(iRemove < iReflow && iReflow < iAdd, "ordre retrait -> reflow -> remise : " + classLog.join(","));
assert.deepEqual(intensityClasses(), ["wizz-strong"]);
assert.ok(classes.has("wizz-shake"));
assert.equal(nListeners(), 1);
assert.equal(timers.size, 1, "un seul timer actif après restart");

// stop pendant animation
p.stop();
assert.equal(styles.size, 0);
assert.equal(classes.size, 0);
assert.equal(nListeners(), 0);
assert.equal(p.timer, null);
assert.equal(timers.size, 0, "0 timer actif après stop");
assert.equal(window.WizzPlugin, undefined);

// A : triggerWizz après stop() => false, rien posé
classLog = [];
assert.equal(p.triggerWizz(), false);
assert.equal(classes.size, 0);
assert.equal(nListeners(), 0);
assert.equal(timers.size, 0);
assert.equal(p.timer, null);
assert.deepEqual(classLog, []);

// B : intensité inconnue / clés du prototype => repli "medium", pas d'exception
p.start();
for (const bad of ["toString", "constructor", "__proto__", "hasOwnProperty", "nimporte"]) {
  assert.doesNotThrow(() => p.triggerWizz(bad), bad);
  assert.deepEqual(intensityClasses(), ["wizz-medium"], "repli medium pour " + bad);
  assert.ok(classes.has("wizz-shake"));
  p.endShake();
  assert.equal(classes.size, 0);
}
assert.equal(p.triggerWizz("toString"), true);
p.endShake();

// stop avec timer armé
p.triggerWizz();
assert.equal(timers.size, 1);
p.stop();
assert.equal(timers.size, 0);
assert.equal(p.timer, null);
assert.equal(nListeners(), 0);
assert.equal(classes.size, 0);

// ======================= Son (étape 3) =======================
const mp3Bytes = readFileSync(join(here, "../assets/wizz.mp3"));
const mp3Size = mp3Bytes.length;

function makeSoundEnv(src) {
  const env = { audios: [], blobs: [], urls: new Set(), revoked: [], ctxs: [], toasts: [], warns: 0, playMode: "ok", unhandled: 0, ctxState: "running", resumeMode: "ok", audioThrows: false, pending: null };
  class FakeAudio {
    constructor(url) {
      if (env.audioThrows) throw new Error("new Audio impossible");
      this.listeners = {}; this.loads = 0; this.ops = [];
      this.src = url; this.volume = 1; this.currentTime = 0; this.plays = 0; this.pauses = 0; this.paused = true;
      env.audios.push(this);
    }
    play() {
      this.plays++; this.paused = false; this.currentTime = 5; // simule une lecture en cours
      if (env.playMode === "throw") throw new Error("play sync");
      if (env.playMode === "reject") return Promise.reject(new Error("NotAllowedError"));
      if (env.playMode === "notsupported") return Promise.reject(Object.assign(new Error("The element has no supported sources."), { name: "NotSupportedError" }));
      if (env.playMode === "pending") return new Promise((res, rej) => { env.pending = { res, rej }; });
      return Promise.resolve();
    }
    pause() { this.pauses++; this.paused = true; this.ops.push("pause"); }
    removeAttribute(a) { if (a === "src") this.src = null; this.ops.push("removeAttribute:" + a); }
    load() { this.loads++; this.ops.push("load"); }
    addEventListener(t, f) { (this.listeners[t] ||= []).push(f); }
    emit(t) { (this.listeners[t] || []).forEach((f) => f({})); }
  }
  class FakeBlob { constructor(parts, opts) { this.bytes = Buffer.from(parts[0]); this.size = parts.reduce((n, x) => n + x.length, 0); this.type = opts.type; env.blobs.push(this); } }
  const FakeURL = {
    createObjectURL: (b) => { const u = "blob:fake/" + env.urls.size; env.urls.add(u); env.lastBlob = b; return u; },
    revokeObjectURL: (u) => { env.revoked.push(u); },
  };
  class FakeCtx {
    constructor() {
      this.currentTime = 10; this.state = env.ctxState; this.closed = false; this.oscs = 0; this.resumes = 0;
      this.destination = { id: "destination" }; this.nodes = []; env.ctxs.push(this);
    }
    createOscillator() {
      this.oscs++;
      const o = { kind: "osc", connects: [], starts: [], stops: [], freq: [], frequency: null };
      o.frequency = { setValueAtTime: (...a) => o.freq.push(["set", ...a]), linearRampToValueAtTime: (...a) => o.freq.push(["lin", ...a]) };
      o.connect = (n) => o.connects.push(n); o.start = (...a) => o.starts.push(a); o.stop = (...a) => o.stops.push(a);
      this.nodes.push(o); return o;
    }
    createGain() {
      const g = { kind: "gain", connects: [], autos: [] };
      g.gain = {
        setValueAtTime: (...a) => g.autos.push(["set", ...a]),
        linearRampToValueAtTime: (...a) => g.autos.push(["lin", ...a]),
        exponentialRampToValueAtTime: (...a) => g.autos.push(["exp", ...a]),
      };
      g.connect = (n) => g.connects.push(n);
      this.nodes.push(g); return g;
    }
    resume() {
      this.resumes++;
      if (env.resumeMode === "reject") return Promise.reject(new Error("resume refusé"));
      if (env.resumeMode === "pending") return new Promise((res, rej) => { env.pendingResume = { res, rej }; });
      this.state = "running"; return Promise.resolve();
    }
    close() { this.closed = true; return Promise.resolve(); }
  }
  class Api extends BdApi {
    get Webpack() { return soundWebpack; }
    get Logger() { return { info() {}, error() {}, warn() { env.warns++; } }; }
    get UI() { return { showToast: (m, o) => env.toasts.push([m, o]) }; }
  }
  const win = { AudioContext: FakeCtx };
  const m = { exports: {} };
  vm.runInNewContext(src, {
    module: m, BdApi: Api, document, window: win, console,
    MutationObserver: FakeMO, setTimeout: fakeSetTimeout, clearTimeout: fakeClearTimeout,
    Audio: FakeAudio, Blob: FakeBlob, URL: FakeURL, atob: (x) => Buffer.from(x, "base64").toString("binary"),
    Uint8Array, Promise, Number, Math,
  });
  env.plugin = new m.exports({ name: "Wizz" });
  return env;
}
const tick = () => new Promise((r) => setImmediate(r));
process.on("unhandledRejection", (e) => { console.error("rejet non géré", e); process.exit(1); });

// --- Avec mp3 intégré (build normal) ---
{
  const e = makeSoundEnv(code);
  const q = e.plugin;
  q.start();
  assert.equal(e.audios.length, 0, "rien créé avant le premier wizz");
  assert.equal(q.triggerWizz(), true);
  assert.equal(e.audios.length, 1);
  assert.equal(e.audios[0].plays, 1, "play appelé");
  assert.equal(e.audios[0].volume, 0.5, "volume par défaut");
  assert.equal(e.blobs.length, 1);
  assert.equal(e.blobs[0].type, "audio/mpeg");
  assert.equal(e.blobs[0].size, mp3Size, "octets décodés = taille du mp3");
  assert.ok(e.blobs[0].bytes.equals(mp3Bytes), "octets décodés identiques à assets/wizz.mp3");
  assert.equal(e.audios[0].src, "blob:fake/0");
  assert.equal(e.ctxs.length, 0, "pas de Web Audio quand un mp3 est présent");
  assert.ok(classes.has("wizz-shake"));
  q.endShake();

  // volume borné
  q.volume = 3; q.triggerWizz(); assert.equal(e.audios[0].volume, 1, "volume borné à 1");
  q.volume = -2; q.triggerWizz(); assert.equal(e.audios[0].volume, 0, "volume borné à 0");
  q.volume = 0.25; q.triggerWizz(); assert.equal(e.audios[0].volume, 0.25);
  q.volume = NaN; q.triggerWizz(); assert.equal(e.audios[0].volume, 0.5, "NaN -> défaut");
  q.volume = 0.5;
  assert.equal(e.audios.length, 1, "élément Audio réutilisé");
  assert.equal(e.urls.size, 1, "URL créée une seule fois");

  // redémarrage : currentTime remis à 0 avant play
  const a = e.audios[0];
  a.currentTime = 7;
  const before = a.plays;
  let ctAtPlay = null;
  const origPlay = a.play.bind(a);
  a.play = () => { ctAtPlay = a.currentTime; return origPlay(); };
  q.triggerWizz();
  assert.equal(a.plays, before + 1);
  assert.equal(ctAtPlay, 0, "currentTime = 0 au moment du play (redémarrage)");
  a.play = origPlay;
  q.endShake();

  // muet
  const n = a.plays;
  q.soundMuted = true;
  assert.equal(q.triggerWizz(), true);
  assert.equal(a.plays, n, "muet : pas de lecture");
  assert.ok(classes.has("wizz-shake"), "muet : le tremblement a lieu");
  q.endShake();
  q.soundMuted = false;

  // échec : promesse rejetée
  e.playMode = "reject";
  assert.doesNotThrow(() => q.triggerWizz());
  assert.ok(classes.has("wizz-shake"), "tremblement malgré l'échec du son");
  await tick();
  assert.equal(e.toasts.length, 1);
  assert.equal(e.toasts[0][0], "Wizz : impossible de jouer le son");
  assert.equal(e.toasts[0][1].type, "error");
  assert.ok(e.warns >= 1, "warn loggé");
  q.triggerWizz(); q.triggerWizz();
  await tick();
  assert.equal(e.toasts.length, 1, "un seul toast d'erreur");
  // échec : exception synchrone
  e.playMode = "throw";
  assert.doesNotThrow(() => q.triggerWizz());
  assert.ok(classes.has("wizz-shake"), "tremblement malgré exception synchrone");
  assert.equal(e.toasts.length, 1);
  q.endShake();
  e.playMode = "ok";

  // stop
  const plays = a.plays;
  const pauses = a.pauses;
  q.stop();
  assert.ok(a.pauses > pauses, "pause appelée dans stop()");
  assert.equal(a.src, null, "src retiré");
  assert.equal(a.loads, 1, "load() appelé une fois dans stop()");
  assert.ok(a.ops.indexOf("load") > a.ops.indexOf("removeAttribute:src") && a.ops.indexOf("removeAttribute:src") >= 0, "load() après removeAttribute(src) : " + a.ops.join(","));
  assert.equal(a.currentTime, 0);
  assert.deepEqual(e.revoked, ["blob:fake/0"], "URL révoquée");
  assert.equal(q.audio, null, "aucun élément audio conservé");
  assert.equal(q.soundUrl, null);
  assert.equal(q.audioCtx, null);
  assert.equal(q.triggerWizz(), false);
  assert.equal(a.plays, plays, "aucune lecture après stop");
  assert.equal(e.audios.length, 1);
  assert.equal(classes.size, 0);

  // redémarrage du plugin : nouveau son créé proprement
  q.start();
  q.triggerWizz();
  assert.equal(e.audios.length, 2);
  q.stop();
  assert.equal(e.revoked.length, 2);
  console.log("son (mp3 intégré) OK");
}

// --- Cas d'erreur du mp3 (étape 3, tour de correction) ---
{
  // stop() pendant un play() en vol : AbortError => ni toast ni flag consommé
  const e = makeSoundEnv(code);
  const q = e.plugin;
  q.start();
  e.playMode = "pending";
  q.triggerWizz();
  q.endShake();
  assert.ok(e.pending, "play() en attente");
  q.stop();
  e.pending.rej(Object.assign(new Error("The play() request was interrupted by a call to pause()."), { name: "AbortError" }));
  await tick();
  assert.equal(e.toasts.length, 0, "AbortError après stop : 0 toast");
  assert.equal(q.soundErrorShown, false, "flag soundErrorShown intact");
  assert.equal(e.ctxs.length, 0, "pas de bascule buzz");

  // rejet quelconque arrivant après stop() : ignoré aussi (instance arrêtée)
  q.start(); e.playMode = "pending"; q.triggerWizz(); q.endShake();
  q.stop();
  e.pending.rej(new Error("NotAllowedError"));
  await tick();
  assert.equal(e.toasts.length, 0);
  assert.equal(q.soundErrorShown, false);

  // AbortError alors que le plugin tourne encore (play() interrompu par un nouveau play)
  q.start(); e.playMode = "pending"; q.triggerWizz(); q.endShake();
  e.pending.rej(Object.assign(new Error("interrupted"), { name: "AbortError" }));
  await tick();
  assert.equal(e.toasts.length, 0, "AbortError en marche : ignoré");
  assert.equal(q.soundErrorShown, false);
  q.stop();
}
{
  // NotSupportedError : bascule définitive sur le buzz, un seul toast
  const e = makeSoundEnv(code);
  const q = e.plugin;
  q.start();
  e.playMode = "notsupported";
  q.triggerWizz(); q.endShake();
  await tick();
  assert.equal(e.ctxs.length, 1, "buzz joué tout de suite");
  assert.equal(e.ctxs[0].oscs, 1);
  assert.equal(e.toasts.length, 1);
  assert.match(e.toasts[0][0], /mp3 bloqué.*secours/);
  assert.equal(e.toasts[0][1].type, "error");
  assert.equal(q.mp3Broken, true);
  assert.equal(q.audio, null, "élément audio libéré");
  assert.equal(q.soundUrl, null);
  assert.deepEqual(e.revoked, ["blob:fake/0"], "URL révoquée à la bascule");
  const plays = e.audios[0].plays, audiosN = e.audios.length;
  q.triggerWizz(); q.endShake(); q.triggerWizz(); q.endShake();
  await tick();
  assert.equal(e.audios.length, audiosN, "pas de nouvel élément Audio");
  assert.equal(e.audios[0].plays, plays, "mp3 non retenté");
  assert.equal(e.ctxs[0].oscs, 3, "wizz suivants : buzz");
  assert.equal(e.toasts.length, 1, "un seul toast");
  // redémarrage : mp3 de nouveau tenté
  q.stop(); q.start();
  assert.equal(q.mp3Broken, false, "start() remet mp3Broken à false");
  e.playMode = "ok"; q.triggerWizz(); q.endShake();
  assert.equal(e.audios.length, audiosN + 1, "mp3 retenté après redémarrage");
  q.stop();

  // événement error de l'élément audio : même bascule
  const e2 = makeSoundEnv(code);
  const q2 = e2.plugin;
  q2.start(); q2.triggerWizz(); q2.endShake();
  assert.equal(e2.ctxs.length, 0);
  e2.audios[0].emit("error");
  assert.equal(q2.mp3Broken, true);
  assert.equal(e2.ctxs.length, 1, "buzz joué sur événement error");
  assert.equal(e2.toasts.length, 1);
  q2.triggerWizz(); q2.endShake();
  assert.equal(e2.ctxs[0].oscs, 2);
  assert.equal(e2.toasts.length, 1);
  q2.stop();
  // événement error après stop : ignoré
  const e3 = makeSoundEnv(code);
  const q3 = e3.plugin;
  q3.start(); q3.triggerWizz(); q3.endShake();
  const au = e3.audios[0];
  q3.stop();
  au.emit("error");
  assert.equal(e3.ctxs.length, 0);
  assert.equal(e3.toasts.length, 0);

  // autre erreur : comportement actuel (toast unique, pas de bascule)
  const e4 = makeSoundEnv(code);
  const q4 = e4.plugin;
  q4.start(); e4.playMode = "reject";
  q4.triggerWizz(); q4.endShake(); q4.triggerWizz(); q4.endShake();
  await tick();
  assert.equal(q4.mp3Broken, false);
  assert.equal(e4.ctxs.length, 0, "pas de buzz");
  assert.equal(e4.toasts.length, 1);
  assert.equal(e4.toasts[0][0], "Wizz : impossible de jouer le son");
  q4.stop();
}
{
  // new Audio lève : URL révoquée, pas d'exception, rien d'assigné
  const e = makeSoundEnv(code);
  const q = e.plugin;
  q.start();
  e.audioThrows = true;
  assert.doesNotThrow(() => q.triggerWizz());
  assert.ok(classes.has("wizz-shake"), "tremblement malgré l'échec");
  q.endShake();
  assert.equal(e.urls.size, 1);
  assert.deepEqual(e.revoked, ["blob:fake/0"], "URL révoquée quand new Audio lève");
  assert.equal(q.soundUrl, null);
  assert.equal(q.audio, null);
  assert.equal(e.toasts.length, 1);
  e.audioThrows = false;
  q.triggerWizz(); q.endShake();
  assert.equal(e.audios.length, 1, "récupère au wizz suivant");
  assert.equal(e.urls.size, 2);
  q.stop();
  assert.deepEqual(e.revoked, ["blob:fake/0", "blob:fake/1"]);
}

// --- Sans mp3 : repli Web Audio (constante forcée à null) ---
{
  const forced = code.replace(/^const SOUND_DATA_URI = .*;$/m, "const SOUND_DATA_URI = null;");
  assert.notEqual(forced, code, "constante remplacée");
  assert.ok(forced.includes("const SOUND_DATA_URI = null;"));
  const e = makeSoundEnv(forced);
  const q = e.plugin;
  q.start();
  assert.doesNotThrow(() => q.triggerWizz());
  assert.equal(e.audios.length, 0, "pas d'élément Audio");
  assert.equal(e.ctxs.length, 1, "AudioContext créé paresseusement");
  assert.equal(e.ctxs[0].oscs, 1, "oscillateur démarré");
  assert.ok(classes.has("wizz-shake"));
  q.endShake();
  q.triggerWizz();
  assert.equal(e.ctxs.length, 1, "AudioContext réutilisé");
  assert.equal(e.ctxs[0].oscs, 2);
  q.endShake();
  q.soundMuted = true;
  q.triggerWizz();
  assert.equal(e.ctxs[0].oscs, 2, "muet : pas de repli joué");
  q.endShake();
  q.soundMuted = false;
  const c = e.ctxs[0];
  q.stop();
  assert.equal(c.closed, true, "AudioContext fermé dans stop()");
  assert.equal(q.audioCtx, null);
  q.triggerWizz();
  assert.equal(c.oscs, 2, "aucun son après stop");
  assert.equal(e.ctxs.length, 1);
  assert.equal(e.toasts.length, 0);
  console.log("son (repli Web Audio) OK");
}

// --- Enveloppe Web Audio + resume() ---
{
  const forced = code.replace(/^const SOUND_DATA_URI = .*;$/m, "const SOUND_DATA_URI = null;");
  const e = makeSoundEnv(forced);
  const q = e.plugin;
  q.start();
  q.volume = 0.5;
  q.triggerWizz(); q.endShake();
  const c = e.ctxs[0];
  const osc = c.nodes.find((n) => n.kind === "osc");
  const gain = c.nodes.find((n) => n.kind === "gain");
  const t = c.currentTime;
  assert.deepEqual(osc.connects, [gain], "oscillateur relié au gain");
  assert.equal(gain.connects.length, 1);
  assert.equal(gain.connects[0], c.destination, "gain relié à destination");
  assert.deepEqual(osc.starts, [[t]], "start(t)");
  assert.deepEqual(osc.stops, [[t + 0.5]], "stop(t+0.5)");
  const peak = gain.autos.reduce((m, a) => Math.max(m, a[1]), 0);
  assert.ok(Math.abs(peak - 0.5 * 0.6) < 1e-9, "pic de gain = volume*0.6, obtenu " + peak);
  const last = gain.autos[gain.autos.length - 1];
  assert.ok(last[1] < 0.001 && Math.abs(last[2] - (t + 0.5)) < 1e-9, "retour ≈ 0 à t+0.5 : " + JSON.stringify(last));
  assert.equal(c.resumes, 0, "pas de resume() si le contexte tourne");
  q.volume = 1;
  q.triggerWizz(); q.endShake();
  const gain2 = c.nodes.filter((n) => n.kind === "gain")[1];
  assert.ok(Math.abs(Math.max(...gain2.autos.map((a) => a[1])) - 0.6) < 1e-9, "pic proportionnel au volume");
  q.stop();

  // contexte suspendu : resume() appelé
  const e2 = makeSoundEnv(forced);
  const q2 = e2.plugin;
  q2.start();
  e2.ctxState = "suspended";
  q2.triggerWizz(); q2.endShake();
  assert.equal(e2.ctxs[0].resumes, 1, "resume() appelé sur contexte suspendu");
  assert.equal(e2.ctxs[0].oscs, 1);
  await tick();
  assert.equal(e2.toasts.length, 0);
  q2.stop();

  // resume() rejeté APRÈS stop() : ignoré
  const e3 = makeSoundEnv(forced);
  const q3 = e3.plugin;
  q3.start();
  e3.ctxState = "suspended"; e3.resumeMode = "pending";
  q3.triggerWizz(); q3.endShake();
  q3.stop();
  e3.pendingResume.rej(new Error("The AudioContext was not allowed to start"));
  await tick();
  assert.equal(e3.toasts.length, 0, "resume rejeté après stop : 0 toast");
  assert.equal(q3.soundErrorShown, false);

  // resume() rejeté pendant que le plugin tourne : toast unique
  const e4 = makeSoundEnv(forced);
  const q4 = e4.plugin;
  q4.start();
  e4.ctxState = "suspended"; e4.resumeMode = "reject";
  q4.triggerWizz(); q4.endShake();
  await tick();
  assert.equal(e4.toasts.length, 1);
  q4.stop();
}

// ======================= Réglages (étape 5, partie sans réception) =======================
function makeSettingsEnv(src, { stored, panelThrows = false, hasData = true, loadThrows = false } = {}) {
  const env = { store: new Map(), saves: [], panels: [], warns: 0, played: 0, created: [], toasts: [] };
  if (stored !== undefined) env.store.set("settings", stored);
  class Api extends BdApi {
    get Webpack() { return soundWebpack; }
    get Logger() { return { info() {}, error() {}, warn() { env.warns++; } }; }
    get Data() {
      if (!hasData) return undefined;
      return {
        load: (k) => { if (loadThrows) throw new Error("Data.load impossible"); return env.store.get(k); },
        save: (k, v) => { env.saves.push([k, v]); env.store.set(k, JSON.parse(JSON.stringify(v))); },
      };
    }
    get UI() {
      return {
        showToast: (m) => env.toasts.push(m),
        buildSettingsPanel: (props) => {
          if (panelThrows) throw new Error("buildSettingsPanel indisponible");
          env.panels.push(props);
          return { reactElement: true, props };
        },
      };
    }
    get DOM() {
      return {
        addStyle: () => {}, removeStyle: () => {},
        createElement: (tag, opts = {}, ...children) => { const n = { tag, opts, children }; env.created.push(n); return n; },
      };
    }
  }
  const win = {};
  const m = { exports: {} };
  vm.runInNewContext(src, {
    module: m, BdApi: Api, document, window: win, console,
    MutationObserver: FakeMO, setTimeout: fakeSetTimeout, clearTimeout: fakeClearTimeout,
    Audio: class { constructor() { env.audio = this; } play() { env.played++; return Promise.resolve(); } pause() {} removeAttribute() {} load() {} addEventListener() {} },
    Blob: class {}, URL: { createObjectURL: () => "blob:x", revokeObjectURL() {} },
    atob: (x) => Buffer.from(x, "base64").toString("binary"), Uint8Array, Promise, Number, Math,
  });
  env.plugin = new m.exports({ name: "Wizz" });
  return env;
}
const J = (x) => JSON.parse(JSON.stringify(x));
const settingById = (props, id) => props.settings.find((x) => x.id === id);
const clean = () => { classes.clear(); timers.clear(); };

// --- défauts, panneau, onChange ---
{
  const e = makeSettingsEnv(code);
  const q = e.plugin;
  q.start();
  assert.equal(q.volume, 0.5);
  assert.equal(q.soundMuted, false);
  assert.equal(q.intensity, "medium");
  assert.equal(q.shakeDisabled, false);
  assert.equal(e.saves.length, 0, "start() ne sauvegarde pas");
  const panel = q.getSettingsPanel();
  assert.ok(panel && panel.reactElement, "getSettingsPanel renvoie le retour de buildSettingsPanel");
  assert.equal(e.panels.length, 1);
  const props = e.panels[0];
  assert.deepEqual(J(props.settings.map((x) => x.id)), ["volume", "soundMuted", "intensity", "shakeDisabled", "keyword", "receiveCooldown", "sendButton", "buttonOnly", "wizz-test"]);
  assert.deepEqual(J(props.settings.map((x) => x.type)), ["slider", "switch", "dropdown", "switch", "text", "slider", "switch", "switch", "button"]);
  assert.equal(typeof props.onChange, "function");
  const vol = settingById(props, "volume");
  assert.equal(vol.value, 50); assert.equal(vol.min, 0); assert.equal(vol.max, 100);
  assert.equal(settingById(props, "soundMuted").value, false);
  const dd = settingById(props, "intensity");
  assert.equal(dd.value, "medium");
  assert.deepEqual(J(dd.options.map((o) => o.value)), ["low", "medium", "high"]);
  assert.equal(settingById(props, "shakeDisabled").value, false);
  const btn = settingById(props, "wizz-test");
  assert.equal(btn.children, "Tester le wizz");
  assert.equal(typeof btn.onClick, "function");

  props.onChange(null, "volume", 30);
  assert.ok(Math.abs(q.volume - 0.3) < 1e-9, "slider en % -> 0..1");
  assert.equal(e.saves.length, 1);
  assert.equal(e.saves[0][0], "settings");
  assert.deepEqual(J(e.saves[0][1]), { volume: q.volume, soundMuted: false, intensity: "medium", shakeDisabled: false, keyword: "[WIZZ]", receiveCooldown: 10, sendButton: true, buttonOnly: true }, "objet complet sauvegardé");
  props.onChange(null, "soundMuted", true);
  assert.equal(q.soundMuted, true);
  assert.deepEqual(J(e.saves[1][1]), { volume: q.volume, soundMuted: true, intensity: "medium", shakeDisabled: false, keyword: "[WIZZ]", receiveCooldown: 10, sendButton: true, buttonOnly: true });
  props.onChange(null, "intensity", "high");
  assert.equal(q.intensity, "high");
  props.onChange(null, "shakeDisabled", true);
  assert.equal(q.shakeDisabled, true);
  assert.equal(e.saves.length, 4);
  assert.deepEqual(J(e.saves[3][1]), { volume: q.volume, soundMuted: true, intensity: "high", shakeDisabled: true, keyword: "[WIZZ]", receiveCooldown: 10, sendButton: true, buttonOnly: true });
  props.onChange(null, "intensity", "n'importe quoi");
  assert.equal(q.intensity, "medium", "valeur invalide ramenée au défaut");
  props.onChange(null, "inconnu", 1);
  assert.equal(e.saves.length, 5, "id inconnu : pas de sauvegarde");
  props.onChange(null, "volume", "30");
  assert.ok(Math.abs(q.volume - 0.3) < 1e-9, "chaîne numérique \"30\" -> 0,3 : " + q.volume);
  props.onChange(null, "volume", 30); // remet l'état attendu par la suite
  const nSaves = e.saves.length;
  props.onChange(null, "volume", 250);
  assert.equal(q.volume, 1);
  assert.equal(e.saves[nSaves][1].volume, 1);

  // persistance : un nouveau plugin relit les valeurs
  const e2 = makeSettingsEnv(code, { stored: e.store.get("settings") });
  e2.plugin.start();
  assert.equal(e2.plugin.volume, 1);
  assert.equal(e2.plugin.soundMuted, true);
  assert.equal(e2.plugin.intensity, "medium");
  assert.equal(e2.plugin.shakeDisabled, true);
  const p2 = e2.plugin.getSettingsPanel();
  assert.equal(settingById(p2.props, "volume").value, 100, "valeur initiale venue des données chargées");
  assert.equal(settingById(p2.props, "soundMuted").value, true);
  assert.equal(settingById(p2.props, "shakeDisabled").value, true);
  e2.plugin.stop();

  // onChange après stop : ignoré
  q.stop();
  const n = e.saves.length;
  props.onChange(null, "soundMuted", false);
  assert.equal(q.soundMuted, true);
  assert.equal(e.saves.length, n, "onChange après stop : rien");
  clean();
}

// --- réglages corrompus ---
{
  const corrupt = [
    { volume: "abc", soundMuted: "oui", intensity: "extrême", shakeDisabled: 1 },
    { volume: null, soundMuted: null, intensity: null, shakeDisabled: null },
    { volume: 9, soundMuted: {}, intensity: ["low"], shakeDisabled: "true" },
    { volume: -5, intensity: "toString" },
    null, "chaîne", 42, [1, 2], true,
  ];
  for (const bad of corrupt) {
    const e = makeSettingsEnv(code, { stored: bad });
    const q = e.plugin;
    assert.doesNotThrow(() => q.start(), JSON.stringify(bad));
    assert.ok(q.volume >= 0 && q.volume <= 1, "volume dans les bornes : " + JSON.stringify(bad));
    assert.equal(typeof q.soundMuted, "boolean");
    assert.equal(q.soundMuted, false, "booléen faux -> défaut " + JSON.stringify(bad));
    assert.ok(["low", "medium", "high"].includes(q.intensity));
    assert.equal(q.intensity, "medium", "intensité invalide -> défaut " + JSON.stringify(bad));
    assert.equal(q.shakeDisabled, false);
    q.stop();
  }
  const e = makeSettingsEnv(code, { stored: { volume: "abc" } });
  e.plugin.start(); assert.equal(e.plugin.volume, 0.5, "volume non numérique -> 0,5"); e.plugin.stop();
  const e1 = makeSettingsEnv(code, { stored: { volume: 9 } });
  e1.plugin.start(); assert.equal(e1.plugin.volume, 1, "volume 9 -> 1"); e1.plugin.stop();
  const e3 = makeSettingsEnv(code, { stored: { volume: -5 } });
  e3.plugin.start(); assert.equal(e3.plugin.volume, 0, "volume -5 -> 0"); e3.plugin.stop();
  // Data.load lève / Data absent
  const e4 = makeSettingsEnv(code, { hasData: false });
  assert.doesNotThrow(() => e4.plugin.start());
  assert.equal(e4.plugin.volume, 0.5);
  assert.ok(e4.warns >= 1);
  assert.doesNotThrow(() => e4.plugin.onSettingChange(null, "soundMuted", true), "Data.save indisponible : pas d'exception");
  e4.plugin.stop();
  // Data.load lève une Error : start() ne lève pas, défauts, warn
  const e4b = makeSettingsEnv(code, { stored: { volume: 0.2, soundMuted: true }, loadThrows: true });
  assert.doesNotThrow(() => e4b.plugin.start(), "start() avec Data.load qui lève");
  assert.equal(e4b.plugin.volume, 0.5, "load qui lève -> volume par défaut");
  assert.equal(e4b.plugin.soundMuted, false, "load qui lève -> soundMuted par défaut");
  assert.equal(e4b.plugin.intensity, "medium");
  assert.equal(e4b.plugin.shakeDisabled, false);
  assert.ok(e4b.warns >= 1, "load qui lève : warn loggé");
  e4b.plugin.stop();
  // valeurs valides conservées
  const e5 = makeSettingsEnv(code, { stored: { volume: 0.2, soundMuted: true, intensity: "low", shakeDisabled: true, extra: 1 } });
  e5.plugin.start();
  assert.equal(e5.plugin.volume, 0.2); assert.equal(e5.plugin.soundMuted, true);
  assert.equal(e5.plugin.intensity, "low"); assert.equal(e5.plugin.shakeDisabled, true);
  e5.plugin.stop();
}

// --- bornes du volume (getVolume) ---
{
  const e = makeSettingsEnv(code);
  const q = e.plugin;
  q.start();
  const cases = [[null, 0.5], ["", 0.5], [undefined, 0.5], [NaN, 0.5], ["abc", 0.5], [{}, 0.5], [true, 0.5], [Infinity, 1], [-Infinity, 0], [-1, 0], [2, 1], ["0.3", 0.3], [" 0.7 ", 0.7], ["5", 1], ["-5", 0], [0, 0], [1, 1], [0.25, 0.25]];
  for (const [v, exp] of cases) {
    q.volume = v;
    assert.equal(q.getVolume(), exp, "getVolume(" + String(v) + ")");
  }
  q.volume = 0.5;
  q.stop();
}

// --- tremblement désactivé ---
{
  clean();
  const e = makeSettingsEnv(code);
  const q = e.plugin;
  q.start();
  q.shakeDisabled = true;
  assert.equal(q.triggerWizz(), true);
  assert.equal(classes.size, 0, "aucune classe posée");
  assert.equal(nListeners(), 0);
  assert.equal(timers.size, 0);
  assert.equal(e.played, 1, "le son est joué");
  // tremblement désactivé + muet : rien, sans erreur
  q.soundMuted = true;
  assert.doesNotThrow(() => q.triggerWizz());
  assert.equal(q.triggerWizz(), false);
  assert.equal(classes.size, 0);
  assert.equal(e.played, 1, "muet + sans tremblement : aucun son");
  assert.equal(nListeners(), 0);
  assert.equal(timers.size, 0);
  // réactivation du tremblement
  q.shakeDisabled = false; q.soundMuted = false;
  assert.equal(q.triggerWizz(), true);
  assert.ok(classes.has("wizz-shake"));
  q.stop();
  assert.equal(classes.size, 0);

  // wizz en cours puis tremblement désactivé : l'animation est interrompue proprement
  clean();
  const e2 = makeSettingsEnv(code);
  const q2 = e2.plugin;
  q2.start();
  assert.equal(q2.triggerWizz(), true);
  assert.ok(classes.has("wizz-shake") && classes.size === 2, "tremblement en cours");
  assert.equal(timers.size, 1);
  q2.shakeDisabled = true;
  assert.equal(q2.triggerWizz(), true);
  assert.equal(classes.size, 0, "classes retirées par la branche tremblement désactivé");
  assert.equal(timers.size, 0, "0 timer actif");
  assert.equal(nListeners(), 0);
  q2.stop();
}

// --- slider : valeur affichée arrondie ---
{
  const e = makeSettingsEnv(code, { stored: { volume: 0.29 } });
  e.plugin.start();
  e.plugin.getSettingsPanel();
  assert.equal(settingById(e.panels[0], "volume").value, 29, "0,29 -> exactement 29");
  e.plugin.stop();
}

// --- bouton test ---
{
  clean();
  const e = makeSettingsEnv(code);
  const q = e.plugin;
  q.start();
  q.getSettingsPanel();
  const btn = settingById(e.panels[0], "wizz-test");
  btn.onClick();
  assert.ok(classes.has("wizz-shake"), "le bouton test déclenche triggerWizz");
  assert.equal(e.played, 1, "et le son");
  q.endShake();
  // intensité appliquée
  q.intensity = "high"; btn.onClick();
  assert.deepEqual(intensityClasses(), ["wizz-strong"]);
  q.stop();
  // après stop : rien
  assert.equal(classes.size, 0);
  const played = e.played;
  assert.doesNotThrow(() => btn.onClick());
  assert.equal(classes.size, 0, "bouton après stop : aucune classe");
  assert.equal(e.played, played, "bouton après stop : aucun son");
  assert.equal(nListeners(), 0);
  assert.equal(timers.size, 0, "aucun timer lié au panneau après stop");
}

// --- bouton test : toast quand rien ne se passe ---
{
  clean();
  const e = makeSettingsEnv(code);
  const q = e.plugin;
  q.start();
  q.getSettingsPanel();
  const btn = settingById(e.panels[0], "wizz-test");
  // tremblement désactivé + son coupé
  q.shakeDisabled = true; q.soundMuted = true;
  btn.onClick();
  assert.deepEqual(e.toasts, ["Wizz : son coupé et tremblement désactivés, rien à tester"]);
  q.shakeDisabled = false; q.soundMuted = false;
  // #app-mount introuvable
  const realGet = document.getElementById;
  document.getElementById = () => null;
  try {
    btn.onClick();
    assert.equal(e.toasts.length, 2);
    assert.equal(e.toasts[1], "Wizz : fenêtre introuvable");
    // tremblement actif, son coupé, fenêtre absente : fenêtre introuvable aussi
    q.soundMuted = true;
    btn.onClick();
    assert.equal(e.toasts[2], "Wizz : fenêtre introuvable");
    q.soundMuted = false;
  } finally {
    document.getElementById = realGet;
  }
  // succès : pas de toast
  btn.onClick();
  assert.equal(e.toasts.length, 3, "succès : pas de toast");
  q.endShake();
  // après stop : pas de toast
  q.stop();
  q.shakeDisabled = true; q.soundMuted = true;
  btn.onClick();
  assert.equal(e.toasts.length, 3, "après stop : pas de toast");
  clean();

  // showToast qui lève : pas d'exception
  const e2 = makeSettingsEnv(code);
  const q2 = e2.plugin;
  q2.start();
  q2.shakeDisabled = true; q2.soundMuted = true;
  Object.defineProperty(q2.Api, "UI", { get: () => ({ showToast: () => { throw new Error("toast KO"); } }) });
  assert.doesNotThrow(() => q2.onTestClick());
  q2.stop();
}

// --- repli si buildSettingsPanel lève ---
{
  clean();
  const e = makeSettingsEnv(code, { panelThrows: true });
  const q = e.plugin;
  q.start();
  let panel;
  assert.doesNotThrow(() => { panel = q.getSettingsPanel(); });
  assert.ok(panel && panel.tag === "div", "élément de secours renvoyé");
  assert.ok(e.warns >= 1, "Logger.warn appelé");
  const button = panel.children.find((c) => c.tag === "button");
  assert.ok(button, "bouton test minimal présent");
  assert.equal(button.opts.textContent, "Tester le wizz");
  assert.ok(panel.children.some((c) => /indisponible/.test(c.opts.textContent)), "message");
  button.opts.onclick();
  assert.ok(classes.has("wizz-shake"), "bouton de secours déclenche le wizz");
  q.stop();
  const played = e.played;
  button.opts.onclick();
  assert.equal(classes.size, 0, "bouton de secours après stop : rien");
  assert.equal(e.played, played);
  // pas de createElement non plus : ne plante pas le plugin ? (getSettingsPanel lève alors, BD l'attrape)
}
console.log("réglages OK");

// ======================= Réception (étape 4) =======================
{
  const forcedMute = code; // le build normal est utilisé tel quel
  function makeRecvEnv({ dispatcher = makeFlux(), me = { id: "me" }, channels = {}, noDispatcher = false, noUser = false, noChannel = false, viaStoreDispatcher = false, stored, clock, relStore } = {}) {
    const env = { dispatcher, toasts: [], played: 0, saves: [], warns: 0, clock: clock ?? { t: 1_000_000 }, channels, me, logs: [] };
    const userStore = noUser ? undefined : { getCurrentUser: () => env.me, _dispatcher: viaStoreDispatcher ? dispatcher : undefined };
    const channelStore = noChannel ? undefined : { getChannel: (id) => (Object.hasOwn(env.channels, id) ? env.channels[id] : undefined) };
    const wp = makeWebpack({ dispatcher: noDispatcher ? undefined : dispatcher, userStore, channelStore, relStore, viaStoreDispatcher });
    env.wp = wp;
    const store = new Map();
    if (stored !== undefined) store.set("settings", stored);
    env.store = store;
    class Api extends BdApi {
      get Webpack() { return wp; }
      get Logger() { return { debug(...a) { env.logs.push(a); }, info(...a) { env.logs.push(a); }, error(...a) { env.logs.push(a); }, warn(...a) { env.warns++; env.logs.push(a); } }; }
      get UI() { return { showToast: (m, o) => env.toasts.push([m, o]) }; }
      get Data() {
        return { load: (k) => store.get(k), save: (k, v) => { env.saves.push([k, v]); store.set(k, JSON.parse(JSON.stringify(v))); } };
      }
    }
    const m = { exports: {} };
    vm.runInNewContext(forcedMute, {
      module: m, BdApi: Api, document, window: {}, console,
      MutationObserver: FakeMO, setTimeout: fakeSetTimeout, clearTimeout: fakeClearTimeout,
      Date: { now: () => env.clock.t, parse: Date.parse },
      Audio: class { play() { env.played++; return Promise.resolve(); } pause() {} removeAttribute() {} load() {} addEventListener() {} },
      Blob: class {}, URL: { createObjectURL: () => "blob:x", revokeObjectURL() {} },
      atob: (x) => Buffer.from(x, "base64").toString("binary"), Uint8Array, Promise, Number, Math,
    });
    env.plugin = new m.exports({ name: "Wizz" });
    return env;
  }
  const MARK = "\u200B\u200C\u200D\u2060"; // = WIZZ_MARK (copie : le test ne dépend pas de l'implémentation)
  // Par défaut le message porte la marque (comme celui du bouton) ; { plain: true } = tapé à la main, sans marque.
  const msg = (content, o = {}) => ({ type: "MESSAGE_CREATE", channelId: o.channelId ?? "dm1", optimistic: o.optimistic, message: { id: "m", content: o.plain ? content : content + MARK, author: { id: o.author ?? "bob" }, channel_id: o.cid === undefined ? (o.channelId ?? "dm1") : o.cid } });
  const CH = { dm1: { type: 1 }, grp1: { type: 3 }, srv1: { type: 0 }, news: { type: 5 } };
  const shaken = () => classes.has("wizz-shake");
  const effect = (e, ev) => { clean(); const p0 = e.played; e.dispatcher.dispatch("MESSAGE_CREATE", ev); const r = shaken() && e.played === p0 + 1; if (shaken()) assert.equal(e.played, p0 + 1, "classe + son ensemble"); e.plugin.endShake(); return r; };
  const nothing = (e, ev) => { clean(); const p0 = e.played; e.dispatcher.dispatch("MESSAGE_CREATE", ev); const r = !shaken() && e.played === p0 && classes.size === 0; e.plugin.endShake(); return r; };

  // --- abonnement / désabonnement ---
  {
    const e = makeRecvEnv({ channels: CH });
    const q = e.plugin;
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 0);
    q.start();
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 1, "abonné à MESSAGE_CREATE");
    assert.equal([...e.dispatcher.subs.keys()].filter((k) => k !== "CHANNEL_SELECT").join(), "MESSAGE_CREATE", "aucun autre événement (hors CHANNEL_SELECT du bouton d'envoi, étape 7)");
    const h = [...e.dispatcher.subs.get("MESSAGE_CREATE")][0];
    assert.equal(h, q.onMessageCreate, "handler = this.onMessageCreate");
    // modules en cache : une seule recherche
    const callsAfterStart = e.wp.calls.length;
    e.dispatcher.dispatch("MESSAGE_CREATE", msg("[WIZZ]")); q.endShake();
    assert.equal(e.wp.calls.length, callsAfterStart, "pas de recherche dans le handler");
    assert.deepEqual(J(e.wp.calls[0].slice(0, 3)), ["dispatch", "subscribe", "register"]);
    assert.deepEqual(J(e.wp.calls[0][3]), { searchExports: true });
    // unsubscribe : même handler
    let unsubArgs = null;
    const orig = e.dispatcher.unsubscribe;
    e.dispatcher.unsubscribe = (t, f) => { unsubArgs = [t, f]; return orig(t, f); };
    q.stop();
    assert.equal(unsubArgs[0], "MESSAGE_CREATE");
    assert.equal(unsubArgs[1], h, "désabonnement avec le MÊME handler");
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 0, "0 abonné après stop");
    e.dispatcher.unsubscribe = orig;
    q.start(); assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 1);
    q.stop(); assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 0, "0 abonné après stop->start->stop");
    q.start(); q.stop(); q.start(); q.stop();
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 0);
    assert.equal(e.toasts.length, 0);
    // dispatch tardif du handler capturé après stop : rien
    clean();
    const p0 = e.played;
    assert.doesNotThrow(() => h(msg("[WIZZ]")));
    assert.equal(classes.size, 0, "handler tardif après stop : rien");
    assert.equal(e.played, p0);
    clean();
  }

  // --- filtres ---
  {
    const e = makeRecvEnv({ channels: CH });
    const q = e.plugin; q.start();
    assert.ok(effect(e, msg("[WIZZ]")), "MP (type 1) => effet");
    e.clock.t += 20000;
    assert.ok(effect(e, msg("[WIZZ]", { channelId: "grp1" })), "groupe (type 3) => effet");
    e.clock.t += 20000;
    assert.ok(nothing(e, msg("[WIZZ]", { optimistic: true })), "optimiste => rien");
    assert.ok(nothing(e, msg("[WIZZ]", { author: "me" })), "soi-même => rien");
    assert.ok(nothing(e, msg("[WIZZ]", { channelId: "srv1" })), "serveur type 0 => rien");
    assert.ok(nothing(e, msg("[WIZZ]", { channelId: "news" })), "type 5 => rien");
    assert.ok(nothing(e, msg("[WIZZ]", { channelId: "inconnu" })), "canal introuvable => rien");
    assert.ok(nothing(e, msg("salut [WIZZ] ça va")), "mot-clé au milieu => rien");
    assert.ok(nothing(e, msg("[WIZZ] [WIZZ]")), "doublé => rien");
    assert.ok(nothing(e, msg("[wizz]")), "casse différente => rien");
    assert.ok(nothing(e, msg("")), "contenu vide => rien");
    assert.ok(effect(e, msg(" [WIZZ] \n")), "espaces autour => effet");
    e.clock.t += 20000;
    // channel_id absent : repli sur event.channelId ; channel_id présent prioritaire
    const noCid = msg("[WIZZ]"); delete noCid.message.channel_id;
    assert.ok(effect(e, noCid), "channel_id absent -> event.channelId");
    e.clock.t += 20000;
    const both = msg("[WIZZ]", { channelId: "srv1", cid: "dm1" });
    assert.ok(effect(e, both), "message.channel_id prioritaire");
    e.clock.t += 20000;
    const noAny = msg("[WIZZ]"); delete noAny.message.channel_id; delete noAny.channelId;
    assert.ok(nothing(e, noAny), "aucun id de canal => rien");
    q.stop();
  }

  // --- mot-clé ---
  {
    const e = makeRecvEnv({ channels: CH, stored: { keyword: "  !bzz  " } });
    const q = e.plugin; q.start();
    assert.equal(q.keyword, "!bzz", "trim au chargement");
    assert.ok(nothing(e, msg("[WIZZ]")), "défaut ne marche plus");
    assert.ok(effect(e, msg("!bzz")), "mot-clé personnalisé");
    e.clock.t += 20000;
    assert.ok(nothing(e, msg("!BZZ")));
    q.stop();
    for (const bad of ["", "   ", "\n\t ", null, undefined, 5, {}, []]) {
      const e2 = makeRecvEnv({ channels: CH, stored: { keyword: bad } });
      e2.plugin.start();
      assert.equal(e2.plugin.keyword, "[WIZZ]", "mot-clé invalide -> défaut : " + JSON.stringify(bad));
      assert.ok(nothing(e2, msg("")), "contenu vide ne déclenche pas");
      assert.ok(nothing(e2, msg("   ")), "espaces ne déclenchent pas");
      assert.ok(nothing(e2, msg("\n")));
      e2.plugin.stop();
    }
    // même si la propriété est forcée vide/blanche : jamais de déclenchement
    const e3 = makeRecvEnv({ channels: CH });
    e3.plugin.start();
    for (const kw of ["", "  ", "\n"]) {
      e3.plugin.keyword = kw;
      assert.ok(nothing(e3, msg("")), "keyword forcé " + JSON.stringify(kw));
      assert.ok(nothing(e3, msg("  ")));
    }
    e3.plugin.stop();
    // D6 : caractères invisibles collés dans le réglage : retirés ; uniquement invisibles -> défaut
    const e5 = makeRecvEnv({ channels: CH, stored: { keyword: "\u200B!bzz\u200C\uFEFF " } });
    e5.plugin.start();
    assert.equal(e5.plugin.keyword, "!bzz", "invisibles retirés du mot-clé configuré");
    assert.ok(effect(e5, msg("!bzz")), "le mot-clé nettoyé déclenche");
    e5.plugin.onSettingChange(null, "keyword", "\u2060[X]\u200D");
    assert.equal(e5.plugin.keyword, "[X]"); assert.equal(e5.saves.at(-1)[1].keyword, "[X]", "persisté nettoyé");
    e5.plugin.onSettingChange(null, "keyword", "\u200B\u200C\u200D\u2060\uFEFF");
    assert.equal(e5.plugin.keyword, "[WIZZ]", "uniquement des invisibles -> défaut");
    e5.plugin.stop();
    const e6 = makeRecvEnv({ channels: CH, stored: { keyword: "\u200B\u2060 \uFEFF" } });
    e6.plugin.start(); assert.equal(e6.plugin.keyword, "[WIZZ]", "stocké uniquement invisible -> défaut"); e6.plugin.stop();
    // longueur max
    const e4 = makeRecvEnv({ channels: CH, stored: { keyword: "x".repeat(200) } });
    e4.plugin.start(); assert.equal(e4.plugin.keyword.length, 64); e4.plugin.stop();
  }

  // --- cooldown ---
  {
    const e = makeRecvEnv({ channels: CH });
    const q = e.plugin; q.start();
    assert.equal(q.receiveCooldown, 10);
    assert.ok(effect(e, msg("[WIZZ]")), "premier wizz");
    e.clock.t += 2000;
    assert.ok(nothing(e, msg("[WIZZ]")), "même expéditeur à 2 s => rien");
    assert.ok(effect(e, msg("[WIZZ]", { author: "carol" })), "autre expéditeur => effet");
    e.clock.t += 7000; // 9 s depuis bob
    assert.ok(nothing(e, msg("[WIZZ]")), "9 s : encore bloqué");
    e.clock.t += 1000; // 10 s pile
    assert.ok(effect(e, msg("[WIZZ]")), "10 s : nouvel effet");
    // un message refusé ne consomme pas le cooldown
    e.clock.t += 20000;
    assert.ok(nothing(e, msg("pas un wizz")), "refusé");
    assert.ok(nothing(e, msg("[WIZZ]", { channelId: "srv1" })), "refusé (serveur)");
    assert.ok(nothing(e, msg("[WIZZ]", { optimistic: true })), "refusé (optimiste)");
    assert.equal(q.lastWizzBySender.size, 2, "refus n'enregistrent rien (bob, carol)");
    assert.ok(effect(e, msg("[WIZZ]")), "wizz valide juste après des refus => effet");
    // horloge qui recule : pas de blocage éternel
    e.clock.t -= 1_000_000;
    assert.ok(effect(e, msg("[WIZZ]")), "horloge reculée => accepté");
    // cooldown 0
    q.onSettingChange(null, "receiveCooldown", 0);
    assert.equal(q.receiveCooldown, 0);
    assert.ok(effect(e, msg("[WIZZ]")));
    assert.ok(effect(e, msg("[WIZZ]")), "cooldown 0 : pas de blocage");
    // cooldown 30
    q.onSettingChange(null, "receiveCooldown", 30);
    e.clock.t += 100000;
    assert.ok(effect(e, msg("[WIZZ]")));
    e.clock.t += 29000;
    assert.ok(nothing(e, msg("[WIZZ]")));
    e.clock.t += 1000;
    assert.ok(effect(e, msg("[WIZZ]")));
    // wizz non déclenché (son coupé + tremblement off) ne consomme pas le cooldown
    q.onSettingChange(null, "shakeDisabled", true); q.onSettingChange(null, "soundMuted", true);
    e.clock.t += 100000;
    assert.ok(nothing(e, msg("[WIZZ]", { author: "dave" })));
    assert.equal(q.lastWizzBySender.has("dave"), false, "triggerWizz false : pas enregistré");
    q.onSettingChange(null, "shakeDisabled", false); q.onSettingChange(null, "soundMuted", false);
    assert.ok(effect(e, msg("[WIZZ]", { author: "dave" })));
    // stop vide la Map
    assert.ok(q.lastWizzBySender.size > 0);
    q.stop();
    assert.equal(q.lastWizzBySender.size, 0, "Map vidée par stop()");
    q.start(); e.clock.t += 0;
    assert.equal(q.lastWizzBySender.size, 0);
    q.stop();
  }
  // --- Map bornée ---
  {
    const e = makeRecvEnv({ channels: CH });
    const q = e.plugin; q.start();
    for (let i = 0; i < 700; i++) { e.clock.t += 1; e.dispatcher.dispatch("MESSAGE_CREATE", msg("[WIZZ]", { author: "u" + i })); q.endShake(); }
    assert.ok(q.lastWizzBySender.size <= 500, "Map bornée : " + q.lastWizzBySender.size);
    // purge des expirées
    e.clock.t += 60000;
    e.dispatcher.dispatch("MESSAGE_CREATE", msg("[WIZZ]", { author: "neuf" })); q.endShake();
    assert.equal(q.lastWizzBySender.size, 1, "entrées expirées purgées : " + q.lastWizzBySender.size);
    q.stop();
  }

  // --- événements malformés ---
  {
    const e = makeRecvEnv({ channels: CH });
    const q = e.plugin; q.start();
    const bad = [
      undefined, null, 0, "x", [], {}, { message: null }, { message: 5 }, { message: "[WIZZ]" },
      { message: {} }, { message: { content: "[WIZZ]" + MARK } }, { message: { content: "[WIZZ]" + MARK, author: null } },
      { message: { content: "[WIZZ]" + MARK, author: {} , channel_id: "dm1" } },
      { message: { content: "[WIZZ]" + MARK, author: { id: 5 }, channel_id: "dm1" } },
      { message: { content: 42, author: { id: "bob" }, channel_id: "dm1" } },
      { message: { content: null, author: { id: "bob" }, channel_id: "dm1" } },
      { message: { content: { trim: () => "[WIZZ]" }, author: { id: "bob" }, channel_id: "dm1" } },
      { message: { content: "[WIZZ]" + MARK, author: { id: "bob" } } },
      { message: { content: "[WIZZ]" + MARK, author: { id: "bob" }, channel_id: 7 } },
      { message: { content: "[WIZZ]" + MARK, author: { id: "bob" }, channel_id: {} }, channelId: [] },
    ];
    for (const ev of bad) {
      assert.doesNotThrow(() => e.dispatcher.dispatch("MESSAGE_CREATE", ev), JSON.stringify(ev));
      assert.equal(classes.size, 0, "malformé => rien : " + JSON.stringify(ev));
    }
    // getters qui lèvent
    const boom = { get message() { throw new Error("boom"); } };
    assert.doesNotThrow(() => e.dispatcher.dispatch("MESSAGE_CREATE", boom));
    // UserStore/ChannelStore qui lèvent ou renvoient n'importe quoi
    e.me = null; assert.ok(nothing(e, msg("[WIZZ]")), "getCurrentUser null => rien");
    e.me = {}; assert.ok(nothing(e, msg("[WIZZ]")), "utilisateur sans id => rien");
    e.me = { id: "me" };
    e.channels = { dm1: null }; assert.ok(nothing(e, msg("[WIZZ]")));
    e.channels = CH;
    const gu = q.userStore.getCurrentUser; q.userStore.getCurrentUser = () => { throw new Error("KO"); };
    assert.doesNotThrow(() => e.dispatcher.dispatch("MESSAGE_CREATE", msg("[WIZZ]")));
    assert.equal(classes.size, 0);
    q.userStore.getCurrentUser = gu;
    q.stop();
  }

  // --- lecture minimale du message (Proxy) + pas de journal du contenu ---
  {
    const e = makeRecvEnv({ channels: CH });
    const q = e.plugin; q.start();
    const reads = new Set(), authorReads = new Set(), evReads = new Set();
    const mk = (target, set) => new Proxy(target, { get(t, k, r) { if (typeof k === "string") set.add(k); return Reflect.get(t, k, r); }, has(t, k) { set.add("has:" + String(k)); return k in t; }, ownKeys(t) { set.add("ownKeys"); return Reflect.ownKeys(t); } });
    const SECRET = "[WIZZ]" + MARK;
    const message = mk({ id: "1", content: SECRET, author: mk({ id: "bob", username: "bob", avatar: "a" }, authorReads), channel_id: "dm1", mentions: [], attachments: [], embeds: [], referenced_message: {}, timestamp: new Date(e.clock.t - 1000).toISOString(), member: {} }, reads);
    const ev = mk({ type: "MESSAGE_CREATE", channelId: "dm1", optimistic: false, message, guildId: "g", sendMessageOptions: {} }, evReads);
    e.dispatcher.dispatch("MESSAGE_CREATE", ev);
    assert.ok(shaken(), "wizz via Proxy"); q.endShake();
    assert.deepEqual([...reads].sort(), ["author", "channel_id", "content", "timestamp"], "champs de message lus : " + [...reads]);
    assert.deepEqual([...authorReads].sort(), ["id"], "champs d'auteur lus : " + [...authorReads]);
    for (const k of evReads) assert.ok(["message", "optimistic", "channelId"].includes(k), "champ d'événement inattendu : " + k);
    // contenu non-wizz : aucune journalisation, aucun stockage
    e.logs.length = 0;
    const SENS = "mot de passe: hunter2";
    e.dispatcher.dispatch("MESSAGE_CREATE", msg(SENS));
    assert.ok(!JSON.stringify(e.logs).includes("hunter2"), "contenu non journalisé");
    const dump = JSON.stringify([...q.lastWizzBySender], (k, v) => v) + JSON.stringify(q.getSettingsObject());
    assert.ok(!dump.includes("hunter2"));
    // le message dont la lecture lève : pas d'exception, contenu non journalisé
    const evil = { message: { get content() { throw new Error("secret hunter2"); } } };
    assert.doesNotThrow(() => e.dispatcher.dispatch("MESSAGE_CREATE", evil));
    q.stop();
  }

  // --- modules introuvables ---
  {
    const cases = [
      ["dispatcher", { noDispatcher: true }, 1],
      ["UserStore", { noUser: true }, 1],
      ["ChannelStore", { noChannel: true }, 2], // +1 : le bouton d'envoi (étape 7) a aussi besoin de ChannelStore, toast unique
      ["tous", { noDispatcher: true, noUser: true, noChannel: true }, 4], // 3 réception + 1 bouton d'envoi
    ];
    for (const [name, opts, n] of cases) {
      const e = makeRecvEnv({ channels: CH, ...opts });
      const q = e.plugin;
      assert.doesNotThrow(() => q.start(), name);
      assert.equal(e.toasts.length, n, "toast(s) d'erreur : " + name);
      for (const t of e.toasts) { assert.equal(t[1].type, "error"); assert.match(t[0], /Wizz/); }
      assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 0, "pas d'abonnement : " + name);
      // le bouton test et le reste continuent
      clean();
      assert.equal(q.triggerWizz(), true);
      assert.ok(shaken()); q.endShake();
      // une seule fois par module manquant, même après redémarrages
      q.stop(); q.start(); q.stop(); q.start();
      assert.equal(e.toasts.length, n, "toast unique : " + name);
      assert.doesNotThrow(() => q.stop());
      assert.equal(styles.size, 0);
    }
    // bouton test OK sans modules
    clean();
    const e = makeRecvEnv({ channels: CH, noDispatcher: true });
    e.plugin.start();
    const e0 = e.toasts.length;
    e.plugin.onTestClick();
    assert.ok(shaken(), "bouton test fonctionne sans dispatcher"); e.plugin.endShake();
    assert.equal(e.toasts.length, e0, "pas de toast supplémentaire");
    e.plugin.stop();
    // Webpack lui-même absent / qui lève
    const m = { exports: {} };
    class ApiNoWp extends BdApi { get Webpack() { return undefined; } get UI() { return { showToast: (mm, o) => m.toasts.push([mm, o]) }; } }
    m.toasts = [];
    vm.runInNewContext(code, { module: m, BdApi: ApiNoWp, document, window: {}, console, MutationObserver: FakeMO, setTimeout: fakeSetTimeout, clearTimeout: fakeClearTimeout, Audio: class {}, Blob: class {}, URL: {}, atob, Uint8Array, Promise, Number, Math });
    const qq = new m.exports({ name: "Wizz" });
    assert.doesNotThrow(() => qq.start());
    assert.equal(m.toasts.length, 4, "Webpack absent : 3 modules de réception + 1 toast unique du bouton d'envoi (étape 7)");
    assert.equal(qq.triggerWizz(), true); qq.endShake();
    qq.stop();
    const m2 = { exports: {} }; m2.toasts = [];
    class ApiThrow extends BdApi { get Webpack() { return { getStore() { throw new Error("KO"); }, getByKeys() { throw new Error("KO"); } }; } get UI() { return { showToast: (mm, o) => m2.toasts.push([mm, o]) }; } }
    vm.runInNewContext(code, { module: m2, BdApi: ApiThrow, document, window: {}, console, MutationObserver: FakeMO, setTimeout: fakeSetTimeout, clearTimeout: fakeClearTimeout, Audio: class {}, Blob: class {}, URL: {}, atob, Uint8Array, Promise, Number, Math });
    const q3 = new m2.exports({ name: "Wizz" });
    assert.doesNotThrow(() => q3.start());
    assert.equal(m2.toasts.length, 4, "3 réception + 1 bouton d'envoi (étape 7)");
    q3.stop();
    // dispatcher sans unsubscribe : invalide => introuvable
    const e5 = makeRecvEnv({ channels: CH });
    delete e5.dispatcher.unsubscribe;
    e5.plugin.start();
    assert.equal(e5.toasts.length, 1, "dispatcher sans unsubscribe rejeté");
    e5.plugin.stop();
    // unsubscribe qui lève : stop() ne lève pas
    const e6 = makeRecvEnv({ channels: CH });
    e6.plugin.start();
    e6.dispatcher.unsubscribe = () => { throw new Error("KO"); };
    assert.doesNotThrow(() => e6.plugin.stop());
  }

  // --- repli store._dispatcher ---
  {
    const e = makeRecvEnv({ channels: CH, viaStoreDispatcher: true });
    e.plugin.start();
    assert.equal(e.toasts.length, 0, "repli _dispatcher : pas de toast");
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 1);
    assert.ok(effect(e, msg("[WIZZ]")));
    e.plugin.stop();
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 0);
  }


  // --- expéditeur bloqué (module facultatif) ---
  {
    const blocked = new Set(["evil"]);
    const calls = [];
    const rs = { isBlocked: (id) => { calls.push(id); return blocked.has(id); } };
    const e = makeRecvEnv({ channels: CH, relStore: rs });
    const q = e.plugin; q.start();
    assert.equal(e.toasts.length, 0);
    assert.ok(nothing(e, msg("[WIZZ]", { author: "evil" })), "bloqué => rien");
    assert.ok(nothing(e, msg("[WIZZ]", { author: "evil", channelId: "grp1" })), "bloqué en groupe => rien");
    assert.equal(q.lastWizzBySender.has("evil"), false, "bloqué ne consomme pas le cooldown");
    blocked.clear();
    assert.ok(effect(e, msg("[WIZZ]", { author: "evil" })), "débloqué juste après => effet (cooldown intact)");
    assert.ok(effect(e, msg("[WIZZ]", { author: "bob" })), "non bloqué => effet");
    assert.ok(calls.length > 0 && calls.every((c) => typeof c === "string"));
    q.stop();
    assert.equal(q.relationshipStore, null, "store vidé par stop()");
    // absent
    const e2 = makeRecvEnv({ channels: CH });
    e2.plugin.start();
    assert.equal(e2.toasts.length, 0, "RelationshipStore absent : aucun toast");
    assert.equal(e2.dispatcher.count("MESSAGE_CREATE"), 1, "réception active");
    assert.ok(effect(e2, msg("[WIZZ]")), "absent => effet normal");
    e2.plugin.stop();
    // sans isBlocked
    const e3 = makeRecvEnv({ channels: CH, relStore: {} });
    e3.plugin.start();
    assert.equal(e3.toasts.length, 0);
    assert.ok(effect(e3, msg("[WIZZ]")), "sans isBlocked => effet normal");
    e3.plugin.stop();
    // isBlocked qui lève : on ne filtre pas (choix documenté), ni exception ni toast
    const e4 = makeRecvEnv({ channels: CH, relStore: { isBlocked: () => { throw new Error("KO"); } } });
    e4.plugin.start();
    assert.doesNotThrow(() => e4.dispatcher.dispatch("MESSAGE_CREATE", msg("[WIZZ]"))); e4.plugin.endShake();
    assert.ok(effect(e4, msg("[WIZZ]", { author: "carol" })), "isBlocked lève => pas de filtre");
    assert.equal(e4.toasts.length, 0, "aucun toast");
    e4.plugin.stop();
    // getStore qui lève pour RelationshipStore seul
    const e5 = makeRecvEnv({ channels: CH });
    const gs = e5.wp.getStore; e5.wp.getStore = (n) => { if (n === "RelationshipStore") throw new Error("KO"); return gs.call(e5.wp, n); };
    e5.plugin.start();
    assert.equal(e5.toasts.length, 0); assert.equal(e5.dispatcher.count("MESSAGE_CREATE"), 1);
    assert.ok(effect(e5, msg("[WIZZ]")));
    e5.plugin.stop();
  }

  // --- âge du message (rejeu RESUME) ---
  {
    const e = makeRecvEnv({ channels: CH });
    const q = e.plugin; q.start();
    const at = (ageMs, extra = {}) => { const m = msg("[WIZZ]", extra); m.message.timestamp = new Date(e.clock.t - ageMs).toISOString(); return m; };
    assert.ok(nothing(e, at(5 * 60000)), "vieux de 5 min => rien");
    assert.equal(q.lastWizzBySender.size, 0, "filtre d'âge ne consomme pas le cooldown");
    assert.ok(effect(e, at(10000)), "vieux de 10 s => effet");
    e.clock.t += 20000;
    const none = msg("[WIZZ]"); assert.ok(effect(e, none), "timestamp absent => effet");
    e.clock.t += 20000;
    for (const bad of ["n'importe quoi", "", null, 12, {}, []]) {
      const m = msg("[WIZZ]"); m.message.timestamp = bad;
      assert.ok(effect(e, m), "timestamp illisible => effet : " + JSON.stringify(bad));
      e.clock.t += 20000;
    }
    assert.ok(effect(e, at(-60000)), "futur => effet");
    e.clock.t += 20000;
    assert.ok(effect(e, at(120000)), "exactement 120 s => effet (on filtre au-delà)");
    e.clock.t += 20000;
    assert.ok(nothing(e, at(120001)), "120,001 s => rien");
    assert.ok(effect(e, at(120000, { author: "carol" })));
    q.stop();
  }

  // --- réglages keyword / receiveCooldown ---
  {
    const e = makeRecvEnv({ channels: CH });
    const q = e.plugin; q.start();
    // panneau via makeSettingsEnv (valeurs initiales, ids, types)
    const s = makeSettingsEnv(code);
    s.plugin.start(); s.plugin.getSettingsPanel();
    const props = s.panels[0];
    const kw = settingById(props, "keyword"), cd = settingById(props, "receiveCooldown");
    assert.equal(kw.type, "text"); assert.equal(kw.value, "[WIZZ]"); assert.equal(kw.maxLength, 64, "maxLength visible dans le panneau");
    assert.equal(cd.type, "slider"); assert.equal(cd.value, 10); assert.equal(cd.min, 0); assert.equal(cd.max, 300);
    props.onChange(null, "keyword", "  !!  ");
    assert.equal(s.plugin.keyword, "!!", "trim à l'enregistrement");
    assert.equal(s.saves.at(-1)[1].keyword, "!!");
    props.onChange(null, "keyword", "   ");
    assert.equal(s.plugin.keyword, "[WIZZ]", "vide -> défaut");
    assert.equal(s.saves.at(-1)[1].keyword, "[WIZZ]");
    props.onChange(null, "keyword", 12);
    assert.equal(s.plugin.keyword, "[WIZZ]");
    props.onChange(null, "keyword", "y".repeat(100));
    assert.equal(s.plugin.keyword.length, 64);
    props.onChange(null, "receiveCooldown", 45);
    assert.equal(s.plugin.receiveCooldown, 45);
    assert.equal(s.saves.at(-1)[1].receiveCooldown, 45);
    props.onChange(null, "receiveCooldown", "12");
    assert.equal(s.plugin.receiveCooldown, 12);
    props.onChange(null, "receiveCooldown", 7.6);
    assert.equal(s.plugin.receiveCooldown, 8, "entier");
    props.onChange(null, "receiveCooldown", 9999); assert.equal(s.plugin.receiveCooldown, 300);
    props.onChange(null, "receiveCooldown", -4); assert.equal(s.plugin.receiveCooldown, 0);
    props.onChange(null, "receiveCooldown", "abc"); assert.equal(s.plugin.receiveCooldown, 10);
    props.onChange(null, "receiveCooldown", NaN); assert.equal(s.plugin.receiveCooldown, 10);
    props.onChange(null, "receiveCooldown", Infinity); assert.equal(s.plugin.receiveCooldown, 300);
    props.onChange(null, "receiveCooldown", null); assert.equal(s.plugin.receiveCooldown, 10);
    // persistance
    props.onChange(null, "keyword", "pouet"); props.onChange(null, "receiveCooldown", 0);
    const s2 = makeSettingsEnv(code, { stored: s.store.get("settings") });
    s2.plugin.start();
    assert.equal(s2.plugin.keyword, "pouet"); assert.equal(s2.plugin.receiveCooldown, 0);
    s2.plugin.getSettingsPanel();
    assert.equal(settingById(s2.panels[0], "keyword").value, "pouet");
    assert.equal(settingById(s2.panels[0], "receiveCooldown").value, 0);
    s2.plugin.stop(); s.plugin.stop();
    // application immédiate à l'instance en cours
    q.onSettingChange(null, "keyword", "go");
    assert.ok(effect(e, msg("go")), "keyword appliqué immédiatement");
    assert.ok(nothing(e, msg("[WIZZ]")));
    // corruption
    for (const bad of [{ keyword: 5, receiveCooldown: "x" }, { keyword: null, receiveCooldown: null }, { keyword: {}, receiveCooldown: {} }, { receiveCooldown: 1e9 }, { receiveCooldown: -1 }, { receiveCooldown: 2.5 }, null, "x", [1]]) {
      const ec = makeRecvEnv({ channels: CH, stored: bad });
      assert.doesNotThrow(() => ec.plugin.start());
      assert.equal(ec.plugin.keyword, "[WIZZ]");
      const exp = bad && bad.receiveCooldown === 1e9 ? 300 : bad && bad.receiveCooldown === -1 ? 0 : bad && bad.receiveCooldown === 2.5 ? 3 : 10;
      assert.equal(ec.plugin.receiveCooldown, exp, "cooldown corrompu : " + JSON.stringify(bad));
      ec.plugin.stop();
    }
    q.stop();
  }

  // --- marque invisible + réglage buttonOnly (réception) ---
  {
    const e = makeRecvEnv({ channels: CH });
    const q = e.plugin; q.start();
    assert.equal(q.buttonOnly, true, "buttonOnly vrai par défaut");
    const step = () => { e.clock.t += 20000; };
    assert.ok(effect(e, msg("[WIZZ]")), "marqué + buttonOnly => effet"); step();
    assert.ok(nothing(e, msg("[WIZZ]", { plain: true })), "non marqué + buttonOnly => rien");
    assert.ok(nothing(e, msg(MARK, { plain: true })), "marque seule => rien");
    assert.ok(nothing(e, msg(" " + MARK + MARK + " ", { plain: true })), "marques + espaces seuls => rien");
    assert.ok(nothing(e, msg("")), "marque seule (msg) => rien");
    assert.ok(nothing(e, msg("salut [WIZZ]" + MARK + " ça va", { plain: true })), "mot-clé dans une phrase avec marque => rien");
    assert.ok(nothing(e, msg("salut [WIZZ]")), "mot-clé dans une phrase, marqué => rien");
    assert.ok(nothing(e, msg("[wizz]")), "casse différente + marque => rien");
    assert.ok(effect(e, msg("  [WIZZ]  \n")), "espaces autour avec marque => effet"); step();
    assert.ok(effect(e, msg(MARK + "[WIZZ]", { plain: true })), "marque avant le mot-clé => effet"); step();
    assert.ok(effect(e, msg("[WIZZ]" + MARK.slice(0, 2) + MARK.slice(2), { plain: true })), "marque en fin => effet"); step();
    // marque PARTIELLE (au moins un des 4 caractères) : Discord peut en retirer une partie => effet avec buttonOnly (D1)
    {
      const C = ["\u200B", "\u200C", "\u200D", "\u2060"];
      const partials = [[0], [1], [2], [3], [0, 1], [1, 2], [2, 3], [0, 3], [0, 1, 2], [1, 2, 3], [0, 2, 3], [0, 1, 3]]; // 1, 2 et 3 caractères
      for (const idx of partials) {
        const m = idx.map((i) => C[i]).join("");
        const cp = "U+" + idx.map((i) => C[i].charCodeAt(0).toString(16).toUpperCase()).join("+");
        assert.ok(effect(e, msg("[WIZZ]" + m, { plain: true })), "marque partielle " + cp + " (fin) + buttonOnly => effet"); step();
        assert.ok(effect(e, msg(m + "[WIZZ]", { plain: true })), "marque partielle " + cp + " (début) + buttonOnly => effet"); step();
      }
      // marque COMPLÈTE : texte identique => effet ; marque seule (partielle ou complète) => rien
      assert.ok(effect(e, msg("[WIZZ]" + MARK, { plain: true })), "marque complète => effet"); step();
      for (const c of C.concat([MARK, C[0] + C[3]])) assert.ok(nothing(e, msg(c, { plain: true })), "marque seule => rien");
      // caractère invisible HORS marque (U+FEFF) : retiré du contenu mais ne vaut pas marque => rien avec buttonOnly
      assert.ok(nothing(e, msg("[WIZZ]\uFEFF", { plain: true })), "U+FEFF seul ne vaut pas marque => rien avec buttonOnly");
      assert.ok(effect(e, msg("[WIZZ]\uFEFF" + C[1], { plain: true })), "U+FEFF + un caractère de marque => effet"); step();
      // invisible AU MILIEU du mot-clé : cleaned === keyword => déclenche (comportement défini et documenté dans plugin.js)
      assert.ok(effect(e, msg("[WI" + C[0] + "ZZ]", { plain: true })), "invisible de marque au milieu => effet (cleaned === keyword)"); step();
      assert.ok(nothing(e, msg("[WI\uFEFFZZ]", { plain: true })), "U+FEFF au milieu sans marque + buttonOnly => rien");
      assert.ok(effect(e, msg("[WI\uFEFFZZ]" + C[2], { plain: true })), "U+FEFF au milieu + marque => effet"); step();
      assert.ok(nothing(e, msg("[WI ZZ]" + MARK, { plain: true })), "espace (visible) au milieu => rien");
    }
    // buttonOnly = false : avec ou sans marque
    q.onSettingChange(null, "buttonOnly", false);
    assert.equal(q.buttonOnly, false);
    assert.equal(e.saves.at(-1)[1].buttonOnly, false, "persisté");
    assert.ok(effect(e, msg("[WIZZ]", { plain: true })), "non marqué + buttonOnly=false => effet"); step();
    assert.ok(effect(e, msg("[WIZZ]")), "marqué + buttonOnly=false => effet"); step();
    assert.ok(nothing(e, msg(MARK, { plain: true })), "marque seule + buttonOnly=false => rien");
    assert.ok(nothing(e, msg("", { plain: true })), "vide + buttonOnly=false => rien");
    assert.ok(nothing(e, msg("salut [WIZZ]", { plain: true })), "phrase + buttonOnly=false => rien");
    assert.ok(nothing(e, msg("[wizz]" + MARK)), "casse + buttonOnly=false => rien");
    // filtres inchangés
    assert.ok(nothing(e, msg("[WIZZ]", { author: "me" })), "soi-même => rien");
    assert.ok(nothing(e, msg("[WIZZ]", { channelId: "srv1" })), "serveur => rien");
    assert.ok(nothing(e, msg("[WIZZ]", { optimistic: true })), "optimiste => rien");
    // cooldown inchangé
    assert.ok(effect(e, msg("[WIZZ]")), "1er wizz"); e.clock.t += 1000;
    assert.ok(nothing(e, msg("[WIZZ]")), "cooldown de réception inchangé");
    step();
    // réactivation
    q.onSettingChange(null, "buttonOnly", true);
    assert.ok(nothing(e, msg("[WIZZ]", { plain: true })), "buttonOnly remis : non marqué => rien");
    assert.ok(effect(e, msg("[WIZZ]")), "buttonOnly remis : marqué => effet"); step();
    // valeur invalide via le panneau => conserve l'état courant (bool) ; jamais non-booléen
    q.onSettingChange(null, "buttonOnly", "oui");
    assert.equal(q.buttonOnly, true, "valeur non booléenne ignorée");
    // mot-clé personnalisé avec marque
    q.onSettingChange(null, "keyword", "!bzz");
    assert.ok(effect(e, msg("!bzz")), "mot-clé personnalisé + marque => effet"); step();
    assert.ok(nothing(e, msg("!bzz", { plain: true })), "mot-clé personnalisé sans marque => rien");
    assert.ok(nothing(e, msg("[WIZZ]")), "ancien mot-clé => rien");
    q.stop();
    // jamais de contenu journalisé / stocké
    assert.ok(!JSON.stringify(e.logs).includes("bzz"));
  }

  // --- réglage buttonOnly : panneau, persistance, valeurs corrompues ---
  {
    const e = makeSettingsEnv(code);
    e.plugin.start();
    e.plugin.getSettingsPanel();
    const it = settingById(e.panels[0], "buttonOnly");
    assert.equal(it.type, "switch");
    assert.equal(it.value, true);
    assert.equal(it.name, "Wizz uniquement via le bouton (ignorer le texte tapé à la main)");
    assert.match(it.note, /dernière version/);
    e.panels[0].onChange(null, "buttonOnly", false);
    assert.equal(e.plugin.buttonOnly, false);
    assert.equal(e.saves.at(-1)[1].buttonOnly, false);
    const e2 = makeSettingsEnv(code, { stored: e.store.get("settings") });
    e2.plugin.start();
    assert.equal(e2.plugin.buttonOnly, false, "persistance");
    e2.plugin.getSettingsPanel();
    assert.equal(settingById(e2.panels[0], "buttonOnly").value, false);
    e2.plugin.stop(); e.plugin.stop();
    for (const bad of ["oui", 1, 0, null, {}, [], "false", undefined]) {
      const ec = makeSettingsEnv(code, { stored: { buttonOnly: bad } });
      ec.plugin.start();
      assert.equal(ec.plugin.buttonOnly, true, "corrompu => défaut true : " + JSON.stringify(bad));
      ec.plugin.stop();
    }
    const ed = makeSettingsEnv(code, { stored: { volume: 0.3 } }); // ancien fichier sans buttonOnly
    ed.plugin.start(); assert.equal(ed.plugin.buttonOnly, true, "absent => true"); ed.plugin.stop();
    clean();
  }
  console.log("réception OK");
}

// ======================= Bouton d'envoi (étape 7) =======================
{
  const SEL_CONT = '[class*="channelTextArea"] [class*="buttons_"]';
  const SEL_EXPR = ".expression-picker-chat-input-button";
  const SEL_BTN = "[data-wizz-send]";
  const TOAST_MISSING = (n) => "Wizz : bouton d'envoi désactivé, module Discord introuvable (" + n + ")";

  // Mini-moteur de sélecteurs : liste (virgules), descendants (espace), et par élément : balise, #id, .classe,
  // [attr], [attr="v"], [attr*="v"], [attr^="v"]. Tout le reste (>, :, ~, +) lève : le test ne ment pas.
  const splitTop = (str, sep) => { // coupe sur `sep` hors crochets
    const out = []; let cur = ""; let depth = 0;
    for (const ch of str) {
      if (ch === "[") depth++; else if (ch === "]") depth--;
      if (depth === 0 && (sep === " " ? /\s/.test(ch) : ch === sep)) { if (cur !== "") out.push(cur); cur = ""; } else cur += ch;
    }
    if (cur !== "") out.push(cur);
    return out.map((x) => x.trim()).filter(Boolean);
  };
  const parseCompound = (c) => {
    const preds = []; let i = 0;
    const m0 = /^[a-zA-Z][a-zA-Z0-9-]*/.exec(c);
    if (m0) { preds.push({ k: "tag", v: m0[0].toLowerCase() }); i = m0[0].length; }
    while (i < c.length) {
      const rest = c.slice(i); let m;
      if ((m = /^\.([A-Za-z0-9_-]+)/.exec(rest))) preds.push({ k: "class", v: m[1] });
      else if ((m = /^#([A-Za-z0-9_-]+)/.exec(rest))) preds.push({ k: "id", v: m[1] });
      else if ((m = /^\[([a-zA-Z-]+)(?:([*^]?=)"([^"]*)")?\]/.exec(rest))) preds.push({ k: "attr", n: m[1], op: m[2] ?? null, v: m[3] });
      else throw new Error("sélecteur non supporté par le DOM factice : " + c);
      i += m[0].length;
    }
    if (preds.length === 0) throw new Error("sélecteur vide : " + c);
    return preds;
  };
  const parseSelector = (sel) => splitTop(sel, ",").map((g) => splitTop(g, " ").map(parseCompound));
  const matchCompound = (n, preds) => preds.every((p) => {
    if (p.k === "tag") return n.tag === p.v;
    if (p.k === "class") return n.cls.has(p.v);
    if (p.k === "id") return n.getAttribute("id") === p.v;
    const v = p.n === "class" ? n.className : n.getAttribute(p.n);
    if (v === null) return false;
    if (p.op === null) return true;
    if (p.op === "=") return v === p.v;
    if (p.op === "*=") return v.includes(p.v);
    return v.startsWith(p.v); // ^=
  });
  const matchesSel = (n, sel) => parseSelector(sel).some((chain) => {
    if (!matchCompound(n, chain[chain.length - 1])) return false;
    let a = n.parentNode;
    for (let k = chain.length - 2; k >= 0; k--) {
      while (a && !matchCompound(a, chain[k])) a = a.parentNode;
      if (!a) return false;
      a = a.parentNode;
    }
    return true;
  });

  // DOM factice maison : arbre réel, listeners, vrai évaluateur de sélecteurs (voir ci-dessus).
  class FNode {
    constructor(tag, doc) {
      this.tag = tag; this.doc = doc; this.tag = String(tag).toLowerCase(); this.attrs = new Map(); this.children = []; this.parentNode = null;
      this.l = new Map(); this.cls = new Set(); this.innerHTML = "";
      this.classList = { add: (c) => this.cls.add(c), remove: (c) => this.cls.delete(c), contains: (c) => this.cls.has(c) };
      doc.nodes.push(this);
    }
    set className(v) { this.cls = new Set(String(v).split(/\s+/).filter(Boolean)); }
    get className() { return [...this.cls].join(" "); }
    setAttribute(k, v) { this.attrs.set(k, String(v)); }
    getAttribute(k) { return this.attrs.has(k) ? this.attrs.get(k) : null; }
    addEventListener(t, f) { if (!this.l.has(t)) this.l.set(t, new Set()); this.l.get(t).add(f); }
    removeEventListener(t, f) { this.l.get(t)?.delete(f); }
    get listenerCount() { return [...this.l.values()].reduce((n, s) => n + s.size, 0); }
    get firstChild() { return this.children[0] ?? null; }
    get parentElement() { return this.parentNode; }
    get isConnected() { let n = this; while (n.parentNode) n = n.parentNode; return n === this.doc.root; }
    insertBefore(n, ref) {
      n.remove();
      const i = ref ? this.children.indexOf(ref) : this.children.length;
      this.children.splice(i < 0 ? this.children.length : i, 0, n);
      n.parentNode = this;
      return n;
    }
    appendChild(n) { return this.insertBefore(n, null); }
    removeChild(n) { const i = this.children.indexOf(n); if (i >= 0) this.children.splice(i, 1); n.parentNode = null; return n; }
    remove() { if (this.parentNode) this.parentNode.removeChild(this); }
    descendants() { const out = []; const walk = (n) => { for (const c of n.children) { out.push(c); walk(c); } }; walk(this); return out; }
    matches(sel) { return matchesSel(this, sel); }
    closest(sel) { for (let n = this; n; n = n.parentNode) if (n.matches(sel)) return n; return null; }
    querySelectorAll(sel) { this.doc.queries.push(sel); return this.descendants().filter((n) => n.matches(sel)); }
  }

  function makeBtnEnv({ src = code, channels, selected = "dm1", noSelected = false, noActions = false, noChannelStore = false, getByKeysThrows = false, noDelete = false, fallbackDelete = false, stored, noRoot = false, noMO = false, dispatcher = makeFlux() } = {}) {
    const env = {
      toasts: [], warns: 0, sends: [], clock: { t: 5_000_000 }, selected, dispatcher, saves: [], store: new Map(), styles: new Map(),
      channels: channels ?? { dm1: { type: 1 }, grp1: { type: 3 }, srv1: { type: 0 }, news: { type: 5 } },
      timers: new Map(), nextId: 1, observers: [], sendImpl: null, observeThrows: false, handled: 0,
    };
    if (stored !== undefined) env.store.set("settings", stored);
    const doc = { nodes: [], root: null, queries: [] };
    doc.createElement = (tag) => new FNode(tag, doc);
    doc.root = doc.createElement("div");
    doc.root.setAttribute("id", "app-mount");
    doc.querySelector = (s) => (noRoot ? null : doc.root.matches(s) ? doc.root : doc.root.querySelectorAll(s)[0] ?? null);
    doc.querySelectorAll = (s) => doc.root.querySelectorAll(s);
    doc.getElementById = () => null;
    doc.body = noRoot ? null : doc.root;
    env.doc = doc;
    class MO extends FakeMO {
      constructor(cb) { super(cb); env.observers.push(this); }
      observe(t, o) { if (env.observeThrows) throw new Error("observe KO"); super.observe(t, o); }
    }
    env.deletes = []; env.deleteImpl = null;
    const delFn = (...a) => { env.deletes.push(a); return env.deleteImpl ? env.deleteImpl(...a) : Promise.resolve(); };
    const actions = {
      sendMessage: (...a) => { env.sends.push(a); return env.sendImpl ? env.sendImpl(...a) : Promise.resolve({ ok: true }); },
      deleteMessage: noDelete || fallbackDelete ? undefined : delFn,
    };
    const stores = {
      UserStore: { getCurrentUser: () => ({ id: "me" }) },
      ChannelStore: noChannelStore ? undefined : { getChannel: (id) => env.channels[id] },
      SelectedChannelStore: noSelected ? undefined : { getChannelId: () => env.selected },
    };
    const wp = {
      getStore: (n) => stores[n],
      getByKeys: (...a) => {
        if (getByKeysThrows && (a[0] === "sendMessage" || a[0] === "editMessage")) throw new Error("getByKeys KO");
        if (a[0] === "sendMessage" || a[0] === "editMessage") return noActions ? undefined : actions;
        if (a[0] === "dispatch") return dispatcher;
        if (a[0] === "deleteMessage" && a[1] === "startEditMessage") return fallbackDelete ? { deleteMessage: delFn } : undefined;
        return undefined; // clés inconnues : undefined (stub non complaisant)
      },
    };
    class Api extends BdApi {
      get Webpack() { return wp; }
      get Logger() { return { debug() {}, info() {}, error() {}, warn() { env.warns++; } }; }
      get UI() { return { showToast: (m, o) => env.toasts.push([m, o]), buildSettingsPanel: (props) => ({ reactElement: true, props }) }; }
      get Data() { return { load: (k) => env.store.get(k), save: (k, v) => { env.saves.push([k, v]); env.store.set(k, JSON.parse(JSON.stringify(v))); } }; }
      get DOM() { return { addStyle: (id, css) => env.styles.set(id, css), removeStyle: (id) => env.styles.delete(id) }; }
    }
    const m = { exports: {} };
    vm.runInNewContext(src, {
      module: m, BdApi: Api, document: doc, window: {}, console, MutationObserver: noMO ? undefined : MO,
      setTimeout: (fn, ms) => { const id = env.nextId++; env.timers.set(id, { fn, ms }); return id; },
      clearTimeout: (id) => { env.timers.delete(id); },
      Date: { now: () => env.clock.t, parse: Date.parse },
      Audio: class { play() { return Promise.resolve(); } pause() {} removeAttribute() {} load() {} addEventListener() {} },
      Blob: class {}, URL: { createObjectURL: () => "blob:x", revokeObjectURL() {} },
      atob: (x) => Buffer.from(x, "base64").toString("binary"), Uint8Array, Promise, Number, Math,
    });
    env.Wizz = m.exports;
    env.plugin = new m.exports({ name: "Wizz" });
    // helpers
    // Hiérarchie réelle (classes hachées plausibles) : form > div[class*=channelTextArea] > div[class*=buttons_] > bouton.
    // `parent` : nœud d'accueil (défaut : racine). `form: false` : sans <form>. kind "expr" : sans conteneur buttons_,
    // le bouton .expression-picker-chat-input-button est alors dans un div anonyme (repli).
    const mk = (tag, cls, attrs = {}) => { const n = doc.createElement(tag); if (cls) n.className = cls; for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, v); return n; };
    env.mk = mk;
    env.addBar = (kind = "buttons", { parent = doc.root, form = true } = {}) => {
      const top = form ? mk("form", "form__a1b2c") : mk("div", "wrap__d4e5f");
      const area = mk("div", "channelTextArea__74017 textArea__x");
      const bar = kind === "buttons" ? mk("div", "buttons__74017") : mk("div", "inner__q");
      const gift = kind === "buttons" ? mk("div", "gift__z") : mk("div", "expression-picker-chat-input-button button__k");
      bar.appendChild(gift); area.appendChild(bar); top.appendChild(area); parent.appendChild(top);
      bar.wrapper = top;
      return bar;
    };
    env.queries = () => doc.queries;
    env.otherZone = (zone) => { // zone de saisie non principale : { popout | dialog | edit | profileClass } > form > barre
      const host = zone === "popout" ? mk("div", "outer user-profile-popout")
        : zone === "dialog" ? mk("div", "layer", { role: "dialog" })
        : zone === "edit" ? mk("li", "messageListItem__q", { id: "chat-messages-123-456" })
        : zone === "userProfile" ? mk("div", "userProfileInner__x")
        : zone === "popoutClass" ? mk("div", "popoutWrapper__x")
        : mk("div", "modalRoot__x");
      doc.root.appendChild(host);
      return env.addBar("buttons", { parent: host });
    };
    env.buttons = () => doc.root.querySelectorAll(SEL_BTN);
    env.liveObservers = () => env.observers.filter((o) => !o.disconnected);
    env.btnListeners = () => doc.nodes.filter((n) => n.attrs.has("data-wizz-send")).reduce((n, b) => n + b.listenerCount, 0);
    env.fire = (pred) => { for (const [id, t] of [...env.timers]) if (pred(t)) { env.timers.delete(id); t.fn(); } };
    env.fireScan = () => env.fire((t) => t.ms < 1000);
    env.fireAll = () => env.fire(() => true);
    env.settle = () => { env.liveObservers().forEach((o) => o.trigger()); env.fireScan(); };
    env.click = (b = env.buttons()[0]) => { for (const f of [...(b.l.get("click") ?? [])]) f({ preventDefault() {} }); };
    return env;
  }
  const toastTexts = (e) => e.toasts.map((t) => t[0]);
  const MARK = "\u200B\u200C\u200D\u2060"; // = WIZZ_MARK
  const wizzEvent = (author = "bob") => ({ type: "MESSAGE_CREATE", channelId: "dm1", message: { id: "m", content: "[WIZZ]" + MARK, author: { id: author }, channel_id: "dm1" } });

  // --- apparition : MP, groupe, pas serveur ; une seule fois par barre ---
  {
    const e = makeBtnEnv();
    const q = e.plugin;
    q.start();
    assert.equal(e.toasts.length, 0);
    assert.equal(e.liveObservers().length, 1, "un MutationObserver actif");
    assert.equal(e.observers[0].observing[0], e.doc.root, "observe #app-mount");
    assert.ok(e.styles.has("wizz-send-style"), "style du bouton via Api.DOM.addStyle");
    assert.equal(e.buttons().length, 0, "pas de barre : pas de bouton");
    const bar = e.addBar();
    e.settle();
    assert.equal(e.buttons().length, 1, "MP (type 1) : un bouton");
    const b = e.buttons()[0];
    assert.equal(b.parentNode, bar, "bouton dans le conteneur des boutons de la barre");
    assert.equal(bar.children[0], b, "inséré en tête des boutons");
    assert.equal(b.getAttribute("aria-label"), "Envoyer un wizz");
    assert.equal(b.getAttribute("title"), "Envoyer un wizz");
    assert.equal(b.getAttribute("role"), "button");
    assert.match(b.innerHTML, /^<svg /, "icône SVG inline");
    assert.ok(b.cls.has("wizz-send-button") && !b.cls.has("wizz-send-disabled"));
    // re-scans répétés : jamais deux boutons
    for (let i = 0; i < 5; i++) e.settle();
    q.sendButtonModule.scan(); q.sendButtonModule.scan();
    assert.equal(e.buttons().length, 1, "pas deux fois après re-scan");
    assert.equal(e.btnListeners(), 2, "click + keydown, une seule fois");
    // re-render de Discord : la barre est remplacée
    bar.remove();
    const bar2 = e.addBar();
    e.settle(); e.settle();
    assert.equal(e.buttons().length, 1, "pas de doublon après re-render");
    assert.equal(e.buttons()[0].parentNode, bar2);
    assert.equal(e.btnListeners(), 2, "listeners de l'ancien bouton retirés");
    // re-render qui recrée le conteneur en gardant le bouton orphelin (cloné) : doublon dans une même barre
    const stray = e.doc.createElement("div"); stray.setAttribute("data-wizz-send", "1"); bar2.appendChild(stray);
    e.settle();
    assert.equal(e.buttons().length, 1, "doublon dans une même barre éliminé");
    // deux barres principales simultanées : UN seul bouton (la première restante)
    const bar3 = e.addBar();
    e.settle(); e.settle();
    assert.equal(e.buttons().length, 1, "plusieurs conteneurs acceptables : un seul bouton");
    assert.equal(e.buttons()[0].parentNode, bar2, "dans le premier");
    assert.ok(bar3.children.every((c) => !c.attrs.has("data-wizz-send")));
    bar2.wrapper.remove(); e.settle(); // la première disparaît : le bouton passe dans la suivante
    assert.equal(e.buttons().length, 1);
    assert.equal(e.buttons()[0].parentNode, bar3);
    // repli : pas de conteneur buttons_, mais des boutons d'expression
    const e2 = makeBtnEnv(); e2.plugin.start();
    const eb = e2.addBar("expr"); e2.settle();
    assert.equal(e2.buttons().length, 1, "repli par .expression-picker-chat-input-button");
    assert.equal(e2.buttons()[0].parentNode, eb);
    e2.plugin.stop();
    q.stop();
    assert.equal(e.buttons().length, 0);
  }

  // --- barre PRINCIPALE seulement : pas de bouton dans profil / dialogue / édition / modale / hors <form> ---
  {
    for (const zone of ["popout", "dialog", "edit", "userProfile", "popoutClass", "modal"]) {
      const e = makeBtnEnv(); e.plugin.start();
      e.otherZone(zone); e.settle();
      assert.equal(e.buttons().length, 0, "aucun bouton dans la zone : " + zone);
      e.otherZone(zone); // une 2e zone du même type : toujours rien
      e.settle();
      assert.equal(e.buttons().length, 0, zone);
      // la barre principale, ajoutée APRÈS, reçoit le seul bouton
      const main = e.addBar(); e.settle();
      assert.equal(e.buttons().length, 1, "barre principale + zone " + zone);
      assert.equal(e.buttons()[0].parentNode, main);
      e.plugin.stop();
      // et avant
      const e2 = makeBtnEnv(); e2.plugin.start();
      const main2 = e2.addBar(); e2.otherZone(zone); e2.settle(); e2.settle();
      assert.equal(e2.buttons().length, 1); assert.equal(e2.buttons()[0].parentNode, main2);
      e2.plugin.stop();
      // repli (boutons d'expression) : même filtrage, rien dans la zone
      const e3 = makeBtnEnv(); e3.plugin.start();
      const hostZ = zone === "popout" ? e3.mk("div", "user-profile-popout") : zone === "dialog" ? e3.mk("div", "", { role: "dialog" })
        : zone === "edit" ? e3.mk("li", "", { id: "chat-messages-1-2" }) : zone === "userProfile" ? e3.mk("div", "userProfileX") : zone === "popoutClass" ? e3.mk("div", "popoutY") : e3.mk("div", "modalZ");
      e3.doc.root.appendChild(hostZ); e3.addBar("expr", { parent: hostZ }); e3.settle();
      assert.equal(e3.buttons().length, 0, "repli : rien dans la zone " + zone);
      e3.plugin.stop();
    }
    // sans <form> : refusé (principal et repli)
    const e = makeBtnEnv(); e.plugin.start();
    e.addBar("buttons", { form: false }); e.addBar("expr", { form: false }); e.settle();
    assert.equal(e.buttons().length, 0, "hors <form> : aucun bouton");
    e.plugin.stop();
    // repli : s'applique si la recherche principale ne donne RIEN APRÈS filtrage (zone exclue seule), pas « liste brute vide »
    const e2 = makeBtnEnv(); e2.plugin.start();
    e2.otherZone("popout"); const fb = e2.addBar("expr"); e2.settle();
    assert.equal(e2.buttons().length, 1, "principal filtré à vide : repli appliqué");
    assert.equal(e2.buttons()[0].parentNode, fb);
    e2.plugin.stop();
    // repli : jamais tenté quand la recherche principale trouve (aucune requête sur le sélecteur d'expression)
    const e3 = makeBtnEnv(); e3.plugin.start();
    const m3 = e3.addBar(); e3.addBar("expr"); e3.doc.queries.length = 0; e3.settle();
    assert.ok(!e3.queries().includes(SEL_EXPR), "repli non tenté si le principal a trouvé");
    assert.equal(e3.buttons().length, 1); assert.equal(e3.buttons()[0].parentNode, m3);
    e3.plugin.stop();
    // plusieurs barres de repli : un seul bouton
    const e4 = makeBtnEnv(); e4.plugin.start();
    const f1 = e4.addBar("expr"); e4.addBar("expr"); e4.settle();
    assert.equal(e4.buttons().length, 1, "repli : un seul conteneur"); assert.equal(e4.buttons()[0].parentNode, f1);
    e4.plugin.stop();
    // le moteur de sélecteurs lui-même (garde-fou du DOM factice)
    const d = makeBtnEnv().doc; const f = d.createElement("form"); f.className = "a"; const x = d.createElement("div"); x.className = "channelTextArea_q"; const y = d.createElement("div"); y.className = "buttons_z";
    d.root.appendChild(f); f.appendChild(x); x.appendChild(y);
    assert.deepEqual(d.root.querySelectorAll(SEL_CONT), [y]); assert.equal(y.closest("form"), f); assert.equal(y.closest('[id^="chat-"]'), null);
    assert.equal(d.root.querySelectorAll('[class*="buttons_"] [class*="channelTextArea"]').length, 0, "l'ordre des descendants compte");
    assert.throws(() => d.root.querySelectorAll("a > b"), /non supporté/);
  }
  {
    const e = makeBtnEnv({ selected: "grp1" });
    e.plugin.start(); e.addBar(); e.settle();
    assert.equal(e.buttons().length, 1, "groupe (type 3) : un bouton");
    e.plugin.stop();
    for (const sel of ["srv1", "news", "inconnu", null, ""]) {
      const e2 = makeBtnEnv({ selected: sel });
      e2.plugin.start(); e2.addBar(); e2.settle();
      assert.equal(e2.buttons().length, 0, "pas de bouton pour " + JSON.stringify(sel));
      e2.plugin.stop();
    }
  }

  // --- navigation : CHANNEL_SELECT et mutations ---
  {
    const e = makeBtnEnv({ selected: "srv1" });
    const q = e.plugin; q.start();
    e.addBar(); e.settle();
    assert.equal(e.buttons().length, 0, "salon de serveur : rien");
    assert.equal(e.dispatcher.count("CHANNEL_SELECT"), 1, "abonné à CHANNEL_SELECT");
    e.selected = "dm1";
    e.dispatcher.dispatch("CHANNEL_SELECT", {});
    assert.ok(e.timers.size >= 1, "scan planifié");
    e.fireScan();
    assert.equal(e.buttons().length, 1, "MP : le bouton apparaît à la navigation");
    e.selected = "srv1";
    e.dispatcher.dispatch("CHANNEL_SELECT", {}); e.dispatcher.dispatch("CHANNEL_SELECT", {});
    assert.equal(e.timers.size, 1, "rafale de CHANNEL_SELECT : un seul scan planifié");
    e.fireScan();
    assert.equal(e.buttons().length, 0, "serveur : le bouton disparaît");
    assert.equal(e.btnListeners(), 0);
    e.selected = "grp1"; e.settle();
    assert.equal(e.buttons().length, 1, "groupe : via le MutationObserver seul");
    q.stop();
    assert.equal(e.dispatcher.count("CHANNEL_SELECT"), 0, "désabonné");
    assert.equal(e.timers.size, 0);
  }

  // --- zéro fuite : stop, start->stop->start ---
  {
    const e = makeBtnEnv();
    const q = e.plugin; q.start();
    e.addBar(); e.settle();
    e.click(); await tick(); // cooldown armé : un timer de réactivation
    assert.ok(e.timers.size >= 1, "timer de cooldown armé");
    e.dispatcher.dispatch("CHANNEL_SELECT", {}); // + un scan planifié
    const b = e.buttons()[0];
    const handlers = [...b.l.get("click")];
    q.stop();
    assert.equal(e.buttons().length, 0, "stop : bouton retiré du DOM");
    assert.equal(b.isConnected, false);
    assert.equal(e.liveObservers().length, 0, "stop : observer déconnecté");
    assert.ok(e.observers.every((o) => o.disconnected));
    assert.equal(e.btnListeners(), 0, "stop : listeners retirés");
    assert.equal(e.timers.size, 0, "stop : 0 timer (réactivation et scan annulés)");
    assert.equal(e.styles.size, 0, "stop : styles retirés");
    assert.equal(e.dispatcher.count("CHANNEL_SELECT"), 0);
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 0);
    // clic résiduel après stop : rien
    const n = e.sends.length;
    for (const h of handlers) h({ preventDefault() {} });
    await tick();
    assert.equal(e.sends.length, n, "clic résiduel après stop : aucun envoi");
    // start -> stop -> start : un seul bouton
    q.start(); e.settle();
    assert.equal(e.buttons().length, 1);
    q.stop(); assert.equal(e.buttons().length, 0);
    q.start(); q.stop(); q.start(); e.settle(); e.settle();
    assert.equal(e.buttons().length, 1, "start->stop->start : un seul bouton");
    assert.equal(e.liveObservers().length, 1);
    assert.equal(e.btnListeners(), 2);
    q.start(); e.settle(); // start sans stop : toujours un seul
    assert.equal(e.buttons().length, 1, "start répété : un seul bouton");
    assert.equal(e.liveObservers().length, 1);
    assert.equal(e.dispatcher.count("CHANNEL_SELECT"), 1);
    q.stop();
    assert.equal(e.liveObservers().length, 0); assert.equal(e.timers.size, 0); assert.equal(e.btnListeners(), 0);
    assert.equal(e.buttons().length, 0);
    assert.equal(e.toasts.length, 0);
  }

  // --- envoi, cooldown d'envoi de 10 s ---
  {
    const e = makeBtnEnv();
    const q = e.plugin; q.start(); e.addBar(); e.settle();
    const b = e.buttons()[0];
    e.click();
    assert.equal(e.sends.length, 1, "un clic : un envoi");
    assert.equal(e.sends[0][0], "dm1");
    assert.deepEqual(J(e.sends[0][1]), { content: "[WIZZ]" + MARK, tts: false, invalidEmojis: [], validNonShortcutEmojis: [] });
    assert.equal(e.sends[0][2], true, "waitForChannelReady");
    await tick();
    assert.ok(b.cls.has("wizz-send-disabled"), "bouton visuellement désactivé pendant le cooldown");
    assert.equal(b.getAttribute("aria-disabled"), "true");
    assert.equal(e.toasts.length, 0, "envoi réussi : pas de toast");
    e.click();
    assert.equal(e.sends.length, 1, "2e clic pendant 10 s : rien envoyé");
    assert.equal(e.toasts.length, 1);
    assert.equal(e.toasts[0][0], "Wizz : patiente encore 10 s");
    e.clock.t += 3000; e.click();
    assert.equal(e.sends.length, 1);
    assert.equal(e.toasts[1][0], "Wizz : patiente encore 7 s");
    e.clock.t += 6999; e.click();
    assert.equal(e.sends.length, 1, "9,999 s : encore bloqué");
    assert.equal(e.toasts[2][0], "Wizz : patiente encore 1 s");
    // re-render pendant le cooldown : le nouveau bouton naît désactivé
    const bar = b.parentNode; bar.remove(); e.addBar(); e.settle();
    assert.ok(e.buttons()[0].cls.has("wizz-send-disabled"), "nouveau bouton pendant le cooldown : désactivé");
    // fin du cooldown : timers
    e.clock.t += 1;
    e.fireAll();
    assert.ok(!e.buttons()[0].cls.has("wizz-send-disabled"), "réactivé après 10 s");
    assert.equal(e.buttons()[0].getAttribute("aria-disabled"), "false");
    assert.equal([...e.timers.values()].filter((t) => t.ms === 10000).length, 0, "plus de timer de cooldown après réactivation");
    e.click(); await tick();
    assert.equal(e.sends.length, 2, "après 10 s : envoi possible");
    assert.equal(e.toasts.length, 3);
    // le cooldown suit l'horloge même si le timer n'a pas tiré
    e.clock.t += 10000; e.click(); await tick();
    assert.equal(e.sends.length, 3, "horloge > 10 s : envoi possible");
    q.stop();
  }

  // --- le message est EXACTEMENT le mot-clé courant ---
  {
    const e = makeBtnEnv({ stored: { keyword: "  !bzz  " } });
    const q = e.plugin; q.start(); e.addBar(); e.settle();
    e.click(); await tick();
    assert.equal(e.sends[0][1].content, "!bzz" + MARK, "mot-clé chargé (normalisé)");
    q.onSettingChange(null, "keyword", "pouet");
    e.clock.t += 10000; e.fireAll(); e.click(); await tick();
    assert.equal(e.sends[1][1].content, "pouet" + MARK, "le mot-clé envoyé suit le réglage");
    q.onSettingChange(null, "keyword", "   ");
    e.clock.t += 10000; e.fireAll(); e.click(); await tick();
    assert.equal(e.sends[2][1].content, "[WIZZ]" + MARK, "mot-clé vide -> défaut");
    assert.deepEqual(Object.keys(e.sends[2][1]).sort(), ["content", "invalidEmojis", "tts", "validNonShortcutEmojis"]);
    // groupe : envoi vers le bon canal
    e.selected = "grp1"; e.clock.t += 10000; e.fireAll(); e.settle(); e.click(); await tick();
    assert.equal(e.sends[3][0], "grp1");
    // canal devenu serveur sans rescan : un clic n'envoie rien
    e.selected = "srv1"; e.clock.t += 10000; e.fireAll();
    const n = e.sends.length; e.click(); await tick();
    assert.equal(e.sends.length, n, "canal non privé au moment du clic : rien");
    q.stop();
  }

  // --- échecs d'envoi : cooldown NON consommé ---
  {
    const variants = [
      ["rejet", () => Promise.reject(new Error("429 rate limited"))],
      ["exception synchrone", () => { throw new Error("sync boom"); }],
      ["réponse ok:false", () => Promise.resolve({ ok: false, status: 403 })],
    ];
    for (const [name, impl] of variants) {
      const e = makeBtnEnv();
      const q = e.plugin; q.start(); e.addBar(); e.settle();
      const b = e.buttons()[0];
      e.sendImpl = impl;
      assert.doesNotThrow(() => e.click(), name);
      await tick();
      assert.equal(e.sends.length, 1, name);
      assert.equal(e.toasts.length, 1, "toast d'erreur : " + name);
      assert.equal(e.toasts[0][1].type, "error");
      assert.match(e.toasts[0][0], /^Wizz : envoi impossible/);
      assert.ok(!b.cls.has("wizz-send-disabled"), "pas désactivé après échec : " + name);
      assert.equal(e.timers.size, 0, "aucun timer de cooldown : " + name);
      assert.ok(e.warns >= 1, "warn loggé");
      e.click(); await tick();
      assert.equal(e.sends.length, 2, "on peut réessayer tout de suite : " + name);
      e.sendImpl = null; // succès
      e.click(); await tick();
      assert.equal(e.sends.length, 3);
      assert.ok(b.cls.has("wizz-send-disabled"), "cooldown consommé seulement après un succès : " + name);
      q.stop();
    }
    // envoi en vol : un second clic est ignoré ; stop() pendant le vol : rien ensuite
    const e = makeBtnEnv();
    const q = e.plugin; q.start(); e.addBar(); e.settle();
    let res; e.sendImpl = () => new Promise((r) => { res = r; });
    e.click(); e.click(); e.click();
    assert.equal(e.sends.length, 1, "envoi en vol : clics suivants ignorés");
    assert.deepEqual(toastTexts(e), ["Wizz : envoi en cours…"], "clic pendant l'envoi : un seul toast (rate-limité)");
    assert.equal(e.toasts[0][1].type, "info");
    q.stop();
    res({ ok: true }); await tick();
    assert.equal(e.timers.size, 0, "résolution après stop : pas de timer de cooldown (ni de sécurité)");
    assert.equal(e.toasts.length, 1, "résolution après stop : pas de toast de plus");
    // idem pour un rejet tardif
    q.start(); e.settle(); let rej; e.sendImpl = () => new Promise((_, r) => { rej = r; });
    e.click(); q.stop(); rej(new Error("tard")); await tick();
    assert.equal(e.toasts.length, 1, "rejet après stop : pas de toast");
    // un envoi d'une ancienne session ne consomme pas le cooldown de la nouvelle
    q.start(); e.settle(); let res2; e.sendImpl = () => new Promise((r) => { res2 = r; });
    e.click(); q.stop(); q.start(); e.settle(); res2({ ok: true }); await tick();
    assert.ok(!e.buttons()[0].cls.has("wizz-send-disabled"), "ancienne session : cooldown non appliqué");
    assert.equal(e.timers.size, 0);
    q.stop();
  }

  // --- envoi lent : anti-double-envoi dès le clic, toast « en cours », sécurité de 15 s ---
  {
    const BUSY = "Wizz : envoi en cours…";
    const e = makeBtnEnv();
    const q = e.plugin; q.start(); e.addBar(); e.settle();
    let res; e.sendImpl = () => new Promise((r) => { res = r; });
    e.click();
    assert.equal(q.sendButtonModule.sending, true, "sending armé dès le clic");
    assert.equal(e.timers.size, 1, "un timer : la sécurité (15 s)");
    assert.equal([...e.timers.values()][0].ms, 15000);
    assert.equal(e.toasts.length, 0);
    e.click();
    assert.deepEqual(toastTexts(e), [BUSY], "re-clic pendant l'envoi : toast discret");
    e.click(); e.click();
    assert.equal(e.toasts.length, 1, "toast rate-limité");
    e.clock.t += 3000; e.click();
    assert.deepEqual(toastTexts(e), [BUSY, BUSY], "toast à nouveau après l'espacement");
    assert.equal(e.sends.length, 1);
    // 15 s sans réponse : libéré SANS cooldown
    e.fire((t) => t.ms === 15000);
    assert.equal(q.sendButtonModule.sending, false, "sécurité : sending libéré");
    assert.ok(!e.buttons()[0].cls.has("wizz-send-disabled"), "pas de cooldown consommé");
    assert.equal(q.sendCooldownUntil, 0);
    assert.equal(e.timers.size, 0);
    const lateRes = res; // l'ancien envoi, toujours pendant
    e.click(); // nouvel envoi possible
    assert.equal(e.sends.length, 2, "après la sécurité : nouveau clic possible");
    // l'ancien envoi résout tard : sans effet sur le nouvel envoi
    lateRes({ ok: true }); await tick();
    assert.equal(q.sendCooldownUntil, 0, "résultat tardif de l'envoi périmé ignoré");
    assert.equal(q.sendButtonModule.sending, true, "le nouvel envoi reste en cours");
    // un succès normal consomme le cooldown et efface la sécurité
    q.stop(); q.start(); e.settle();
    e.sendImpl = () => Promise.resolve({ ok: true }); e.click(); await tick();
    assert.deepEqual([...e.timers.values()].map((t) => t.ms).sort((a, b) => a - b), [5000, 10000], "succès : timers de diagnostic (5 s) et de cooldown seuls (sécurité effacée)");
    assert.ok(q.sendCooldownUntil > e.clock.t);
    q.stop();

    // échec : sécurité effacée aussi, cooldown intact
    const e2 = makeBtnEnv(); e2.plugin.start(); e2.addBar(); e2.settle();
    e2.sendImpl = () => Promise.reject(new Error("x")); e2.click(); await tick();
    assert.equal(e2.timers.size, 0, "échec : plus aucun timer");
    e2.plugin.stop();
    // stop() nettoie le timer de sécurité (pas de fuite) et rien ne se passe ensuite
    const e3 = makeBtnEnv(); const q3 = e3.plugin; q3.start(); e3.addBar(); e3.settle();
    let r3; e3.sendImpl = () => new Promise((r) => { r3 = r; }); e3.click();
    assert.equal(e3.timers.size, 1);
    q3.stop();
    assert.equal(e3.timers.size, 0, "stop : timer de sécurité 15 s nettoyé");
    r3({ ok: true }); await tick();
    assert.equal(q3.sendCooldownUntil, 0); assert.equal(e3.toasts.length, 0);
    // un module réutilisé après stop() (même instance) repart sans `sending` collé
    const e4 = makeBtnEnv(); const q4 = e4.plugin; q4.start(); e4.addBar(); e4.settle();
    e4.sendImpl = () => new Promise(() => {}); e4.click();
    const mod = q4.sendButtonModule; mod.stop(); assert.equal(mod.sending, false, "stop : sending remis à false");
    mod.start(); e4.settle(); e4.click();
    assert.equal(e4.sends.length, 2, "même instance relancée : envoi possible");
    q4.stop();
  }

  // --- cooldown conservé par le plugin principal (réglage coupé/remis, module recréé) ---
  {
    const e = makeBtnEnv();
    const q = e.plugin; q.start(); e.addBar(); e.settle();
    e.click(); await tick();
    assert.ok(q.sendCooldownUntil > e.clock.t, "échéance gardée dans le plugin principal");
    q.onSettingChange(null, "sendButton", false);
    assert.equal(e.buttons().length, 0);
    q.onSettingChange(null, "sendButton", true); e.settle();
    assert.equal(e.buttons().length, 1);
    assert.ok(e.buttons()[0].cls.has("wizz-send-disabled"), "réactivé pendant le cooldown : bouton désactivé");
    const n = e.sends.length; e.click();
    assert.equal(e.sends.length, n, "toujours en cooldown après coupure/remise du réglage");
    assert.equal(e.toasts.at(-1)[0], "Wizz : patiente encore 10 s");
    // le timer rejoué lève le cooldown à l'échéance
    e.clock.t += 10000; e.fireAll();
    assert.ok(!e.buttons()[0].cls.has("wizz-send-disabled"), "fin du cooldown après recréation du module");
    e.click(); await tick();
    assert.equal(e.sends.length, n + 1);
    // un vrai arrêt du plugin repart de zéro
    q.stop();
    assert.equal(q.sendCooldownUntil, 0, "stop() du plugin vide l'échéance");
    q.start(); e.settle(); const m = e.sends.length; e.click(); await tick();
    assert.equal(e.sends.length, m + 1, "redémarrage du plugin : plus de cooldown");
    q.stop();
  }

  // --- clavier ---
  {
    const e = makeBtnEnv();
    const q = e.plugin; q.start(); e.addBar(); e.settle();
    const b = e.buttons()[0];
    assert.equal(b.getAttribute("tabindex"), "0", "focusable au clavier");
    const key = (ev) => { const o = { prevented: 0, preventDefault() { o.prevented++; }, ...ev }; for (const f of [...(b.l.get("keydown") ?? [])]) f(o); return o; };
    let o = key({ key: "Tab" });
    assert.equal(e.sends.length, 0, "Tab : rien"); assert.equal(o.prevented, 0, "Tab : pas de preventDefault");
    for (const k of ["a", "Escape", "ArrowDown", "Shift"]) key({ key: k });
    assert.equal(e.sends.length, 0, "autres touches : rien");
    key({ key: "Enter", repeat: true }); key({ key: " ", repeat: true });
    assert.equal(e.sends.length, 0, "repeat : rien"); assert.equal(e.toasts.length, 0);
    o = key({ key: "Enter" }); await tick();
    assert.equal(e.sends.length, 1, "Entrée : envoi");
    e.clock.t += 10000; e.fireAll();
    o = key({ key: " " }); await tick();
    assert.equal(e.sends.length, 2, "Espace : envoi"); assert.equal(o.prevented, 1, "Espace : preventDefault (pas de défilement)");
    // Entrée maintenue : une seule action (la première frappe), les répétitions sont ignorées
    e.clock.t += 10000; e.fireAll();
    key({ key: "Enter" }); for (let i = 0; i < 5; i++) key({ key: "Enter", repeat: true }); await tick();
    assert.equal(e.sends.length, 3, "Entrée maintenue : un seul envoi");
    assert.equal(e.toasts.length, 0, "Entrée maintenue : pas de toast parasite");
    q.stop();
  }

  // --- CSS : variables de thème actuelles puis anciennes puis couleur ---
  {
    const e = makeBtnEnv(); e.plugin.start();
    const css = e.styles.get("wizz-send-style");
    assert.ok(css.includes("var(--interactive-icon-default, var(--interactive-normal, #b5bac1))"), "défaut");
    assert.ok(css.includes("var(--interactive-icon-hover, var(--interactive-hover, #dbdee1))"), "hover");
    assert.ok(css.includes("var(--interactive-icon-active, var(--interactive-active, #ffffff))"), "active");
    e.plugin.stop();
  }

  // --- coût de l'observateur : aucune requête DOM inutile en salon de serveur ---
  {
    const e = makeBtnEnv({ selected: "srv1" });
    const q = e.plugin; q.start(); e.addBar();
    e.doc.queries.length = 0;
    for (let i = 0; i < 4; i++) e.settle();
    e.dispatcher.dispatch("CHANNEL_SELECT", {}); e.fireScan();
    assert.equal(e.queries().length, 0, "salon de serveur sans bouton : 0 querySelectorAll");
    // MP -> bouton ; passage en serveur : retrait (requête autorisée car des boutons existent)
    e.selected = "dm1"; e.settle(); assert.equal(e.buttons().length, 1);
    e.selected = "srv1"; e.doc.queries.length = 0; e.settle();
    assert.equal(e.buttons().length, 0, "bouton retiré en quittant le MP");
    e.doc.queries.length = 0; e.settle();
    assert.equal(e.queries().length, 0, "plus de bouton : plus de requête");
    q.stop();
  }

  // --- filet anti-orphelins : un bouton hors de notre ensemble est retiré par stop() ---
  {
    const e = makeBtnEnv();
    const q = e.plugin; q.start(); e.addBar(); e.settle();
    const orphan = e.doc.createElement("div"); orphan.setAttribute("data-wizz-send", "1"); e.doc.root.appendChild(orphan);
    assert.equal(e.buttons().length, 2);
    q.stop();
    assert.equal(e.buttons().length, 0, "stop : orphelin retiré (filet)");
    // idem quand on quitte un MP alors que des boutons existent
    const e2 = makeBtnEnv(); e2.plugin.start(); e2.addBar(); e2.settle();
    const o2 = e2.doc.createElement("div"); o2.setAttribute("data-wizz-send", "1"); e2.doc.root.appendChild(o2);
    e2.selected = "srv1"; e2.settle();
    assert.equal(e2.buttons().length, 0, "salon de serveur : boutons et orphelins retirés");
    e2.plugin.stop();
  }

  // --- erreur au démarrage du module (addStyle / observe) : un toast, module nettoyé, reste du plugin intact ---
  {
    const START_TOAST = "Wizz : bouton d'envoi désactivé (erreur au démarrage)";
    // observe() lève
    const e = makeBtnEnv(); e.observeThrows = true;
    const q = e.plugin; assert.doesNotThrow(() => q.start());
    assert.deepEqual(toastTexts(e).filter((t) => /bouton d'envoi/.test(t)), [START_TOAST]);
    assert.equal(e.toasts.find((t) => t[0] === START_TOAST)[1].type, "error");
    assert.equal(e.styles.has("wizz-send-style"), false, "module nettoyé : style retiré");
    assert.equal(e.dispatcher.count("CHANNEL_SELECT"), 0); assert.equal(e.liveObservers().length, 0);
    assert.equal(q.sendButtonModule.started, false);
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 1, "réception intacte");
    assert.ok(e.styles.has("wizz-style"), "style principal intact");
    e.addBar(); e.settle(); assert.equal(e.buttons().length, 0);
    // une seule fois par instance du plugin, même après redémarrages et réglage à chaud
    q.onSettingChange(null, "sendButton", false); q.onSettingChange(null, "sendButton", true); q.stop(); q.start();
    assert.equal(toastTexts(e).filter((t) => t === START_TOAST).length, 1, "toast unique");
    q.stop();
    // addStyle du module qui lève (variante d'injection dans le dist)
    const e3 = makeBtnEnv({ src: code.replace("this.Api.DOM.addStyle(SB_STYLE_ID, SB_CSS);", "throw new Error('addStyle KO');") });
    assert.doesNotThrow(() => e3.plugin.start());
    assert.equal(toastTexts(e3).filter((t) => t === START_TOAST).length, 1, "addStyle qui lève : toast");
    assert.equal(e3.liveObservers().length, 0); assert.equal(e3.timers.size, 0);
    assert.equal(e3.dispatcher.count("MESSAGE_CREATE"), 1);
    e3.plugin.stop();
  }

  // --- module Discord introuvable : toast unique, bouton seul désactivé, réception intacte ---
  {
    const cases = [
      ["MessageActions", { noActions: true }],
      ["MessageActions", { getByKeysThrows: true }],
      ["SelectedChannelStore", { noSelected: true }],
      ["ChannelStore", { noChannelStore: true }],
      ["app-mount", { noRoot: true }],
      ["MutationObserver", { noMO: true }],
    ];
    for (const [name, opts] of cases) {
      const e = makeBtnEnv(opts);
      const q = e.plugin;
      assert.doesNotThrow(() => q.start(), name);
      const sb = e.toasts.filter((t) => /bouton d'envoi/.test(t[0]));
      if (name === "ChannelStore") {
        // ChannelStore manque aussi à la réception : toast de réception en plus, un seul toast d'envoi
        assert.equal(sb.length, 1);
      }
      assert.equal(sb.length, 1, "un seul toast d'envoi : " + name);
      assert.equal(sb[0][0], TOAST_MISSING(name));
      assert.equal(sb[0][1].type, "error");
      e.addBar(); e.settle();
      assert.equal(e.buttons().length, 0, "bouton non affiché : " + name);
      assert.equal(e.styles.has("wizz-send-style"), false, "pas de style : " + name);
      assert.equal(e.liveObservers().length, 0, "pas d'observer : " + name);
      // une seule fois, même après redémarrages et réglages à chaud
      q.stop(); q.start(); q.onSettingChange(null, "sendButton", false); q.onSettingChange(null, "sendButton", true); q.stop(); q.start();
      assert.equal(e.toasts.filter((t) => /bouton d'envoi/.test(t[0])).length, 1, "toast unique : " + name);
      q.stop();
    }
    // la réception reste abonnée et fonctionnelle
    const e = makeBtnEnv({ noActions: true });
    const q = e.plugin;
    let wizzs = 0; q.triggerWizz = () => { wizzs++; return true; };
    q.start();
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 1, "réception toujours abonnée");
    e.dispatcher.dispatch("MESSAGE_CREATE", wizzEvent());
    assert.equal(wizzs, 1, "réception fonctionnelle");
    assert.equal(e.toasts.length, 1);
    q.stop();
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 0);
    assert.equal(e.styles.size, 0);
  }

  // --- une exception du module ne casse rien ---
  {
    const variants = [
      ["constructeur", code.replace("new SendButton(", "new (class { constructor() { throw new Error('ctor boom'); } })(")],
      ["start", code.replace("    if (this.started) return;\n    if (!this.resolveModules()) return;", "    throw new Error('start boom');")],
      ["stop", code.replace("  stop() {\n    this.session++;", "  stop() {\n    throw new Error('stop boom');\n    this.session++;")],
    ];
    for (const [name, src] of variants) {
      assert.notEqual(src, code, "variante d'injection appliquée : " + name);
      const e = makeBtnEnv({ src });
      const q = e.plugin;
      let wizzs = 0; q.triggerWizz = () => { wizzs++; return true; };
      assert.doesNotThrow(() => q.start(), "start avec module qui lève : " + name);
      assert.equal(q.running, true);
      assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 1, "réception abonnée : " + name);
      e.dispatcher.dispatch("MESSAGE_CREATE", wizzs === 0 ? wizzEvent() : wizzEvent("carol"));
      assert.equal(wizzs, 1, "réception OK : " + name);
      assert.ok(e.styles.has("wizz-style"), "style principal posé : " + name);
      const panel = q.getSettingsPanel();
      assert.ok(panel, "panneau OK : " + name);
      assert.doesNotThrow(() => q.onSettingChange(null, "sendButton", false), "réglage à chaud : " + name);
      assert.doesNotThrow(() => q.onSettingChange(null, "sendButton", true), "réglage à chaud : " + name);
      assert.doesNotThrow(() => q.stop(), "stop avec module qui lève : " + name);
      assert.ok(e.warns >= 1, "warn loggé : " + name);
      assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 0, "stop désabonne la réception : " + name);
      assert.equal(e.styles.has("wizz-style"), false, "stop retire le style principal : " + name);
      assert.equal(q.running, false);
    }
    // observe() qui lève après addStyle : démarrage partiel nettoyé par stop()
    const e = makeBtnEnv();
    e.observeThrows = true;
    const q = e.plugin;
    assert.doesNotThrow(() => q.start());
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 1);
    assert.doesNotThrow(() => q.stop());
    assert.equal(e.styles.size, 0, "démarrage partiel : style retiré par stop()");
    assert.equal(e.liveObservers().length, 0);
    assert.equal(e.timers.size, 0);
    // dispatcher.subscribe qui lève pour CHANNEL_SELECT : le MutationObserver suffit
    const e2 = makeBtnEnv();
    const sub = e2.dispatcher.subscribe;
    e2.dispatcher.subscribe = (t, f) => { if (t === "CHANNEL_SELECT") throw new Error("KO"); return sub.call(e2.dispatcher, t, f); };
    e2.plugin.start(); e2.addBar(); e2.settle();
    assert.equal(e2.buttons().length, 1, "sans CHANNEL_SELECT : le bouton fonctionne quand même");
    assert.equal(e2.dispatcher.count("MESSAGE_CREATE"), 1);
    e2.plugin.stop();
  }

  // --- réglage sendButton ---
  {
    const e = makeBtnEnv({ stored: { sendButton: false } });
    const q = e.plugin; q.start();
    assert.equal(q.sendButton, false);
    assert.equal(q.sendButtonModule, null, "sendButton false : module non instancié");
    e.addBar(); e.settle();
    assert.equal(e.buttons().length, 0, "sendButton false : aucun bouton");
    assert.equal(e.liveObservers().length, 0);
    assert.equal(e.styles.has("wizz-send-style"), false);
    assert.equal(e.dispatcher.count("CHANNEL_SELECT"), 0);
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 1, "réception active");
    const panel = q.getSettingsPanel();
    assert.equal(e.toasts.length, 0);
    // à chaud : true -> apparaît
    q.onSettingChange(null, "sendButton", true);
    assert.equal(q.sendButton, true);
    assert.deepEqual(J(e.saves.at(-1)[1]).sendButton, true, "persisté");
    e.settle();
    assert.equal(e.buttons().length, 1, "true à chaud : le bouton apparaît");
    assert.equal(e.liveObservers().length, 1);
    q.onSettingChange(null, "sendButton", true);
    e.settle();
    assert.equal(e.buttons().length, 1, "true répété : toujours un seul bouton");
    assert.equal(e.liveObservers().length, 1, "true répété : un seul observer");
    // à chaud : false -> retiré
    q.onSettingChange(null, "sendButton", false);
    assert.equal(e.buttons().length, 0, "false à chaud : retiré");
    assert.equal(e.liveObservers().length, 0);
    assert.equal(e.btnListeners(), 0);
    assert.equal(e.timers.size, 0);
    assert.equal(e.styles.has("wizz-send-style"), false);
    assert.equal(e.saves.at(-1)[1].sendButton, false);
    assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 1, "réception intacte");
    // valeur invalide : réglage inchangé
    q.onSettingChange(null, "sendButton", "oui");
    assert.equal(q.sendButton, false, "valeur invalide ignorée");
    // persistance
    const e2 = makeBtnEnv({ stored: e.store.get("settings") });
    e2.plugin.start(); assert.equal(e2.plugin.sendButton, false);
    e2.plugin.getSettingsPanel();
    e2.plugin.stop();
    // corrompu -> défaut true
    for (const bad of ["oui", 1, null, {}, []]) {
      const e3 = makeBtnEnv({ stored: { sendButton: bad } });
      e3.plugin.start(); e3.addBar(); e3.settle();
      assert.equal(e3.plugin.sendButton, true, "défaut true pour " + JSON.stringify(bad));
      assert.equal(e3.buttons().length, 1);
      e3.plugin.stop();
    }
    // après stop() : onSettingChange ne ressuscite rien
    const e4 = makeBtnEnv(); e4.plugin.start(); e4.plugin.stop();
    e4.plugin.onSettingChange(null, "sendButton", true);
    e4.addBar(); e4.settle();
    assert.equal(e4.buttons().length, 0); assert.equal(e4.liveObservers().length, 0); assert.equal(e4.timers.size, 0);
    // le panneau expose le réglage
    const s = makeSettingsEnv(code); s.plugin.start(); s.plugin.getSettingsPanel();
    const sw = settingById(s.panels[0], "sendButton");
    assert.equal(sw.type, "switch"); assert.equal(sw.value, true);
    assert.equal(sw.name, "Afficher le bouton Wizz dans la barre de saisie");
    s.panels[0].onChange(null, "sendButton", false);
    assert.equal(s.plugin.sendButton, false);
    assert.equal(s.saves.at(-1)[1].sendButton, false);
    s.plugin.stop();
  }

  // --- aucune requête réseau, aucun code OS dans le module ---
  {
    const sbSrc = readFileSync(join(here, "../src/sendbutton.js"), "utf8");
    for (const bad of ["fetch(", "XMLHttpRequest", "WebSocket", "require(", "process.platform", "navigator.platform"]) {
      assert.ok(!sbSrc.includes(bad), "sendbutton.js ne contient pas " + bad);
    }
    assert.ok(code.includes("class SendButton"), "module inliné dans le dist");
    assert.ok(code.indexOf("class SendButton") < code.indexOf("module.exports"), "module défini avant l'export");
  }

  // --- suppression du message envoyé + garde-fou de la marque ---
  {
    const TOAST_DEL = "Wizz : impossible de supprimer le message envoyé";
    const TOAST_MARK = "Wizz : Discord a retiré la marque invisible, le wizz ne marchera pas chez tes amis tant que « uniquement via le bouton » est activé. Désactive cette option dans les réglages de Wizz.";
    const own = (o = {}) => ({ type: "MESSAGE_CREATE", channelId: o.channelId ?? "dm1", optimistic: o.optimistic, message: { id: o.id ?? "msg1", content: o.content ?? "[WIZZ]" + MARK, author: { id: o.author ?? "me" }, channel_id: o.channelId ?? "dm1" } });
    const delTimers = (e) => [...e.timers.values()].filter((t) => t.ms === 1000);
    const fireDel = (e) => e.fire((t) => t.ms === 1000);
    const setup = (opts = {}) => { const e = makeBtnEnv(opts); e.plugin.start(); e.addBar(); e.settle(); return e; };
    const clickSent = async (e) => { e.click(); await tick(); };

    // chemin nominal : une suppression, après le délai, avec (channelId, messageId)
    {
      const e = setup();
      assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 1, "avant le 1er envoi : seule la réception est abonnée");
      await clickSent(e);
      assert.equal(e.sends.length, 1);
      assert.equal(e.sends[0][1].content, "[WIZZ]" + MARK, "contenu envoyé = mot-clé + marque");
      assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 2, "abonnement dédié au MESSAGE_CREATE");
      assert.equal(delTimers(e).length, 0);
      e.dispatcher.dispatch("MESSAGE_CREATE", own());
      assert.equal(e.deletes.length, 0, "pas de suppression avant le délai");
      assert.equal(delTimers(e).length, 1, "suppression planifiée");
      e.fireScan(); // timers courts : ne déclenche pas la suppression
      assert.equal(e.deletes.length, 0, "toujours pas avant le délai");
      e.dispatcher.dispatch("MESSAGE_CREATE", own()); // doublon (même message rejoué) : pas de 2e suppression
      assert.equal(delTimers(e).length, 1, "un seul message en attente consommé");
      fireDel(e); await tick();
      assert.deepEqual(J(e.deletes), [["dm1", "msg1"]], "deleteMessage(channelId, messageId) appelé UNE fois");
      assert.equal(e.toasts.length, 0, "aucun toast en cas de succès");
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "msg2" })); fireDel(e);
      assert.equal(e.deletes.length, 1, "plus rien en attente");
      e.plugin.stop();
    }

    // aucun envoi : jamais de suppression, même d'un message de moi avec marque
    {
      const e = setup();
      e.dispatcher.dispatch("MESSAGE_CREATE", own());
      assert.equal(delTimers(e).length, 0); fireDel(e);
      assert.equal(e.deletes.length, 0, "message de moi sans clic : jamais supprimé");
      assert.equal(e.toasts.length, 0);
      e.plugin.stop();
    }

    // messages à NE PAS supprimer
    const negatives = {
      "autre auteur": (e) => own({ author: "bob" }),
      "autre canal": (e) => own({ channelId: "grp1" }),
      "après 30 s": (e) => { e.clock.t += 30001; return own(); },
      "optimiste": (e) => own({ optimistic: true }),
      "contenu différent (marqué)": (e) => own({ content: "salut" + MARK }),
      "mot-clé dans une phrase": (e) => own({ content: "salut [WIZZ]" + MARK }),
      "casse différente": (e) => own({ content: "[wizz]" + MARK }),
      "sans contenu": (e) => own({ content: "" }),
      "contenu non chaîne": (e) => own({ content: 5 }),
    };
    for (const [name, mkEv] of Object.entries(negatives)) {
      const e = setup();
      await clickSent(e);
      e.dispatcher.dispatch("MESSAGE_CREATE", mkEv(e));
      assert.equal(delTimers(e).length, 0, "pas de suppression planifiée : " + name);
      e.fireAll(); await tick();
      assert.equal(e.deletes.length, 0, "pas supprimé : " + name);
      assert.equal(e.toasts.length, 0, "pas de toast : " + name);
      e.plugin.stop();
    }
    // 30 s pile : encore accepté ; un message optimiste n'écarte pas le vrai message qui suit
    {
      const e = setup();
      await clickSent(e);
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ optimistic: true }));
      e.clock.t += 30000;
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "vrai" }));
      fireDel(e); await tick();
      assert.deepEqual(J(e.deletes), [["dm1", "vrai"]], "optimiste ignoré, puis le vrai supprimé (30 s pile)");
      e.plugin.stop();
    }
    // message tapé à la main (sans marque, même mot-clé) : jamais supprimé (+ avertissement de marque perdue : voir plus bas)
    {
      const e = setup();
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ content: "[WIZZ]" }));
      fireAll_(e); assert.equal(e.deletes.length, 0, "sans clic : message tapé non supprimé, aucun toast");
      assert.equal(e.toasts.length, 0);
      e.plugin.stop();
    }
    function fireAll_(e) { e.fireAll(); }

    // deleteMessage qui rejette / lève / renvoie ok:false / absent : pas d'exception, un seul toast, le reste fonctionne
    for (const mode of ["rejette", "lève", "ok:false"]) {
      const e = setup();
      e.deleteImpl = mode === "rejette" ? () => Promise.reject(new Error("403")) : mode === "lève" ? () => { throw new Error("sync KO"); } : () => Promise.resolve({ ok: false });
      await clickSent(e);
      e.dispatcher.dispatch("MESSAGE_CREATE", own());
      assert.doesNotThrow(() => fireDel(e), mode); await tick();
      assert.equal(e.deletes.length, 1);
      assert.deepEqual(toastTexts(e), [TOAST_DEL], "un toast d'erreur clair : " + mode);
      assert.equal(e.toasts[0][1].type, "error");
      assert.ok(e.warns >= 1, "log warn : " + mode);
      // 2e envoi (après cooldown) : échec à nouveau, mais PAS de 2e toast
      e.clock.t += 10000; e.fireAll(); e.settle();
      await clickSent(e);
      assert.equal(e.sends.length, 2, "l'envoi continue de fonctionner : " + mode);
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "msg2" }));
      fireDel(e); await tick();
      assert.equal(e.deletes.length, 2);
      assert.deepEqual(toastTexts(e), [TOAST_DEL], "toast unique par instance : " + mode);
      assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 2, "réception + suppression toujours abonnées");
      e.plugin.stop();
    }
    {
      const e = setup({ noDelete: true });
      await clickSent(e);
      e.dispatcher.dispatch("MESSAGE_CREATE", own());
      assert.doesNotThrow(() => fireDel(e)); await tick();
      assert.equal(e.toasts.length, 1, "deleteMessage absent : un toast");
      assert.match(e.toasts[0][0], /module introuvable \(deleteMessage\)/);
      assert.equal(e.toasts[0][1].type, "error");
      e.clock.t += 10000; e.fireAll(); e.settle();
      await clickSent(e);
      assert.equal(e.sends.length, 2, "l'envoi continue sans deleteMessage");
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "msg2" })); fireDel(e); await tick();
      assert.equal(e.toasts.length, 1, "toast unique (deleteMessage absent)");
      e.plugin.stop();
    }
    // rejet tardif après stop() : aucun toast, aucune exception
    {
      const e = setup(); let rej;
      e.deleteImpl = () => new Promise((_, r) => { rej = r; });
      await clickSent(e);
      e.dispatcher.dispatch("MESSAGE_CREATE", own()); fireDel(e);
      e.plugin.stop(); rej(new Error("tard")); await tick();
      assert.equal(e.toasts.length, 0, "rejet après stop : ignoré");
    }

    const markTimers = (e) => [...e.timers.values()].filter((t) => t.ms === 5000);
    const fireMark = (e) => e.fire((t) => t.ms === 5000);
    const C4 = ["​", "‌", "‍", "⁠"];

    // D1/D2 : marque PARTIELLE côté expéditeur (1, 2, 3, 4 caractères, dont seulement U+200B, dont seulement U+2060) => suppression planifiée
    {
      const partials = [[0], [1], [2], [3], [0, 1], [2, 3], [0, 3], [0, 1, 2], [1, 2, 3], [0, 1, 2, 3]];
      for (const idx of partials) {
        for (const where of ["fin", "début"]) {
          const m = idx.map((i) => C4[i]).join("");
          const label = "U+" + idx.map((i) => C4[i].charCodeAt(0).toString(16).toUpperCase()).join("+") + " (" + where + ")";
          const e = setup();
          await clickSent(e);
          assert.equal(markTimers(e).length, 1, "timer de diagnostic armé au succès de l'envoi : " + label);
          e.dispatcher.dispatch("MESSAGE_CREATE", own({ content: where === "fin" ? "[WIZZ]" + m : m + "[WIZZ]" }));
          assert.equal(delTimers(e).length, 1, "marque partielle : suppression planifiée " + label);
          assert.equal(markTimers(e).length, 0, "timer de diagnostic annulé à la consommation " + label);
          fireDel(e); await tick();
          assert.deepEqual(J(e.deletes), [["dm1", "msg1"]], "marque partielle : supprimé " + label);
          e.fireAll(); await tick();
          assert.equal(e.toasts.length, 0, "aucun toast " + label);
          e.plugin.stop();
        }
      }
      // marque COMPLÈTE : texte égal
      {
        const e = setup(); await clickSent(e);
        e.dispatcher.dispatch("MESSAGE_CREATE", own({ content: "[WIZZ]" + MARK }));
        fireDel(e); await tick();
        assert.deepEqual(J(e.deletes), [["dm1", "msg1"]], "marque complète : supprimé");
        e.plugin.stop();
      }
      // marque seule : rien (ni suppression, ni pending consommé, ni sawUnmarked)
      for (const c of C4.concat([MARK, " " + MARK + " "])) {
        const e = setup(); await clickSent(e);
        e.dispatcher.dispatch("MESSAGE_CREATE", own({ content: c }));
        assert.equal(delTimers(e).length, 0, "marque seule : pas de suppression");
        assert.ok(e.plugin.sendButtonModule.pending && e.plugin.sendButtonModule.pending.sawUnmarked === false, "marque seule : pending intact, rien vu");
        e.fireAll(); await tick();
        assert.equal(e.deletes.length, 0); assert.equal(e.toasts.length, 0, "marque seule : pas de toast");
        e.plugin.stop();
      }
      // caractère invisible AU MILIEU du mot-clé : cleaned === keyword => traité comme le nôtre (comportement défini)
      {
        const e = setup(); await clickSent(e);
        e.dispatcher.dispatch("MESSAGE_CREATE", own({ content: "[WI" + C4[0] + "ZZ]" }));
        fireDel(e); await tick();
        assert.deepEqual(J(e.deletes), [["dm1", "msg1"]], "invisible de marque au milieu : supprimé (cleaned === keyword)");
        e.plugin.stop();
      }
      // U+FEFF seul : invisible mais pas une marque => non supprimé, noté comme « sans marque »
      {
        const e = setup(); await clickSent(e);
        e.dispatcher.dispatch("MESSAGE_CREATE", own({ content: "[WIZZ]﻿" }));
        assert.equal(delTimers(e).length, 0, "U+FEFF n'est pas la marque");
        assert.equal(e.plugin.sendButtonModule.pending.sawUnmarked, true);
        e.plugin.stop();
      }
    }

    // D3 : message tapé à la main (sans marque) dans la fenêtre : ne consomme pas pending, ni toast, ni suppression
    {
      const e = setup();
      await clickSent(e);
      const mod = e.plugin.sendButtonModule, p0 = mod.pending;
      const w0 = e.warns;
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "tape", content: "[WIZZ]" }));
      assert.equal(mod.pending, p0, "pending intact (même objet)");
      assert.equal(mod.pending.sawUnmarked, true, "sawUnmarked enregistré");
      assert.equal(delTimers(e).length, 0, "pas de suppression du message tapé");
      assert.equal(e.toasts.length, 0, "pas de toast immédiat");
      assert.equal(e.warns, w0, "pas de warn immédiat");
      // le vrai message marqué arrive ensuite : supprimé normalement, diagnostic annulé, jamais de toast
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "vrai" }));
      assert.equal(mod.pending, null, "consommé par le message marqué");
      assert.equal(markTimers(e).length, 0, "timer de diagnostic annulé");
      fireDel(e); e.fireAll(); await tick();
      assert.deepEqual(J(e.deletes), [["dm1", "vrai"]], "seul le message marqué est supprimé");
      assert.equal(e.toasts.length, 0, "aucun toast");
      e.plugin.stop();
    }

    // D3 : marque réellement retirée : message sans marque, aucun message marqué => UN toast après 5 s, aucune suppression
    {
      const e = setup();
      await clickSent(e);
      const mod = e.plugin.sendButtonModule;
      const w0 = e.warns;
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ content: "[WIZZ]" }));
      assert.equal(e.toasts.length, 0, "pas de toast avant l'échéance");
      assert.equal(markTimers(e).length, 1);
      fireMark(e); await tick();
      assert.deepEqual(toastTexts(e), [TOAST_MARK], "toast d'avertissement exact, une fois");
      assert.equal(e.toasts[0][1].type, "error");
      assert.ok(e.warns > w0, "log warn");
      assert.equal(mod.pending, null, "pending vidé");
      assert.equal(delTimers(e).length, 0, "pas de suppression");
      e.fireAll(); await tick();
      assert.equal(e.deletes.length, 0);
      assert.equal(e.toasts.length, 1);
      // 2e envoi, marque encore retirée : pas de 2e toast
      e.clock.t += 10000; e.fireAll(); e.settle();
      await clickSent(e);
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "msg2", content: "[WIZZ]" }));
      fireMark(e); e.fireAll(); await tick();
      assert.equal(e.deletes.length, 0);
      assert.equal(e.toasts.length, 1, "toast d'avertissement une seule fois");
      e.plugin.stop();
    }

    // D3 : aucun message vu => pas de toast ; pending vidé en silence à l'échéance de la fenêtre de 30 s
    {
      const e = setup();
      await clickSent(e);
      const mod = e.plugin.sendButtonModule;
      fireMark(e); await tick();
      assert.equal(e.toasts.length, 0, "aucun message vu : pas de toast");
      assert.ok(mod.pending, "pending conservé jusqu'à la fin de la fenêtre");
      assert.equal(markTimers(e).length, 0);
      assert.deepEqual([...e.timers.values()].map((t) => t.ms).sort((x, y) => x - y), [10000, 25000], "cooldown + fin de fenêtre (30 s - 5 s)");
      e.fire((t) => t.ms === 25000); await tick();
      assert.equal(mod.pending, null, "pending vidé à l'échéance");
      assert.equal(e.toasts.length, 0, "en silence");
      e.plugin.stop();
    }
    // le message marqué qui arrive après le diagnostic de 5 s (sans message sans marque vu) est quand même supprimé
    {
      const e = setup();
      await clickSent(e);
      fireMark(e); await tick();
      e.clock.t += 8000;
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "tard" }));
      fireDel(e); await tick();
      assert.deepEqual(J(e.deletes), [["dm1", "tard"]]);
      assert.equal(e.toasts.length, 0);
      e.plugin.stop();
    }

    // D3 : stop() nettoie le timer de diagnostic
    {
      const e = setup();
      await clickSent(e);
      assert.equal(markTimers(e).length, 1, "diagnostic armé");
      e.plugin.onSettingChange(null, "sendButton", false); // stop() du module seul
      assert.equal(markTimers(e).length, 0, "timer de diagnostic nettoyé par stop()");
      assert.equal(e.timers.size, 0, "aucun timer résiduel");
      e.plugin.stop();
    }
    // un nouvel envoi nettoie le timer de diagnostic de l'ancien
    {
      const e = setup();
      await clickSent(e);
      assert.equal(markTimers(e).length, 1);
      e.clock.t += 10000; e.fire((t) => t.ms === 10000); e.settle();
      let res; e.sendImpl = () => new Promise((r) => { res = r; });
      e.click();
      assert.equal(markTimers(e).length, 0, "nouvel envoi : ancien diagnostic annulé");
      res({ ok: true }); await tick();
      assert.equal(markTimers(e).length, 1, "un seul diagnostic (celui du nouvel envoi)");
      e.plugin.stop();
    }

    // D4 : la garde de 15 s vide aussi pending ; une réponse tardive d'un ancien envoi ne touche pas le pending du suivant
    {
      const e = setup();
      const settle = []; e.sendImpl = () => new Promise((resolve, reject) => { settle.push({ resolve, reject }); });
      e.click();
      const mod = e.plugin.sendButtonModule;
      assert.equal(mod.pending.seq, 1);
      e.fire((t) => t.ms === 15000);
      assert.equal(mod.sending, false, "garde : sending libéré");
      assert.equal(mod.pending, null, "garde : pending vidé");
      // la réponse (même marquée) d'un envoi abandonné n'est plus attendue
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "ancien" }));
      assert.equal(delTimers(e).length, 0, "rien en attente après la garde");
      // nouvel envoi, puis échec tardif de l'ancien
      e.click();
      const seq2 = mod.pending.seq;
      assert.ok(seq2 > 1, "nouvel envoi : nouveau seq");
      settle[0].reject(new Error("tard")); await tick();
      assert.ok(mod.pending && mod.pending.seq === seq2, "échec tardif de l'ancien envoi : pending du suivant intact");
      assert.equal(e.toasts.length, 0, "échec tardif d'un envoi périmé : aucun toast");
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "nouveau" }));
      fireDel(e); await tick();
      assert.deepEqual(J(e.deletes), [["dm1", "nouveau"]], "le message du nouvel envoi est supprimé");
      e.plugin.stop();
    }
    // succès tardif de l'ancien envoi : n'arme pas de diagnostic pour le pending du suivant
    {
      const e = setup();
      const settle = []; e.sendImpl = () => new Promise((resolve, reject) => { settle.push({ resolve, reject }); });
      e.click(); e.fire((t) => t.ms === 15000); e.click();
      settle[0].resolve({ ok: true }); await tick();
      assert.equal(markTimers(e).length, 0, "succès tardif de l'ancien : pas de diagnostic");
      assert.ok(e.plugin.sendButtonModule.pending.seq > 1, "pending du 2e envoi intact");
      e.plugin.stop();
    }

    // D7 : dispatcher introuvable à l'envoi : un toast unique, l'envoi continue
    {
      const e = setup();
      e.plugin.dispatcher = null; // getDispatcher() => null
      await clickSent(e);
      assert.equal(e.sends.length, 1, "l'envoi continue sans dispatcher");
      assert.deepEqual(toastTexts(e), ["Wizz : suppression du message impossible, dispatcher Discord introuvable"]);
      assert.equal(e.toasts[0][1].type, "error");
      e.clock.t += 10000; e.fireAll(); e.settle();
      await clickSent(e);
      assert.equal(e.sends.length, 2);
      assert.equal(e.toasts.length, 1, "toast unique");
      assert.equal(e.plugin.sendButtonModule.ownDispatcher, null);
      e.plugin.stop();
    }

    // D8 : deleteMessage trouvé par le repli getByKeys("deleteMessage","startEditMessage")
    {
      const e = setup({ fallbackDelete: true });
      assert.equal(e.plugin.sendButtonModule.messageActions.deleteMessage, undefined, "module d'envoi sans deleteMessage");
      await clickSent(e);
      e.dispatcher.dispatch("MESSAGE_CREATE", own());
      fireDel(e); await tick();
      assert.deepEqual(J(e.deletes), [["dm1", "msg1"]], "supprimé via le repli");
      assert.equal(e.toasts.length, 0);
      e.plugin.stop();
    }

    // D8 : écho optimiste (id = nonce) puis vrai message confirmé : seul le confirmé est supprimé
    {
      const e = setup();
      await clickSent(e);
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "9876543210", optimistic: true }));
      assert.equal(delTimers(e).length, 0, "écho optimiste : rien de planifié");
      assert.ok(e.plugin.sendButtonModule.pending, "pending intact après l'écho optimiste");
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "1122334455" }));
      fireDel(e); await tick();
      assert.deepEqual(J(e.deletes), [["dm1", "1122334455"]], "seul le message confirmé est supprimé, jamais l'optimiste");
      e.plugin.stop();
    }

    // stop() avant le délai : timer annulé, aucun appel, abonnement retiré, état vidé
    {
      const e = setup();
      await clickSent(e);
      e.dispatcher.dispatch("MESSAGE_CREATE", own());
      assert.equal(delTimers(e).length, 1);
      const mod = e.plugin.sendButtonModule, h = mod.onOwnMessage;
      assert.ok([...e.dispatcher.subs.get("MESSAGE_CREATE")].includes(h));
      e.plugin.onSettingChange(null, "sendButton", false); // arrête le module seul (la réception reste)
      assert.equal(delTimers(e).length, 0, "timer de suppression annulé par stop()");
      assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 1, "abonnement dédié retiré, réception intacte");
      assert.ok(![...e.dispatcher.subs.get("MESSAGE_CREATE")].includes(h), "le handler dédié n'est plus abonné");
      assert.equal(mod.pending, null); assert.equal(mod.deleteTimers.size, 0); assert.equal(mod.ownDispatcher, null);
      e.fireAll(); await tick();
      assert.equal(e.deletes.length, 0, "aucune suppression après stop()");
      // handler capturé appelé tardivement : rien
      assert.doesNotThrow(() => h(own()));
      assert.equal(delTimers(e).length, 0);
      // arrêt complet du plugin : tout est désabonné
      e.plugin.onSettingChange(null, "sendButton", true);
      e.clock.t += 10000; e.fireAll(); e.settle();
      await clickSent(e);
      assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 2);
      e.plugin.stop();
      assert.equal(e.dispatcher.count("MESSAGE_CREATE"), 0, "stop() : plus aucun abonnement");
      assert.equal(e.timers.size, 0, "aucun timer résiduel");
    }

    // un envoi échoué ne laisse rien en attente
    for (const mode of ["rejet", "lève", "ok:false"]) {
      const e = setup();
      e.sendImpl = mode === "rejet" ? () => Promise.reject(new Error("KO")) : mode === "lève" ? () => { throw new Error("sync"); } : () => Promise.resolve({ ok: false });
      await clickSent(e);
      assert.equal(e.plugin.sendButtonModule.pending, null, "rien en attente après échec : " + mode);
      e.dispatcher.dispatch("MESSAGE_CREATE", own());
      assert.equal(delTimers(e).length, 0, "aucune suppression après envoi échoué : " + mode);
      e.fireAll(); await tick();
      assert.equal(e.deletes.length, 0);
      e.plugin.stop();
    }

    // deux envois successifs : chacun supprimé séparément
    {
      const e = setup();
      await clickSent(e);
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "m1" })); fireDel(e); await tick();
      e.clock.t += 10000; e.fireAll(); e.settle();
      await clickSent(e);
      e.dispatcher.dispatch("MESSAGE_CREATE", own({ id: "m2" })); fireDel(e); await tick();
      assert.equal(e.sends.length, 2);
      assert.deepEqual(J(e.deletes), [["dm1", "m1"], ["dm1", "m2"]], "chaque envoi supprimé séparément");
      assert.equal(e.toasts.length, 0);
      e.plugin.stop();
    }

    // MESSAGE_CREATE arrivé AVANT la résolution de la promesse d'envoi : toujours pris en compte
    {
      const e = setup(); let resolveSend;
      e.sendImpl = () => new Promise((r) => { resolveSend = r; });
      e.click();
      e.dispatcher.dispatch("MESSAGE_CREATE", own());
      resolveSend({ ok: true }); await tick();
      fireDel(e); await tick();
      assert.deepEqual(J(e.deletes), [["dm1", "msg1"]], "événement reçu avant la fin de la promesse");
      e.plugin.stop();
    }

    // dispatcher qui lève au subscribe de l'abonnement dédié : l'envoi marche, pas de crash
    {
      const e = setup();
      const sub = e.dispatcher.subscribe;
      e.dispatcher.subscribe = (t, f) => { if (f === e.plugin.sendButtonModule.onOwnMessage) throw new Error("KO"); return sub.call(e.dispatcher, t, f); };
      assert.doesNotThrow(() => e.click());
      await tick();
      assert.equal(e.sends.length, 1, "l'envoi marche même si l'abonnement dédié échoue");
      e.plugin.stop();
    }
  }
  console.log("bouton d'envoi OK");
}

console.log("OK : tous les tests passent");
