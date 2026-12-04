/**
 * @name Wizz
 * @author Wizz
 * @description Effet wizz façon MSN : fait trembler la fenêtre Discord.
 * @version 0.1.0
 */

// Les marqueurs /*@CSS*/ et /*@SOUND*/ sont remplacés par build.mjs.
const CSS = "#app-mount {\n  --wizz-amp: 8px;\n}\n#app-mount.wizz-weak { --wizz-amp: 4px; }\n#app-mount.wizz-medium { --wizz-amp: 8px; }\n#app-mount.wizz-strong { --wizz-amp: 16px; }\n\n@keyframes wizz-shake {\n  0%, 100% { transform: translate(0, 0); }\n  10% { transform: translate(calc(var(--wizz-amp) * -1), calc(var(--wizz-amp) * 0.5)); }\n  20% { transform: translate(var(--wizz-amp), calc(var(--wizz-amp) * -0.5)); }\n  30% { transform: translate(calc(var(--wizz-amp) * -1), calc(var(--wizz-amp) * -0.75)); }\n  40% { transform: translate(var(--wizz-amp), calc(var(--wizz-amp) * 0.75)); }\n  50% { transform: translate(calc(var(--wizz-amp) * -0.75), var(--wizz-amp)); }\n  60% { transform: translate(calc(var(--wizz-amp) * 0.75), calc(var(--wizz-amp) * -1)); }\n  70% { transform: translate(calc(var(--wizz-amp) * -0.5), calc(var(--wizz-amp) * 0.5)); }\n  80% { transform: translate(calc(var(--wizz-amp) * 0.5), calc(var(--wizz-amp) * -0.5)); }\n  90% { transform: translate(calc(var(--wizz-amp) * -0.25), calc(var(--wizz-amp) * 0.25)); }\n}\n\n#app-mount.wizz-shake {\n  animation: wizz-shake 0.8s linear 1;\n}\n";
// Data URI complète ("data:audio/mpeg;base64,...") de assets/wizz.mp3 (null si absent).
const SOUND_DATA_URI = "data:audio/mpeg;base64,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QU1FMy4xMDCqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqv/7EGQfD/AAAGkAAAAIAAANIAAAAQAAAaQAAAAgAAA0gAAABKqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq//sQZEEP8AAAaQAAAAgAAA0gAAABAAABpAAAACAAADSAAAAEqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqr/+xBkYw/wAABpAAAACAAADSAAAAEAAAGkAAAAIAAANIAAAASqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqv/7EGSFD/AAAGkAAAAIAAANIAAAAQAAAaQAAAAgAAA0gAAABKqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq//sQZKcP8AAAaQAAAAgAAA0gAAABAAABpAAAACAAADSAAAAEqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqr/+xBkyQ/wAABpAAAACAAADSAAAAEAAAGkAAAAIAAANIAAAASqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqg==";

// Marque invisible (4 caractères de largeur nulle : U+200B U+200C U+200D U+2060 ; String.prototype.trim() ne les retire pas).
// Le bouton envoie keyword + WIZZ_MARK ; la réception l'exige quand le réglage buttonOnly est actif. Utilisée par sendbutton.js (inliné ci-dessous).
// SUPPOSÉ, non testé dans Discord : que Discord conserve ces caractères (sinon garde-fou de sendbutton.js).
const WIZZ_MARK = "\u200B\u200C\u200D\u2060";
// Caractères invisibles (U+200B..U+200D, U+2060, U+FEFF) : retirés avant toute comparaison de contenu, au cas où Discord n'en
// garderait qu'une partie. Drapeau g : à utiliser UNIQUEMENT avec replace() (jamais test()/exec(), lastIndex).
const INVISIBLE_RE = /[\u200B-\u200D\u2060\uFEFF]/g;
// Au moins UN des 4 caractères de la marque (sans drapeau g : test() sans état). Marque « présente » = marque au moins partielle.
const MARK_ANY_RE = /[\u200B\u200C\u200D\u2060]/;

