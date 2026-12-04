// Les marqueurs /*@CSS*/ et /*@SOUND*/ sont remplacés par build.mjs.
const CSS = /*@CSS*/ "";
// Data URI complète ("data:audio/mpeg;base64,...") de assets/wizz.mp3 (null si absent).
const SOUND_DATA_URI = /*@SOUND*/ null;

// Marque invisible (4 caractères de largeur nulle : U+200B U+200C U+200D U+2060 ; String.prototype.trim() ne les retire pas).
// Le bouton envoie keyword + WIZZ_MARK ; la réception l'exige quand le réglage buttonOnly est actif. Utilisée par sendbutton.js (inliné ci-dessous).
// SUPPOSÉ, non testé dans Discord : que Discord conserve ces caractères (sinon garde-fou de sendbutton.js).
const WIZZ_MARK = "\u200B\u200C\u200D\u2060";
// Caractères invisibles (U+200B..U+200D, U+2060, U+FEFF) : retirés avant toute comparaison de contenu, au cas où Discord n'en
// garderait qu'une partie. Drapeau g : à utiliser UNIQUEMENT avec replace() (jamais test()/exec(), lastIndex).
const INVISIBLE_RE = /[\u200B-\u200D\u2060\uFEFF]/g;
// Au moins UN des 4 caractères de la marque (sans drapeau g : test() sans état). Marque « présente » = marque au moins partielle.
const MARK_ANY_RE = /[\u200B\u200C\u200D\u2060]/;

/*@SENDBUTTON*/
const STYLE_ID = "wizz-style";
const SHAKE_CLASS = "wizz-shake";
const ANIM_NAME = "wizz-shake";
const SAFETY_MS = 1200;
const INTENSITY_CLASSES = { low: "wizz-weak", medium: "wizz-medium", high: "wizz-strong" };
const DEFAULT_SETTINGS = { volume: 0.5, soundMuted: false, intensity: "medium", shakeDisabled: false, keyword: "[WIZZ]", receiveCooldown: 10, sendButton: true, buttonOnly: true };
const KEYWORD_MAX = 64;
const MAX_MESSAGE_AGE_MS = 120000; // au-delà : message rejoué (RESUME de la gateway), ignoré
const COOLDOWN_MAX = 300; // secondes
const COOLDOWN_MAP_SOFT_LIMIT = 100; // au-delà : purge des entrées expirées
const COOLDOWN_MAP_HARD_LIMIT = 500; // au-delà : on supprime les plus anciennes
const DM_CHANNEL = 1; // ChannelTypes.DM
const GROUP_DM_CHANNEL = 3; // ChannelTypes.GROUP_DM

/** Volume 0..1. NaN/null/""/non numérique -> 0,5 ; Infinity -> 1 ; hors bornes -> ramené dans [0,1]. */
function normalizeVolume(v) {
  let n;
  if (typeof v === "number") n = v;
  else if (typeof v === "string" && v.trim() !== "") n = Number(v);
  else return DEFAULT_SETTINGS.volume;
  if (Number.isNaN(n)) return DEFAULT_SETTINGS.volume;
  return Math.min(1, Math.max(0, n));
}
const normalizeBool = (v, def) => (typeof v === "boolean" ? v : def);
const normalizeIntensity = (v) => (typeof v === "string" && Object.hasOwn(INTENSITY_CLASSES, v) ? v : DEFAULT_SETTINGS.intensity);

/** Mot-clé : caractères invisibles retirés, puis tronqué à 64 et trim ; vide / non-chaîne -> défaut. Jamais de mot-clé vide. */
function normalizeKeyword(v) {
  if (typeof v !== "string") return DEFAULT_SETTINGS.keyword;
  const k = v.replace(INVISIBLE_RE, "").slice(0, KEYWORD_MAX).trim();
  return k === "" ? DEFAULT_SETTINGS.keyword : k;
}
/** Cooldown de réception en secondes : entier dans [0,300] ; invalide -> 10. */
function normalizeCooldown(v) {
  let n;
  if (typeof v === "number") n = v;
  else if (typeof v === "string" && v.trim() !== "") n = Number(v);
  else return DEFAULT_SETTINGS.receiveCooldown;
  if (Number.isNaN(n)) return DEFAULT_SETTINGS.receiveCooldown;
  return Math.min(COOLDOWN_MAX, Math.max(0, Math.round(n)));
}
const isDispatcher = (d) => d !== null && d !== undefined && typeof d.subscribe === "function" && typeof d.unsubscribe === "function";

