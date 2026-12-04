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