// Module « bouton d'envoi » : inliné dans dist/Wizz.plugin.js par build.mjs (marqueur SENDBUTTON de plugin.js).
// ISOLÉ : dépend de modules internes de Discord qui changent souvent. Toute exception de ce module est
// attrapée par le plugin principal ; elle ne doit jamais empêcher la réception, le son ni le panneau.
//
// Injection : DOM (MutationObserver sur #app-mount + abonnement Flux CHANNEL_SELECT), pas de patch React.
// Voir le rapport de l'étape 7 : sélecteurs et signature d'envoi, vérifié vs supposé.

const SB_STYLE_ID = "wizz-send-style";
const SB_ATTR = "data-wizz-send";
const SB_CLASS = "wizz-send-button";
const SB_DISABLED_CLASS = "wizz-send-disabled";
const SB_COOLDOWN_MS = 10000; // cooldown d'ENVOI (réception : réglage receiveCooldown)
const SB_SEND_GUARD_MS = 15000; // sécurité : promesse d'envoi ni résolue ni rejetée => on libère `sending` (sans cooldown)
const SB_BUSY_TOAST_MS = 3000; // espacement minimal du toast « envoi en cours »
const SB_SCAN_DELAY_MS = 50; // regroupe les rafales de mutations du DOM en un seul scan
const SB_LABEL = "Envoyer un wizz";
// Suppression du message envoyé (décision utilisateur : il ne reste pas dans le chat).
// COMPROMIS : la suppression est retardée (SB_DELETE_DELAY_MS) pour que le destinataire reçoive son MESSAGE_CREATE avant le
// MESSAGE_DELETE (ordre SUPPOSÉ, non testé dans Discord). Un ami HORS LIGNE ne verra donc jamais le message ni le wizz
// (supprimé avant sa reconnexion) : c'est voulu.
const SB_DELETE_DELAY_MS = 1000;
const SB_OWN_MESSAGE_WINDOW_MS = 30000; // au-delà de 30 s après le clic, un message n'est plus « le nôtre »
// Diagnostic « marque retirée » : armé au succès de l'envoi. Si, SB_MARK_CHECK_MS plus tard, aucun message MARQUÉ n'est arrivé
// mais un message SANS marque au même contenu, on conclut que Discord a retiré la marque. FAUX POSITIF RÉSIDUEL (rare) : si
// l'utilisateur tape lui-même le mot-clé dans cette fenêtre de 5 s, et que le message marqué n'est pas encore arrivé, le toast
// part à tort. Accepté : le toast est unique et sans conséquence autre qu'un avertissement.
const SB_MARK_CHECK_MS = 5000;
// D5 (connu, NON corrigé) : si le plugin s'arrête (stop()) dans la seconde qui suit l'envoi, les timers de suppression sont
// annulés et le message reste visible dans le chat.
const SB_TOAST_DELETE_FAILED = "Wizz : impossible de supprimer le message envoyé";
const SB_TOAST_MARK_LOST = "Wizz : Discord a retiré la marque invisible, le wizz ne marchera pas chez tes amis tant que « uniquement via le bouton » est activé. Désactive cette option dans les réglages de Wizz.";
// Sélecteurs tolérants (aucune classe hachée exacte). SUPPOSÉS pour Discord actuel : voir rapport.
const SB_CONTAINER_SELECTOR = '[class*="channelTextArea"] [class*="buttons_"]';
const SB_FALLBACK_SELECTOR = ".expression-picker-chat-input-button"; // classe littérale (utilisée aussi par Vencord)
// Seule la barre de saisie PRINCIPALE convient : le bouton envoie au salon SÉLECTIONNÉ, jamais à la cible d'une autre
// zone de saisie (carte de profil, édition inline d'un message, dialogues/modales). La barre principale est dans un <form> ;
// les exclusions sont des ancêtres typiques de ces autres zones (SUPPOSÉ pour Discord actuel, tolérant aux classes hachées).
const SB_EXCLUDE_SELECTOR = '.user-profile-popout, [role="dialog"], [id^="chat-messages-"], [class*="userProfile"], [class*="popout"], [class*="modal"]';
const SB_ICON = '<svg viewBox="0 0 24 24" width="22" height="22" aria-hidden="true" focusable="false"><path fill="currentColor" d="M13 2 4 14h6l-1 8 9-12h-6z"/></svg>';
const SB_CSS = `
.wizz-send-button {
  display: flex;
  align-items: center;
  justify-content: center;
  flex: 0 0 auto;
  width: 32px;
  height: 32px;
  margin: 0 2px;
  border-radius: 4px;
  cursor: pointer;
  color: var(--interactive-icon-default, var(--interactive-normal, #b5bac1));
}
.wizz-send-button:hover { color: var(--interactive-icon-hover, var(--interactive-hover, #dbdee1)); }
.wizz-send-button:active { color: var(--interactive-icon-active, var(--interactive-active, #ffffff)); }
.wizz-send-button:focus-visible { outline: 2px solid var(--focus-primary, #00a8fc); }
.wizz-send-button.wizz-send-disabled {
  opacity: 0.4;
  cursor: not-allowed;
  color: var(--interactive-muted, #4e5058);
}
`;
const SB_DM_CHANNEL = 1; // ChannelTypes.DM
const SB_GROUP_DM_CHANNEL = 3; // ChannelTypes.GROUP_DM