module.exports = class Wizz {
  constructor(meta) {
    this.meta = meta;
    this.Api = new BdApi(meta && meta.name ? meta.name : "Wizz");
    this.intensity = DEFAULT_SETTINGS.intensity; // "low" | "medium" | "high"
    this.shakeDisabled = false; // vrai : son seul, pas de tremblement
    this.el = null;
    this.timer = null;
    this.running = false;
    this.volume = DEFAULT_SETTINGS.volume; // 0..1
    this.soundMuted = false;
    this.audio = null; // élément Audio (mp3 intégré)
    this.soundUrl = null; // URL d'objet (Blob) du mp3
    this.audioCtx = null; // AudioContext (repli sans mp3)
    this.soundErrorShown = false;
    this.keyword = DEFAULT_SETTINGS.keyword;
    this.receiveCooldown = DEFAULT_SETTINGS.receiveCooldown; // secondes
    this.sendButton = DEFAULT_SETTINGS.sendButton; // afficher le bouton d'envoi
    this.buttonOnly = DEFAULT_SETTINGS.buttonOnly; // réception : exige la marque invisible (seul le bouton déclenche)
    this.sendButtonModule = null; // module isolé (src/sendbutton.js), jamais bloquant
    this.sendCooldownUntil = 0; // échéance (Date.now) du cooldown d'ENVOI : survit à la recréation du module
    this.dispatcher = null; // Flux dispatcher (en cache, pas de recherche dans le handler)
    this.userStore = null;
    this.channelStore = null;
    this.subscribedTo = null; // dispatcher auquel on est abonné (pour se désabonner du même)
    this.lastWizzBySender = new Map(); // id expéditeur -> Date.now() du dernier wizz accepté
    this.missingShown = new Set(); // modules manquants déjà signalés (un toast par module)
    // Même référence pour subscribe et unsubscribe.
    this.onMessageCreate = (event) => this.handleMessageCreate(event);
    this.mp3Broken = false; // mp3 inutilisable (CSP...) : bascule définitive sur le bzzzt
    this.onAnimEnd = (e) => {
      if (e.target === this.el && e.animationName === ANIM_NAME) this.endShake();
    };
  }

  start() {
    this.running = true;
    this.mp3Broken = false;
    this.loadSettings();
    this.Api.DOM.addStyle(STYLE_ID, CSS);
    this.startReception();
    this.startSendButton();
    // Repli fiable pour la console : window.WizzPlugin.triggerWizz()
    window.WizzPlugin = this;
    this.Api.Logger.info("Wizz démarré");
  }

  stop() {
    this.running = false;
    this.stopSendButton();
    this.sendCooldownUntil = 0; // un vrai arrêt du plugin repart de zéro
    this.stopReception();
    this.endShake();
    this.releaseSound();
    this.Api.DOM.removeStyle(STYLE_ID);
    if (window.WizzPlugin === this) delete window.WizzPlugin;
    this.Api.Logger.info("Wizz arrêté");
  }

  /** Charge et valide les réglages persistés ; ne lève jamais (fichier corrompu -> défauts). */
  loadSettings() {
    let raw = null;
    try {
      raw = this.Api.Data.load("settings");
    } catch (err) {
      this.Api.Logger.warn("Wizz : réglages illisibles, valeurs par défaut", err);
    }
    const src = raw !== null && typeof raw === "object" && !Array.isArray(raw) ? raw : {};
    const merged = Object.assign({}, DEFAULT_SETTINGS, src);
    this.volume = normalizeVolume(merged.volume);
    this.soundMuted = normalizeBool(merged.soundMuted, DEFAULT_SETTINGS.soundMuted);
    this.intensity = normalizeIntensity(merged.intensity);
    this.shakeDisabled = normalizeBool(merged.shakeDisabled, DEFAULT_SETTINGS.shakeDisabled);
    this.keyword = normalizeKeyword(merged.keyword);
    this.receiveCooldown = normalizeCooldown(merged.receiveCooldown);
    this.sendButton = normalizeBool(merged.sendButton, DEFAULT_SETTINGS.sendButton);
    this.buttonOnly = normalizeBool(merged.buttonOnly, DEFAULT_SETTINGS.buttonOnly);
  }

  getSettingsObject() {
    return { volume: this.volume, soundMuted: this.soundMuted, intensity: this.intensity, shakeDisabled: this.shakeDisabled, keyword: this.keyword, receiveCooldown: this.receiveCooldown, sendButton: this.sendButton, buttonOnly: this.buttonOnly };
  }

  saveSettings() {
    try {
      this.Api.Data.save("settings", this.getSettingsObject());
    } catch (err) {
      this.Api.Logger.warn("Wizz : sauvegarde des réglages impossible", err);
    }
  }

  /**
   * Résout les modules internes de Discord (mis en cache ici, jamais dans le handler).
   * Sources : BdApi.Webpack.getStore(name) (documenté) ; dispatcher Flux = même filtre que BetterDiscord
   * (modules/discordmodules.ts : Filters.byKeys(["dispatch","subscribe","register"]), searchExports) — non documenté
   * dans le guide ; repli : store._dispatcher (supposé, non vérifié).
   */
  findStore(name) {
    try {
      const w = this.Api.Webpack;
      const s = w && typeof w.getStore === "function" ? w.getStore(name) : null;
      return s || null;
    } catch (err) {
      this.Api.Logger.warn("Wizz : recherche du store " + name + " impossible", err);
      return null;
    }
  }

  findDispatcher() {
    try {
      const w = this.Api.Webpack;
      if (w && typeof w.getByKeys === "function") {
        const d = w.getByKeys("dispatch", "subscribe", "register", { searchExports: true });
        if (isDispatcher(d)) return d;
      }
    } catch (err) {
      this.Api.Logger.warn("Wizz : recherche du dispatcher impossible", err);
    }
    try {
      const d = this.userStore && this.userStore._dispatcher; // repli supposé
      if (isDispatcher(d)) return d;
    } catch (err) {
      // repli indisponible
    }
    return null;
  }

  /** Module facultatif : introuvable ou qui lève => null, sans toast ni désactivation (log debug au plus). */
  findOptionalStore(name) {
    try {
      const s = this.findStore(name);
      if (s && typeof s.isBlocked === "function") return s;
      this.debug("Wizz : module facultatif absent : " + name);
    } catch (err) {
      this.debug("Wizz : module facultatif indisponible : " + name);
    }
    return null;
  }

  debug(msg) {
    try {
      this.Api.Logger.debug(msg);
    } catch (e) {
      // journal facultatif
    }
  }

  /** true seulement si l'expéditeur est clairement bloqué. Store absent ou qui lève => false (on ne filtre pas). */
  isSenderBlocked(senderId) {
    const rs = this.relationshipStore;
    if (!rs) return false;
    try {
      return rs.isBlocked(senderId) === true;
    } catch (err) {
      return false;
    }
  }

  reportMissing(name) {
    this.Api.Logger.warn("Wizz : module Discord introuvable : " + name);
    if (this.missingShown.has(name)) return;
    this.missingShown.add(name);
    try {
      this.Api.UI.showToast("Wizz : réception désactivée, module Discord introuvable (" + name + ")", { type: "error" });
    } catch (e) {
      // le toast est facultatif
    }
  }

  /** S'abonne à MESSAGE_CREATE. Si un module manque : toast, réception désactivée, le reste continue. */
  startReception() {
    try {
      this.userStore = this.findStore("UserStore");
      this.channelStore = this.findStore("ChannelStore");
      this.dispatcher = this.findDispatcher();
      this.relationshipStore = this.findOptionalStore("RelationshipStore");
      if (!this.userStore) this.reportMissing("UserStore");
      if (!this.channelStore) this.reportMissing("ChannelStore");
      if (!this.dispatcher) this.reportMissing("FluxDispatcher");
      if (!this.userStore || !this.channelStore || !this.dispatcher) return;
      this.dispatcher.subscribe("MESSAGE_CREATE", this.onMessageCreate);
      this.subscribedTo = this.dispatcher;
    } catch (err) {
      this.Api.Logger.warn("Wizz : abonnement impossible, réception désactivée", err);
    }
  }

  stopReception() {
    const d = this.subscribedTo;
    this.subscribedTo = null;
    if (d) {
      try {
        d.unsubscribe("MESSAGE_CREATE", this.onMessageCreate);
      } catch (err) {
        this.Api.Logger.warn("Wizz : désabonnement impossible", err);
      }
    }
    this.dispatcher = null;
    this.userStore = null;
    this.channelStore = null;
    this.relationshipStore = null;
    this.lastWizzBySender.clear();
  }

  /**
   * Handler MESSAGE_CREATE. Ne lit que event.optimistic, event.channelId, message.content,
   * message.timestamp (horodatage, pas du contenu), message.author.id, message.channel_id. Ne stocke ni ne journalise aucun contenu. Ne lève jamais.
   */
  handleMessageCreate(event) {
    try {
      if (!this.running || !event || event.optimistic) return;
      const message = event.message;
      if (!message) return;
      const content = message.content;
      if (typeof content !== "string") return;
      const keyword = this.keyword;
      if (typeof keyword !== "string" || keyword.trim() === "") return;
      // Seule comparaison de contenu : caractères invisibles retirés + trim, égalité stricte avec le mot-clé (sensible à la casse).
      // Un caractère invisible AU MILIEU du mot-clé est donc retiré aussi : "[WI\u200BZZ]" déclenche (cleaned === keyword).
      // Avec buttonOnly, il faut en plus au moins un des 4 caractères de la marque (hasMark) : un U+FEFF seul ne suffit pas.
      const cleaned = content.replace(INVISIBLE_RE, "").trim();
      if (cleaned === "" || cleaned !== keyword) return; // vide / marque seule : jamais de déclenchement
      const hasMark = MARK_ANY_RE.test(content);
      if (this.buttonOnly && !hasMark) return;
      // message rejoué (RESUME) : plus vieux que 120 s. Timestamp absent/illisible/futur => pas de filtre.
      const ts = message.timestamp;
      if (typeof ts === "string") {
        const t = Date.parse(ts);
        if (Number.isFinite(t) && Date.now() - t > MAX_MESSAGE_AGE_MS) return;
      }
      const author = message.author;
      const senderId = author ? author.id : undefined;
      if (typeof senderId !== "string" || senderId === "") return;
      const me = this.userStore.getCurrentUser();
      if (!me || me.id === undefined || me.id === senderId) return;
      const channelId = message.channel_id ?? event.channelId;
      if (typeof channelId !== "string" || channelId === "") return;
      const channel = this.channelStore.getChannel(channelId);
      if (!channel || (channel.type !== DM_CHANNEL && channel.type !== GROUP_DM_CHANNEL)) return;
      if (this.isSenderBlocked(senderId)) return;
      const now = Date.now();
      const cooldownMs = normalizeCooldown(this.receiveCooldown) * 1000;
      const last = this.lastWizzBySender.get(senderId);
      if (last !== undefined && now >= last && now - last < cooldownMs) return;
      if (this.triggerWizz() === false) return;
      this.recordWizz(senderId, now, cooldownMs);
    } catch (err) {
      this.Api.Logger.warn("Wizz : message ignoré (erreur)", err);
    }
  }

  recordWizz(senderId, now, cooldownMs) {
    const map = this.lastWizzBySender;
    map.delete(senderId); // réinsère en fin : l'ordre d'insertion = ancienneté
    map.set(senderId, now);
    if (map.size > COOLDOWN_MAP_SOFT_LIMIT) {
      for (const [id, ts] of map) if (now < ts || now - ts >= cooldownMs) map.delete(id);
    }
    while (map.size > COOLDOWN_MAP_HARD_LIMIT) map.delete(map.keys().next().value);
  }

  /** Applique un changement venu du panneau (UI.buildSettingsPanel : onChange(categoryId, settingId, value)). */
  onSettingChange(categoryId, id, value) {
    if (!this.running) return;
    if (id === "volume") {
      // slider en % ; une chaîne numérique est convertie avant la division
      const n = typeof value === "string" && value.trim() !== "" ? Number(value) : value;
      this.volume = normalizeVolume(typeof n === "number" ? n / 100 : n);
    }
    else if (id === "soundMuted") this.soundMuted = normalizeBool(value, this.soundMuted);
    else if (id === "intensity") this.intensity = normalizeIntensity(value);
    else if (id === "shakeDisabled") this.shakeDisabled = normalizeBool(value, this.shakeDisabled);
    else if (id === "keyword") this.keyword = normalizeKeyword(value);
    else if (id === "receiveCooldown") this.receiveCooldown = normalizeCooldown(value);
    else if (id === "buttonOnly") this.buttonOnly = normalizeBool(value, this.buttonOnly);
    else if (id === "sendButton") {
      this.sendButton = normalizeBool(value, this.sendButton);
      this.saveSettings();
      this.startSendButton(); // à chaud : (re)démarre ou arrête le module selon le réglage
      return;
    }
    else return;
    this.saveSettings();
  }

  /**
   * Module du bouton d'envoi : isolé. Toute exception (construction, start, stop) est attrapée ici et
   * ne doit jamais empêcher la réception, le son, le panneau ni stop().
   */
  startSendButton() {
    this.stopSendButton();
    if (!this.sendButton || !this.running) return;
    try {
      const mod = new SendButton({
        Api: this.Api,
        getKeyword: () => this.keyword,
        getDispatcher: () => this.dispatcher,
        getCurrentUserId: () => {
          const me = this.userStore ? this.userStore.getCurrentUser() : null;
          return me && typeof me.id === "string" ? me.id : null;
        },
        shown: this.missingShown,
        getCooldownUntil: () => this.sendCooldownUntil,
        setCooldownUntil: (t) => { this.sendCooldownUntil = t; },
      });
      this.sendButtonModule = mod; // avant start() : stop() nettoie même un démarrage partiel
      mod.start();
    } catch (err) {
      this.Api.Logger.warn("Wizz : bouton d'envoi indisponible", err);
    }
  }

  stopSendButton() {
    const mod = this.sendButtonModule;
    this.sendButtonModule = null;
    if (!mod) return;
    try {
      mod.stop();
    } catch (err) {
      this.Api.Logger.warn("Wizz : arrêt du bouton d'envoi en erreur", err);
    }
  }

  onTestClick() {
    if (!this.running) return;
    if (this.triggerWizz() !== false) return;
    if (!this.running) return;
    const msg = this.shakeDisabled && this.soundMuted
      ? "Wizz : son coupé et tremblement désactivés, rien à tester"
      : "Wizz : fenêtre introuvable";
    try {
      this.Api.UI.showToast(msg, { type: "warning" });
    } catch (e) {
      // le toast est facultatif
    }
  }

  /** Panneau de réglages (UI.buildSettingsPanel). Repli : petit élément DOM avec le bouton test. */
  getSettingsPanel() {
    try {
      return this.Api.UI.buildSettingsPanel({
        onChange: (categoryId, id, value) => this.onSettingChange(categoryId, id, value),
        settings: [
          { type: "slider", id: "volume", name: "Volume", note: "Volume du son du wizz.", value: Math.round(this.volume * 100), min: 0, max: 100, units: "%", markers: [0, 25, 50, 75, 100] },
          { type: "switch", id: "soundMuted", name: "Son coupé", note: "Coupe le son du wizz.", value: this.soundMuted },
          {
            type: "dropdown", id: "intensity", name: "Intensité du tremblement", value: this.intensity,
            options: [{ label: "Faible", value: "low" }, { label: "Moyenne", value: "medium" }, { label: "Forte", value: "high" }],
          },
          { type: "switch", id: "shakeDisabled", name: "Tremblement désactivé", note: "Son seul, sans tremblement de l'écran.", value: this.shakeDisabled },
          { type: "text", id: "keyword", name: "Mot-clé de réception", note: "Un message privé contenant exactement ce mot déclenche un wizz chez toi (vide = [WIZZ]).", value: this.keyword, placeholder: DEFAULT_SETTINGS.keyword, maxLength: KEYWORD_MAX },
          { type: "slider", id: "receiveCooldown", name: "Délai entre deux wizz reçus", note: "Par expéditeur. 0 = aucun délai.", value: this.receiveCooldown, min: 0, max: COOLDOWN_MAX, units: "s", markers: [0, 10, 30, 60, 120, 300] },
          { type: "switch", id: "sendButton", name: "Afficher le bouton Wizz dans la barre de saisie", note: "Messages privés et groupes : envoie ton mot-clé (10 s entre deux envois).", value: this.sendButton },
          { type: "switch", id: "buttonOnly", name: "Wizz uniquement via le bouton (ignorer le texte tapé à la main)", note: "Ignore les messages tapés à la main : seul le bouton Wizz déclenche l'effet. Tes amis doivent avoir la dernière version du plugin (sinon ils ne reçoivent plus tes wizz).", value: this.buttonOnly },
          { type: "button", id: "wizz-test", name: "Tester", note: "Déclenche un wizz maintenant.", children: "Tester le wizz", onClick: () => this.onTestClick() },
        ],
      });
    } catch (err) {
      this.Api.Logger.warn("Wizz : panneau de réglages indisponible, panneau de secours", err);
      return this.buildFallbackPanel();
    }
  }

  buildFallbackPanel() {
    const DOM = this.Api.DOM;
    return DOM.createElement(
      "div", {},
      DOM.createElement("div", { textContent: "Wizz : panneau de réglages indisponible." }),
      // propriété onclick (pas de listener à retirer)
      DOM.createElement("button", { textContent: "Tester le wizz", onclick: () => this.onTestClick() }),
    );
  }

  /**
   * Déclenchable depuis la console DevTools de Discord :
   *   BdApi.Plugins.get("Wizz")?.instance?.triggerWizz()
   * (repli, posé pendant start()) :
   *   window.WizzPlugin.triggerWizz()
   */
  triggerWizz(intensity) {
    if (!this.running) return false;
    if (this.shakeDisabled) {
      // son seul ; muet aussi : rien du tout
      this.endShake();
      if (this.soundMuted) return false;
      this.playSound();
      return true;
    }
    const el = document.getElementById("app-mount");
    if (!el) return false;
    this.endShake(); // redémarrage propre si une animation est en cours
    this.el = el;
    const key = intensity || this.intensity;
    const cls = Object.hasOwn(INTENSITY_CLASSES, key) ? INTENSITY_CLASSES[key] : INTENSITY_CLASSES.medium;
    el.classList.add(cls);
    void el.offsetWidth; // force le reflow
    el.addEventListener("animationend", this.onAnimEnd);
    el.classList.add(SHAKE_CLASS);
    this.timer = setTimeout(() => this.endShake(), SAFETY_MS);
    this.playSound(); // fonction indépendante : n'empêche jamais le tremblement
    return true;
  }

  getVolume() {
    return normalizeVolume(this.volume);
  }

  /** Joue le son (mp3 intégré, sinon bzzzt Web Audio). Ne lève jamais d'exception. */
  playSound() {
    if (!this.running || this.soundMuted) return;
    try {
      if (SOUND_DATA_URI && !this.mp3Broken) this.playMp3();
      else this.playBuzz();
    } catch (err) {
      this.soundFailed(err);
    }
  }

  playMp3() {
    if (!this.audio) {
      // Blob + URL d'objet plutôt que data URI : plus sûr vis-à-vis de la CSP de Discord.
      const bin = atob(SOUND_DATA_URI.slice(SOUND_DATA_URI.indexOf(",") + 1));
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      const url = URL.createObjectURL(new Blob([bytes], { type: "audio/mpeg" }));
      let created;
      try {
        created = new Audio(url);
      } catch (err) {
        URL.revokeObjectURL(url); // pas de fuite si la création échoue
        throw err;
      }
      this.soundUrl = url;
      this.audio = created;
      if (typeof created.addEventListener === "function") {
        created.addEventListener("error", () => {
          if (this.running && this.audio === created) this.mp3Failed(created.error || new Error("erreur de chargement audio"));
        });
      }
    }
    const audio = this.audio;
    audio.volume = this.getVolume();
    audio.currentTime = 0; // un nouveau wizz redémarre le son
    const result = audio.play();
    if (result && typeof result.catch === "function") {
      result.catch((err) => {
        // stop() pendant un play() en vol : rejet AbortError attendu, pas une vraie erreur
        if (!this.running || this.audio !== audio || (err && err.name === "AbortError")) return;
        if (err && err.name === "NotSupportedError") this.mp3Failed(err);
        else this.soundFailed(err);
      });
    }
  }

  /** mp3 inutilisable (ex. blob: bloqué par la CSP) : bascule définitive sur le bzzzt. */
  mp3Failed(err) {
    this.mp3Broken = true;
    this.releaseMp3();
    this.soundFailed(err, "Wizz : mp3 bloqué, son de secours utilisé");
    try {
      this.playBuzz();
    } catch (e) {
      this.Api.Logger.warn("Wizz : son de secours impossible", e);
    }
  }

  /** Petit « bzzzt » ~0,5 s : oscillateur + enveloppe de gain. */
  playBuzz() {
    if (!this.audioCtx) {
      const Ctx = window.AudioContext || window.webkitAudioContext;
      this.audioCtx = new Ctx();
    }
    const ctx = this.audioCtx;
    if (ctx.state === "suspended" && ctx.resume) ctx.resume().catch((err) => {
        if (this.audioCtx !== ctx || !this.running) return;
        this.soundFailed(err);
      });
    const t = ctx.currentTime;
    const osc = ctx.createOscillator();
    const gain = ctx.createGain();
    osc.type = "sawtooth";
    osc.frequency.setValueAtTime(140, t);
    osc.frequency.linearRampToValueAtTime(90, t + 0.5);
    const peak = this.getVolume() * 0.6;
    gain.gain.setValueAtTime(0.0001, t);
    gain.gain.linearRampToValueAtTime(peak, t + 0.03);
    gain.gain.linearRampToValueAtTime(0.0001, t + 0.5);
    osc.connect(gain);
    gain.connect(ctx.destination);
    osc.start(t);
    osc.stop(t + 0.5);
  }

  soundFailed(err, message) {
    this.Api.Logger.warn("Wizz : lecture du son impossible", err);
    if (this.soundErrorShown) return;
    this.soundErrorShown = true;
    try {
      this.Api.UI.showToast(message || "Wizz : impossible de jouer le son", { type: "error" });
    } catch (e) {
      // le toast est facultatif
    }
  }

  releaseSound() {
    this.releaseMp3();
    const ctx = this.audioCtx;
    this.audioCtx = null;
    if (ctx) {
      try {
        const r = ctx.close();
        if (r && typeof r.catch === "function") r.catch(() => {});
      } catch (e) {
        // déjà fermé
      }
    }
  }

  releaseMp3() {
    const audio = this.audio;
    this.audio = null;
    if (audio) {
      try {
        audio.pause();
        audio.currentTime = 0;
        audio.removeAttribute("src");
        if (audio.load) audio.load();
      } catch (e) {
        // rien à libérer de plus
      }
    }
    if (this.soundUrl) {
      URL.revokeObjectURL(this.soundUrl);
      this.soundUrl = null;
    }
  }

  endShake() {
    if (this.timer !== null) {
      clearTimeout(this.timer);
      this.timer = null;
    }
    const el = this.el;
    if (el) {
      el.removeEventListener("animationend", this.onAnimEnd);
      el.classList.remove(SHAKE_CLASS, ...Object.values(INTENSITY_CLASSES));
      this.el = null;
    }
  }
};