class SendButton {
  /**
   * ctx = { Api, getKeyword(): string, getDispatcher(): dispatcher Flux ou null, getCurrentUserId(): string|null, shown: Set (toasts déjà montrés),
   *         getCooldownUntil(): number, setCooldownUntil(t) : échéance du cooldown, conservée par le plugin principal }
   */
  constructor(ctx) {
    this.ctx = ctx;
    this.Api = ctx.Api;
    this.started = false;
    this.session = 0; // incrémenté par stop() : invalide les envois en vol
    this.selectedChannelStore = null;
    this.channelStore = null;
    this.messageActions = null;
    this.observer = null;
    this.dispatcher = null;
    this.scanTimer = null;
    this.cooldownTimer = null;
    this.sending = false;
    this.sendSeq = 0; // identifie l'envoi courant : un résultat d'un envoi périmé est ignoré
    this.guardTimer = null;
    this.busyToastAt = 0;
    this.pending = null; // envoi en attente de son MESSAGE_CREATE : { seq, channelId, keyword, at, sawUnmarked } (un seul à la fois, indexé par seq)
    this.markTimer = null; // un seul timer, armé au succès de l'envoi : diagnostic « marque retirée » (5 s), puis fin de fenêtre (30 s)
    this.deleteTimers = new Set(); // timers de suppression planifiés (annulés par stop())
    this.ownDispatcher = null; // dispatcher auquel l'abonnement MESSAGE_CREATE dédié est attaché
    this.buttons = new Set();
    // Mêmes références pour add/remove des listeners et subscribe/unsubscribe.
    this.onChannelSelect = () => this.scheduleScan();
    this.onOwnMessage = (event) => this.handleOwnMessage(event); // référence dédiée (≠ handler de réception)
    this.onClick = (ev) => this.handleClick(ev);
    this.onKeyDown = (ev) => {
      if (!ev || ev.repeat || (ev.key !== "Enter" && ev.key !== " ")) return;
      this.handleClick(ev);
    };
  }

  start() {
    if (this.started) return;
    if (!this.resolveModules()) return;
    const root = this.findRoot();
    if (!root) return this.reportMissing("app-mount");
    if (typeof MutationObserver !== "function") return this.reportMissing("MutationObserver");
    this.started = true; // à partir d'ici, stop() nettoie tout, même si la suite lève
    try {
      this.Api.DOM.addStyle(SB_STYLE_ID, SB_CSS);
      this.observer = new MutationObserver(() => this.scheduleScan());
      this.observer.observe(root, { childList: true, subtree: true });
      this.subscribeChannelSelect();
      this.armCooldownTimer(); // cooldown conservé par le plugin (réglage coupé/remis) : on le rejoue
      this.scan();
    } catch (err) {
      this.warn("démarrage impossible", err);
      this.stop();
      this.reportOnce("sendbutton-start", "Wizz : bouton d'envoi désactivé (erreur au démarrage)");
    }
  }

  stop() {
    this.session++;
    this.started = false;
    this.sending = false;
    this.sendSeq++;
    this.busyToastAt = 0;
    if (this.guardTimer !== null) {
      clearTimeout(this.guardTimer);
      this.guardTimer = null;
    }
    if (this.scanTimer !== null) {
      clearTimeout(this.scanTimer);
      this.scanTimer = null;
    }
    if (this.cooldownTimer !== null) {
      clearTimeout(this.cooldownTimer);
      this.cooldownTimer = null;
    }
    const obs = this.observer;
    this.observer = null;
    if (obs) {
      try {
        obs.disconnect();
      } catch (err) {
        this.warn("désabonnement du MutationObserver impossible", err);
      }
    }
    const d = this.dispatcher;
    this.dispatcher = null;
    if (d) {
      try {
        d.unsubscribe("CHANNEL_SELECT", this.onChannelSelect);
      } catch (err) {
        this.warn("désabonnement CHANNEL_SELECT impossible", err);
      }
    }
    for (const t of this.deleteTimers) clearTimeout(t);
    this.deleteTimers.clear();
    this.clearPending();
    const od = this.ownDispatcher;
    this.ownDispatcher = null;
    if (od) {
      try {
        od.unsubscribe("MESSAGE_CREATE", this.onOwnMessage);
      } catch (err) {
        this.warn("désabonnement MESSAGE_CREATE (suppression) impossible", err);
      }
    }
    this.removeAll(); // inconditionnel : filet anti-orphelins
    try {
      this.Api.DOM.removeStyle(SB_STYLE_ID);
    } catch (err) {
      this.warn("retrait du style impossible", err);
    }
    this.selectedChannelStore = null;
    this.channelStore = null;
    this.messageActions = null;
  }

  // ---------- modules internes (chaque accès est protégé) ----------

  warn(msg, err) {
    try {
      this.Api.Logger.warn("Wizz (bouton d'envoi) : " + msg, err);
    } catch (e) {
      // journal facultatif
    }
  }

  /** Toast d'erreur UNE SEULE FOIS, bouton seul désactivé. Renvoie toujours false. */
  reportMissing(name) {
    this.warn("module Discord introuvable : " + name);
    this.reportOnce("sendbutton", "Wizz : bouton d'envoi désactivé, module Discord introuvable (" + name + ")");
    return false;
  }

  /** Toast d'erreur au plus une fois par clé et par instance du plugin (ctx.shown). */
  reportOnce(key, msg) {
    if (this.ctx.shown.has(key)) return;
    this.ctx.shown.add(key);
    this.toast(msg, "error");
  }

  findStore(name, method) {
    try {
      const w = this.Api.Webpack;
      const s = w && typeof w.getStore === "function" ? w.getStore(name) : null;
      return s && typeof s[method] === "function" ? s : null;
    } catch (err) {
      this.warn("recherche du store " + name + " impossible", err);
      return null;
    }
  }

  /**
   * MessageActions : VÉRIFIÉ dans Vencord (src/webpack/common/utils.ts : findByPropsLazy("editMessage","sendMessage")).
   * La paire ("sendMessage","receiveMessage") est SUPPOSÉE (donnée par le cahier des charges) ; essayée d'abord, l'autre en repli.
   */
  findMessageActions() {
    const w = this.Api.Webpack;
    for (const keys of [["sendMessage", "receiveMessage"], ["editMessage", "sendMessage"]]) {
      try {
        const m = w && typeof w.getByKeys === "function" ? w.getByKeys(...keys) : null;
        if (m && typeof m.sendMessage === "function") return m;
      } catch (err) {
        this.warn("recherche de MessageActions impossible", err);
      }
    }
    return null;
  }

  resolveModules() {
    this.selectedChannelStore = this.findStore("SelectedChannelStore", "getChannelId");
    if (!this.selectedChannelStore) return this.reportMissing("SelectedChannelStore");
    this.channelStore = this.findStore("ChannelStore", "getChannel");
    if (!this.channelStore) return this.reportMissing("ChannelStore");
    this.messageActions = this.findMessageActions();
    if (!this.messageActions) return this.reportMissing("MessageActions");
    return true;
  }

  findRoot() {
    try {
      return document.querySelector("#app-mount") || document.body || null;
    } catch (err) {
      return null;
    }
  }

  subscribeChannelSelect() {
    // Facultatif : le MutationObserver suffit seul. Pas de toast si le dispatcher manque.
    try {
      const d = this.ctx.getDispatcher();
      if (d && typeof d.subscribe === "function" && typeof d.unsubscribe === "function") {
        d.subscribe("CHANNEL_SELECT", this.onChannelSelect);
        this.dispatcher = d;
      }
    } catch (err) {
      this.warn("abonnement CHANNEL_SELECT impossible", err);
    }
  }

  /** id du canal courant s'il s'agit d'un MP ou d'un groupe privé, sinon null. Ne lève jamais. */
  currentChannelId() {
    try {
      const id = this.selectedChannelStore.getChannelId();
      if (typeof id !== "string" || id === "") return null;
      const ch = this.channelStore.getChannel(id);
      if (!ch) return null;
      return ch.type === SB_DM_CHANNEL || ch.type === SB_GROUP_DM_CHANNEL ? id : null;
    } catch (err) {
      return null;
    }
  }

  // ---------- injection DOM ----------

  scheduleScan() {
    if (!this.started || this.scanTimer !== null) return;
    this.scanTimer = setTimeout(() => {
      this.scanTimer = null;
      this.scan();
    }, SB_SCAN_DELAY_MS);
  }

  /** Conteneur acceptable : dans un <form> (barre de saisie) et hors carte de profil / dialogue / édition de message. */
  acceptContainer(c) {
    try {
      return !!c.closest("form") && !c.closest(SB_EXCLUDE_SELECTOR);
    } catch (err) {
      return false;
    }
  }

  /** UN seul conteneur (le premier acceptable), ou []. Le repli n'est tenté que si la recherche principale ne donne RIEN après filtrage. */
  findContainers() {
    let list = Array.from(document.querySelectorAll(SB_CONTAINER_SELECTOR)).filter((c) => this.acceptContainer(c));
    if (list.length === 0) {
      // repli : parents des boutons d'expression (GIF, sticker, emoji...), même filtrage
      for (const el of Array.from(document.querySelectorAll(SB_FALLBACK_SELECTOR))) {
        const p = el.parentElement || el.parentNode;
        if (p && !list.includes(p) && this.acceptContainer(p)) list.push(p);
      }
    }
    return list.slice(0, 1);
  }

  /** Une passe : ajoute le bouton là où il manque (une fois par barre), le retire ailleurs. Ne lève jamais. */
  scan() {
    if (!this.started) return;
    try {
      for (const b of [...this.buttons]) if (b.isConnected === false) this.removeButton(b);
      if (this.currentChannelId() === null) {
        // aucune requête DOM tant qu'il n'y a rien à retirer
        if (this.buttons.size > 0) this.removeAll();
        return;
      }
      const containers = this.findContainers();
      for (const c of containers) this.ensureButton(c);
      for (const b of [...this.buttons]) if (!containers.includes(b.parentNode)) this.removeButton(b);
    } catch (err) {
      this.warn("scan du DOM en erreur", err);
    }
  }

  ensureButton(container) {
    const existing = Array.from(container.querySelectorAll("[" + SB_ATTR + "]"));
    if (existing.length > 0) {
      if (!this.buttons.has(existing[0])) this.registerButton(existing[0]);
      for (let i = 1; i < existing.length; i++) this.removeButton(existing[i]);
      return;
    }
    const btn = document.createElement("div");
    btn.setAttribute(SB_ATTR, "1");
    btn.className = SB_CLASS;
    btn.setAttribute("role", "button");
    btn.setAttribute("tabindex", "0");
    btn.setAttribute("aria-label", SB_LABEL);
    btn.setAttribute("title", SB_LABEL);
    btn.innerHTML = SB_ICON; // constante statique, aucun contenu externe
    this.registerButton(btn);
    this.setDisabledVisual(btn, this.isCooling());
    container.insertBefore(btn, container.firstChild || null);
  }

  registerButton(btn) {
    btn.addEventListener("click", this.onClick);
    btn.addEventListener("keydown", this.onKeyDown);
    this.buttons.add(btn);
  }

  removeButton(btn) {
    try {
      btn.removeEventListener("click", this.onClick);
      btn.removeEventListener("keydown", this.onKeyDown);
    } catch (err) {
      this.warn("retrait des listeners impossible", err);
    }
    this.buttons.delete(btn);
    try {
      if (typeof btn.remove === "function") btn.remove();
      else if (btn.parentNode) btn.parentNode.removeChild(btn);
    } catch (err) {
      this.warn("retrait du bouton impossible", err);
    }
  }

  removeAll() {
    for (const b of [...this.buttons]) this.removeButton(b);
    try {
      // filet : un bouton orphelin (hors de notre ensemble) est retiré aussi
      for (const b of Array.from(document.querySelectorAll("[" + SB_ATTR + "]"))) this.removeButton(b);
    } catch (err) {
      this.warn("nettoyage des boutons orphelins impossible", err);
    }
  }

  setDisabledVisual(btn, disabled) {
    try {
      if (disabled) btn.classList.add(SB_DISABLED_CLASS);
      else btn.classList.remove(SB_DISABLED_CLASS);
      btn.setAttribute("aria-disabled", disabled ? "true" : "false");
    } catch (err) {
      this.warn("état visuel du bouton impossible", err);
    }
  }

  // ---------- envoi ----------

  isCooling() {
    return this.ctx.getCooldownUntil() > Date.now();
  }

  toast(msg, type) {
    try {
      this.Api.UI.showToast(msg, { type });
    } catch (e) {
      // le toast est facultatif
    }
  }

  handleClick(ev) {
    if (!this.started) return;
    try {
      if (ev && typeof ev.preventDefault === "function") ev.preventDefault();
      const now = Date.now();
      const until = this.ctx.getCooldownUntil();
      if (until > now) {
        this.toast("Wizz : patiente encore " + Math.ceil((until - now) / 1000) + " s", "info");
        return;
      }
      if (this.sending) {
        // retour visuel, rate-limité (pas de toast à chaque clic)
        if (now - this.busyToastAt >= SB_BUSY_TOAST_MS || now < this.busyToastAt) {
          this.busyToastAt = now;
          this.toast("Wizz : envoi en cours…", "info");
        }
        return;
      }
      const channelId = this.currentChannelId();
      if (channelId === null) return;
      const keyword = this.ctx.getKeyword();
      if (typeof keyword !== "string" || keyword.trim() === "") return;
      const session = this.session;
      const seq = ++this.sendSeq;
      // Attente de NOTRE message (suppression) : enregistrée avant l'envoi, car le MESSAGE_CREATE peut précéder la promesse.
      this.clearPending(); // un nouvel envoi remplace tout envoi précédent (et ses timers)
      this.pending = { seq, channelId, keyword, at: now, sawUnmarked: false };
      this.ensureOwnSubscription();
      this.sending = true; // anti-double-envoi armé dès le clic
      this.guardTimer = setTimeout(() => {
        // sécurité : promesse jamais réglée. On libère sans consommer le cooldown ; un résultat tardif sera ignoré.
        this.guardTimer = null;
        if (session !== this.session || seq !== this.sendSeq) return;
        this.sendSeq++;
        this.sending = false;
        this.clearPending(); // sinon deux envois rapprochés pourraient se croiser
        this.warn("envoi sans réponse après " + SB_SEND_GUARD_MS / 1000 + " s : libéré");
      }, SB_SEND_GUARD_MS);
      let pending;
      try {
        // Signature (VÉRIFIÉE dans Vencord src/utils/discord.tsx) : sendMessage(channelId, message, waitForChannelReady, options)
        // Contenu = mot-clé + WIZZ_MARK (marque invisible exigée à la réception quand « uniquement via le bouton » est actif).
        pending = this.messageActions.sendMessage(channelId, { content: keyword + WIZZ_MARK, tts: false, invalidEmojis: [], validNonShortcutEmojis: [] }, true, {});
      } catch (err) {
        this.sendFailed(session, seq, err);
        return;
      }
      Promise.resolve(pending).then(
        (res) => (res && res.ok === false ? this.sendFailed(session, seq, new Error("envoi refusé")) : this.sendDone(session, seq)),
        (err) => this.sendFailed(session, seq, err),
      );
    } catch (err) {
      this.endSending();
      this.warn("clic en erreur", err);
    }
  }

  /** Vide `pending` et son timer (diagnostic puis fin de fenêtre). */
  clearPending() {
    this.pending = null;
    if (this.markTimer !== null) {
      clearTimeout(this.markTimer);
      this.markTimer = null;
    }
  }

  /** Fin de l'envoi courant : libère `sending` et le timer de sécurité. */
  endSending() {
    this.sending = false;
    if (this.guardTimer !== null) {
      clearTimeout(this.guardTimer);
      this.guardTimer = null;
    }
  }

  armCooldownTimer() {
    const left = this.ctx.getCooldownUntil() - Date.now();
    if (left <= 0) return;
    if (this.cooldownTimer !== null) clearTimeout(this.cooldownTimer);
    this.cooldownTimer = setTimeout(() => {
      this.cooldownTimer = null;
      this.ctx.setCooldownUntil(0);
      for (const b of this.buttons) this.setDisabledVisual(b, false);
    }, Math.min(left, SB_COOLDOWN_MS));
  }

  sendDone(session, seq) {
    if (session !== this.session || seq !== this.sendSeq) return; // stop() ou sécurité 15 s entre-temps : on ne fait rien
    this.endSending();
    this.ctx.setCooldownUntil(Date.now() + SB_COOLDOWN_MS);
    for (const b of this.buttons) this.setDisabledVisual(b, true);
    this.armCooldownTimer();
    this.armMarkCheck(session, seq);
  }

  /** Diagnostic « marque retirée » : voir SB_MARK_CHECK_MS (faux positif résiduel documenté là). */
  armMarkCheck(session, seq) {
    if (!this.pending || this.pending.seq !== seq) return; // message marqué déjà reçu (consommé) : rien à diagnostiquer
    if (this.markTimer !== null) clearTimeout(this.markTimer);
    this.markTimer = setTimeout(() => {
      this.markTimer = null;
      if (session !== this.session) return;
      const p = this.pending;
      if (!p || p.seq !== seq) return;
      if (!p.sawUnmarked) {
        // aucun message vu : on garde pending jusqu'à l'échéance de la fenêtre de 30 s, puis il est vidé EN SILENCE
        this.markTimer = setTimeout(() => {
          this.markTimer = null;
          if (session === this.session && this.pending && this.pending.seq === seq) this.pending = null;
        }, Math.max(0, SB_OWN_MESSAGE_WINDOW_MS - SB_MARK_CHECK_MS));
        return;
      }
      this.clearPending();
      this.warn("la marque invisible n'a pas survécu : message conservé");
      this.reportOnce("sendbutton-mark-lost", SB_TOAST_MARK_LOST);
    }, SB_MARK_CHECK_MS);
  }

  /** Échec (rejet, exception synchrone, réponse refusée) : toast, cooldown NON consommé. */
  sendFailed(session, seq, err) {
    if (this.pending && this.pending.seq === seq) this.clearPending(); // échec : rien en attente (un échec tardif d'un ancien envoi ne touche pas le pending du suivant)
    if (session !== this.session || seq !== this.sendSeq) return;
    this.endSending();
    this.warn("envoi impossible", err);
    this.toast("Wizz : envoi impossible (limite atteinte, permission ou utilisateur bloqué ?)", "error");
  }

  // ---------- suppression du message envoyé ----------

  /** Abonnement MESSAGE_CREATE dédié (même dispatcher que la réception), posé au premier clic, retiré par stop(). */
  ensureOwnSubscription() {
    if (this.ownDispatcher) return;
    try {
      const d = this.ctx.getDispatcher();
      if (d && typeof d.subscribe === "function" && typeof d.unsubscribe === "function") {
        d.subscribe("MESSAGE_CREATE", this.onOwnMessage);
        this.ownDispatcher = d;
      } else {
        this.warn("dispatcher introuvable : suppression du message impossible");
        this.reportOnce("sendbutton-no-dispatcher", "Wizz : suppression du message impossible, dispatcher Discord introuvable");
      }
    } catch (err) {
      this.warn("abonnement MESSAGE_CREATE (suppression) impossible", err);
    }
  }

  /**
   * MESSAGE_CREATE : est-ce NOTRE message envoyé par le bouton ? Identification stricte : auteur = utilisateur courant,
   * non optimiste, même canal que l'envoi en attente, reçu dans les 30 s, contenu (invisibles retirés, trim) == mot-clé envoyé,
   * ET au moins un caractère de la marque. Un message de moi SANS marque (tapé à la main) ne consomme PAS `pending` : il note
   * seulement sawUnmarked (diagnostic « marque retirée », armMarkCheck) et n'est jamais supprimé.
   * Ne stocke ni ne journalise le contenu. Ne lève jamais.
   */
  handleOwnMessage(event) {
    try {
      const pend = this.pending;
      if (!this.started || !pend || !event || event.optimistic) return;
      const message = event.message;
      if (!message || typeof message.content !== "string") return;
      const author = message.author;
      const meId = this.ctx.getCurrentUserId();
      if (typeof meId !== "string" || meId === "" || !author || author.id !== meId) return;
      const channelId = message.channel_id ?? event.channelId;
      if (channelId !== pend.channelId) return;
      const elapsed = Date.now() - pend.at;
      if (elapsed > SB_OWN_MESSAGE_WINDOW_MS) {
        this.clearPending(); // fenêtre dépassée : plus rien n'est en attente
        return;
      }
      const content = message.content;
      const cleaned = content.replace(INVISIBLE_RE, "").trim();
      if (cleaned === "" || cleaned !== pend.keyword) return;
      const hasMark = MARK_ANY_RE.test(content);
      if (!hasMark) {
        pend.sawUnmarked = true; // peut-être la marque retirée par Discord, peut-être un message tapé à la main : on tranche plus tard
        return;
      }
      const messageId = message.id;
      if (typeof messageId !== "string" || messageId === "") return;
      this.clearPending(); // consommé : une seule suppression par envoi (timer de diagnostic annulé)
      const session = this.session;
      const timer = setTimeout(() => {
        this.deleteTimers.delete(timer);
        if (session !== this.session) return;
        this.deleteSent(session, channelId, messageId);
      }, SB_DELETE_DELAY_MS);
      this.deleteTimers.add(timer);
    } catch (err) {
      this.warn("message envoyé non traité", err);
    }
  }

  /**
   * deleteMessage(channelId, messageId) : VÉRIFIÉ (Vencord messageClickActions : findByPropsLazy("deleteMessage","startEditMessage"),
   * MessageActions.deleteMessage(channel.id, msg.id)). SUPPOSÉ : même module que sendMessage ; sinon repli par ces deux clés.
   */
  findDelete() {
    const m = this.messageActions;
    if (m && typeof m.deleteMessage === "function") return m;
    try {
      const w = this.Api.Webpack;
      const alt = w && typeof w.getByKeys === "function" ? w.getByKeys("deleteMessage", "startEditMessage") : null;
      if (alt && typeof alt.deleteMessage === "function") return alt;
    } catch (err) {
      this.warn("recherche de deleteMessage impossible", err);
    }
    return null;
  }

  deleteFailed(err) {
    this.warn("suppression du message envoyé impossible", err);
    this.reportOnce("sendbutton-delete-failed", SB_TOAST_DELETE_FAILED);
  }

  deleteSent(session, channelId, messageId) {
    try {
      const mod = this.findDelete();
      if (!mod) {
        this.warn("module Discord introuvable : deleteMessage");
        this.reportOnce("sendbutton-delete-missing", "Wizz : suppression du message désactivée, module introuvable (deleteMessage)");
        return;
      }
      const res = mod.deleteMessage(channelId, messageId);
      Promise.resolve(res).then(
        (r) => { if (r && r.ok === false && session === this.session) this.deleteFailed(new Error("suppression refusée")); },
        (err) => { if (session === this.session) this.deleteFailed(err); },
      );
    } catch (err) {
      this.deleteFailed(err);
    }
  }
}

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
