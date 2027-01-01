// LiveKit meeting call manager, page hook and incoming meeting ringer.
// The audio connection lives outside the LiveView page, so moving to other
// pages (Space chat, feed, profile) keeps the call going. A small dock shows
// the call and gives quick links back to the meeting and the Space chat.
const LIVEKIT_CDN = "https://cdn.jsdelivr.net/npm/livekit-client@2/+esm"

const csrfToken = () =>
  document.querySelector("meta[name='csrf-token']")?.getAttribute("content") || ""

// The call is saved per tab so it can rejoin after a full page reload or a
// move to a page in another LiveView session.
const CALL_STORE = "ooll:call:v1"

// A full page load (for example another LiveView session or a browser refresh)
// breaks the audio socket. Keep the saved call so the next page can rejoin it.
let unloading = false
if (typeof window !== "undefined") {
  window.addEventListener("beforeunload", () => { unloading = true })
  window.addEventListener("pagehide", () => { unloading = true })
  window.addEventListener("pageshow", () => { unloading = false })
}

function saveCall(data) {
  try { sessionStorage.setItem(CALL_STORE, JSON.stringify(data)) } catch (_e) {}
}

function loadCall() {
  try {
    const raw = sessionStorage.getItem(CALL_STORE)
    if (!raw) return null
    const data = JSON.parse(raw)
    if (!data || !data.code || !data.token || !data.url || Date.now() - (data.savedAt || 0) > 2 * 60 * 60 * 1000) {
      sessionStorage.removeItem(CALL_STORE)
      return null
    }
    return data
  } catch (_e) {
    return null
  }
}

function clearCall() {
  try { sessionStorage.removeItem(CALL_STORE) } catch (_e) {}
}

// LiveView navigation keeps the page (and the call) alive; cross-session
// moves fall back to a full load and the saved call rejoins by itself.
function navigateTo(href) {
  if (window.liveSocket && typeof window.liveSocket.pushNavigate === "function") {
    window.liveSocket.pushNavigate(href)
  } else {
    window.location.href = href
  }
}

function remember(session) {
  if (!session || !session.token || !session.url) return
  saveCall({
    code: session.code,
    meta: session.meta,
    url: session.url,
    token: session.token,
    allowScreen: session.allowScreen,
    allowVideo: session.allowVideo,
    turnUrl: session.turnUrl,
    turnUsername: session.turnUsername,
    turnCredential: session.turnCredential,
    savedAt: Date.now(),
  })
}

const CallManager = {
  session: null,
  client: null,

  loadClient() {
    if (!this.client) {
      this.client = import(/* webpackIgnore: true */ LIVEKIT_CDN).catch((e) => {
        this.client = null
        throw e
      })
    }
    return this.client
  },

  async join(opts) {
    if (this.session && this.session.code === opts.code) {
      Object.assign(this.session.meta, {
        title: opts.title || this.session.meta.title,
        space: opts.space || this.session.meta.space,
        chatHref: opts.chatHref || this.session.meta.chatHref,
      })
      remember(this.session)
      this.renderDock()
      this.notify()
      return this.session
    }

    if (this.session) this.disconnect()

    const session = {
      code: opts.code,
      meta: {
        title: opts.title || "Meeting",
        space: opts.space || "",
        chatHref: opts.chatHref || "",
      },
      url: opts.url,
      token: opts.token,
      allowScreen: opts.allowScreen !== false && opts.allowScreen !== "false",
      allowVideo: opts.allowVideo === true || opts.allowVideo === "true",
      turnUrl: opts.turnUrl || "",
      turnUsername: opts.turnUsername || "",
      turnCredential: opts.turnCredential || "",
      room: null,
      status: "Connecting…",
      muted: false,
      sharing: false,
      camOn: false,
      connected: false,
      speaking: new Set(),
      speakingKey: "",
      listeners: new Set(),
      hook: null,
      tilesEl: null,
      videoTracks: new Map(),
      dockEl: null,
      mediaEl: null,
    }

    this.session = session
    remember(session)
    this.ensureDock(session)
    this.notify()

    if (!opts.token || !opts.url) {
      clearCall()
      session.status = "Audio is not connected."
      this.notify()
      return session
    }

    let mod
    try {
      mod = await this.loadClient()
    } catch (_e) {
      session.status = "Could not load the audio client. Check your connection and reload."
      this.notify()
      return session
    }

    if (this.session !== session) return session

    const {Room, RoomEvent, Track} = mod
    const roomOpts = {adaptiveStream: true, dynacast: true}

    if (session.turnUrl) {
      roomOpts.rtcConfig = {
        iceServers: [{
          urls: session.turnUrl,
          username: session.turnUsername || undefined,
          credential: session.turnCredential || undefined,
        }],
      }
    }

    const room = new Room(roomOpts)
    session.room = room

    room.on(RoomEvent.TrackSubscribed, (track, _pub, participant) => {
      if (this.session !== session) return

      if (track.kind === Track.Kind.Audio) {
        const audio = track.attach()
        audio.autoplay = true
        audio.style.display = "none"
        session.mediaEl.appendChild(audio)
      } else {
        const name = participant?.name || participant?.identity || "Guest"
        session.videoTracks.set(track, name)
        this.renderTiles(session)
      }
    })

    room.on(RoomEvent.TrackUnsubscribed, (track) => {
      if (track.kind !== Track.Kind.Audio) session.videoTracks.delete(track)
      try { track.detach().forEach((el) => el.remove()) } catch (_e) {}
      if (this.session === session) this.renderTiles(session)
    })

    room.on(RoomEvent.LocalTrackPublished, (pub) => {
      if (pub.track && pub.track.kind === Track.Kind.Video) {
        session.videoTracks.set(pub.track, "You")
        this.renderTiles(session)
      }
    })

    room.on(RoomEvent.LocalTrackUnpublished, (pub) => {
      if (pub.track) session.videoTracks.delete(pub.track)
      this.renderTiles(session)
    })

    if (RoomEvent.ActiveSpeakersChanged) {
      room.on(RoomEvent.ActiveSpeakersChanged, (speakers) => {
        if (this.session !== session) return
        const ids = (speakers || []).map((p) => p && p.identity).filter(Boolean)
        this.setSpeaking(session, ids)
      })
    }

    room.on(RoomEvent.Disconnected, () => {
      // Do not clear the saved call while the page is closing; the next
      // page reads it and reconnects.
      if (unloading) return

      if (this.session === session) {
        this.setSpeaking(session, [])
        session.connected = false
        session.status = "You left the room."
        this.notify()
        this.removeDock(session)
        this.session = null
        clearCall()
      }
    })

    try {
      await room.connect(session.url, session.token)

      if (this.session !== session) {
        try { room.disconnect() } catch (_e) {}
        return session
      }

      await room.localParticipant.setMicrophoneEnabled(true)
      session.connected = true
      session.muted = !room.localParticipant.isMicrophoneEnabled
      session.status = "Connected. Your microphone is on."
      this.notify()
      this.pushState(session)
    } catch (e) {
      session.status = "Could not join audio: " + (e?.message || e)
      this.notify()

      if (opts.savedAt) {
        // A saved call that cannot reconnect is stale.
        clearCall()
        this.disconnect()
      }
    }

    return session
  },

  restore() {
    if (this.session) return
    const saved = loadCall()
    if (saved) this.join(saved)
  },

  pushSpeaking(session) {
    const hook = session && session.hook
    if (!hook) return
    try {
      hook.pushEvent("speaking", {ids: [...session.speaking]})
    } catch (_e) {}
  },

  setSpeaking(session, ids) {
    if (!session) return
    const sorted = [...new Set(ids)].sort()
    const key = sorted.join(",")
    if (session.speakingKey === key) return
    session.speakingKey = key
    session.speaking = new Set(sorted)
    this.pushSpeaking(session)
  },

  state(session) {
    return {
      status: session.status,
      muted: session.muted,
      sharing: session.sharing,
      camOn: session.camOn,
      connected: session.connected,
    }
  },

  notify() {
    const session = this.session
    if (!session) return
    session.listeners.forEach((fn) => {
      try { fn(this.state(session)) } catch (_e) {}
    })
    this.renderDock()
  },

  pushState(session) {
    const s = session || this.session
    if (!s || !s.hook) return
    try {
      s.hook.pushEvent("media-state", {muted: s.muted, screensharing: s.sharing})
    } catch (_e) {}
  },

  addListener(fn) {
    if (this.session && fn) this.session.listeners.add(fn)
  },

  removeListener(fn) {
    if (this.session && fn) this.session.listeners.delete(fn)
  },

  bindHook(hook) {
    const session = this.session
    if (!session) return
    session.hook = hook
    session.tilesEl = hook.tilesEl
    this.renderTiles(session)
    this.pushSpeaking(session)
    if (hook.listener) this.notify()
  },

  detachHook(hook) {
    const session = this.session
    if (session && session.hook === hook) {
      session.hook = null
      session.tilesEl = null
      session.videoTracks.forEach((_, track) => {
        try { track.detach().forEach((el) => el.remove()) } catch (_e) {}
      })
    }
  },

  renderTiles(session) {
    const s = session || this.session
    if (!s || !s.tilesEl) return

    s.videoTracks.forEach((_, track) => {
      try { track.detach().forEach((el) => el.remove()) } catch (_e) {}
    })

    s.tilesEl.textContent = ""

    s.videoTracks.forEach((name, track) => {
      const wrap = document.createElement("div")
      wrap.className = "lk-tile" + (name === "You" ? " lk-local" : "")
      const el = track.attach()
      wrap.appendChild(el)
      const label = document.createElement("span")
      label.className = "lk-label"
      label.textContent = name
      wrap.appendChild(label)
      s.tilesEl.appendChild(wrap)
    })
  },

  async toggleMic() {
    const s = this.session
    const lp = s && s.room && s.room.localParticipant
    if (!lp) return

    try {
      const on = !lp.isMicrophoneEnabled
      await lp.setMicrophoneEnabled(on)
      s.muted = !on
      s.status = on ? "Your microphone is on." : "Your microphone is muted."
      this.notify()
      this.pushState(s)
    } catch (_e) {
      s.status = "Could not use the microphone."
      this.notify()
    }
  },

  async muteSelf(code) {
    const s = this.session
    if (!s || (code && s.code !== code)) return
    const lp = s.room && s.room.localParticipant
    if (!lp) return

    try {
      if (lp.isMicrophoneEnabled) {
        await lp.setMicrophoneEnabled(false)
        s.muted = true
        s.status = "A host muted your microphone."
        this.notify()
        this.pushState(s)
      }
    } catch (_e) {}
  },

  async unmuteSelf(code) {
    const s = this.session
    if (!s || (code && s.code !== code)) return
    const lp = s.room && s.room.localParticipant
    if (!lp) return

    try {
      if (!lp.isMicrophoneEnabled) {
        await lp.setMicrophoneEnabled(true)
        s.muted = false
        s.status = "A host turned your microphone on."
        this.notify()
        this.pushState(s)
      }
    } catch (_e) {}
  },

  removed(code) {
    const s = this.session
    if (!s || (code && s.code !== code)) return
    this.disconnect()
  },

  async muteAll() {
    const s = this.session
    const lp = s && s.room && s.room.localParticipant
    if (!lp) return

    try {
      if (lp.isMicrophoneEnabled) {
        await lp.setMicrophoneEnabled(false)
        s.muted = true
        s.status = "A host asked everyone to mute."
        this.notify()
        this.pushState(s)
      }
    } catch (_e) {}
  },

  async toggleScreen() {
    const s = this.session
    const lp = s && s.room && s.room.localParticipant
    if (!lp || !s.allowScreen) return

    try {
      const on = !lp.isScreenShareEnabled
      await lp.setScreenShareEnabled(on)
      s.sharing = on
      this.notify()
      this.pushState(s)
    } catch (_e) {
      s.status = "Screen share was cancelled."
      this.notify()
    }
  },

  async toggleCam() {
    const s = this.session
    const lp = s && s.room && s.room.localParticipant
    if (!lp || !s.allowVideo) return

    try {
      const on = !lp.isCameraEnabled
      await lp.setCameraEnabled(on)
      s.camOn = on
      this.notify()
      this.pushState(s)
    } catch (_e) {
      s.status = "Could not use the camera."
      this.notify()
    }
  },

  leave() {
    const s = this.session
    if (!s) return
    const code = s.code
    this.disconnect()

    fetch(`/m/${encodeURIComponent(code)}/leave`, {
      method: "POST",
      headers: {"x-csrf-token": csrfToken()},
      keepalive: true,
    }).catch(() => {})
  },

  disconnect() {
    const s = this.session
    if (!s) return
    this.setSpeaking(s, [])
    this.session = null
    clearCall()
    s.connected = false
    s.status = "You left audio."

    s.listeners.forEach((fn) => {
      try { fn(this.state(s)) } catch (_e) {}
    })

    try { if (s.room) s.room.disconnect() } catch (_e) {}
    if (s.mediaEl) s.mediaEl.innerHTML = ""
    if (s.dockEl) s.dockEl.remove()
    s.videoTracks.clear()
  },

  ensureDock(session) {
    if (!session.mediaEl) {
      let media = document.getElementById("call-media")
      if (!media) {
        media = document.createElement("div")
        media.id = "call-media"
        media.style.display = "none"
        document.body.appendChild(media)
      }
      session.mediaEl = media
    }

    let dock = document.getElementById("call-dock")
    if (!dock) {
      dock = document.createElement("div")
      dock.id = "call-dock"
      dock.className = "call-dock"
      dock.setAttribute("role", "status")
      document.body.appendChild(dock)
    }
    session.dockEl = dock
    this.renderDock()
  },

  removeDock(session) {
    if (session.mediaEl) session.mediaEl.remove()
    if (session.dockEl) session.dockEl.remove()
  },

  createAction(tag, label, icon, onclick, href) {
    const el = document.createElement(tag)
    el.className = "btn-icon call-action"
    el.setAttribute("aria-label", label)
    el.setAttribute("data-tip", label)
    el.innerHTML =
      '<svg class="icon-16" viewBox="0 0 24 24" aria-hidden="true">' + icon + "</svg>"
    if (href) {
      el.href = href
      el.addEventListener("click", (ev) => { ev.preventDefault(); navigateTo(href) })
    }
    if (onclick) el.addEventListener("click", onclick)
    return el
  },

  renderDock() {
    const s = this.session
    if (!s || !s.dockEl) return

    const onMeetingPage = location.pathname === "/m/" + s.code
    s.dockEl.hidden = onMeetingPage
    if (onMeetingPage) return

    // On a Space page the dock sits at the top of the right sidebar so it
    // pushes the cards below it down instead of covering the page.
    const slot = document.getElementById("call-dock-slot")
    const dock = s.dockEl
    if (slot) {
      if (dock.parentNode !== slot) slot.appendChild(dock)
      dock.className = "call-dock call-dock-rail"
    } else {
      if (dock.parentNode !== document.body) document.body.appendChild(dock)
      dock.className = "call-dock"
    }

    dock.textContent = ""

    const stateEl = document.createElement("span")
    stateEl.className = "call-state"
    const dot = document.createElement("span")
    dot.className = "call-dot"
    const title = document.createElement("span")
    title.className = "call-title"
    title.textContent = s.connected ? s.meta.title : s.status
    title.title = s.meta.title + (s.meta.space ? " · " + s.meta.space : "")
    stateEl.append(dot, title)

    const icons = {
      chat: '<path d="M5 16.5 3.5 20l4-1.4A8.5 8.5 0 1 0 5 16.5Z" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>',
      video: '<rect x="3.5" y="6.5" width="12" height="11" rx="2" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="m15.5 10.5 5-3v9l-5-3" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>',
      mic: '<rect x="9" y="3.5" width="6" height="10" rx="3" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M5.5 11.5a6.5 6.5 0 0 0 13 0M12 18v3M8.5 21h7" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>',
      micOff: '<path d="M9 9v1.5a3 3 0 0 0 4.5 2.6M15 10V6.5a3 3 0 0 0-5.6-1.4M5.5 11.5A6.5 6.5 0 0 0 17 16M12 18v3M8.5 21h7M4 4l16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>',
      leave: '<path d="M6.6 3.5 9 3a1 1 0 0 1 1 .8l.9 4a1 1 0 0 1-.5 1.1l-2 1a11 11 0 0 0 5.7 5.7l1-2a1 1 0 0 1 1.1-.5l4 .9a1 1 0 0 1 .8 1l-.5 2.4a2 2 0 0 1-2 1.6A15.5 15.5 0 0 1 5 5.5a2 2 0 0 1 1.6-2Z" fill="currentColor"/>',
    }

    const actions = document.createElement("span")
    actions.className = "call-actions"

    if (s.meta.chatHref) {
      actions.appendChild(this.createAction("a", "Space chat", icons.chat, null, s.meta.chatHref))
    }

    actions.appendChild(
      this.createAction("a", "Open meeting", icons.video, null, "/m/" + encodeURIComponent(s.code))
    )

    actions.appendChild(
      this.createAction(
        "button",
        s.muted ? "Unmute" : "Mute",
        s.muted ? icons.micOff : icons.mic,
        () => this.toggleMic()
      )
    )
    if (actions.lastChild) actions.lastChild.type = "button"

    const leave = this.createAction("button", "Leave call", icons.leave, () => this.leave())
    leave.type = "button"
    leave.classList.add("call-leave")
    actions.appendChild(leave)

    dock.append(stateEl, actions)
  },
}

export const LiveKitMeeting = {
  mounted() {
    this.handleEvent("meeting:mute_all", () => CallManager.muteAll())
    this.handleEvent("meeting:force_end", () => {
      if (CallManager.session && CallManager.session.code === this.el.dataset.code) {
        CallManager.disconnect()
      }
    })

    this.onClick = (ev) => {
      if (!this.el.isConnected) return
      if (ev.target.closest("[data-lk-mic]")) {
        ev.preventDefault()
        CallManager.toggleMic()
      } else if (ev.target.closest("[data-lk-screen]")) {
        ev.preventDefault()
        CallManager.toggleScreen()
      } else if (ev.target.closest("[data-lk-cam]")) {
        ev.preventDefault()
        CallManager.toggleCam()
      } else if (ev.target.closest("[data-lk-leave]")) {
        ev.preventDefault()
        CallManager.leave()
        try { this.pushEvent("leave-call", {}) } catch (_e) {}
      }
    }

    // The call controls sit in the page header, outside this hook element.
    document.addEventListener("click", this.onClick)
    this.bind()
  },

  updated() {
    const code = this.el.dataset.code
    if (CallManager.session && CallManager.session.code === code) {
      if (this.el.dataset.title) CallManager.session.meta.title = this.el.dataset.title
      CallManager.renderDock()
      return
    }
    // A different meeting or a fresh token on the same element: join again.
    if (this.el.dataset.token) this.bind()
  },

  destroyed() {
    if (this.onClick) document.removeEventListener("click", this.onClick)
    CallManager.removeListener(this.listener)
    CallManager.detachHook(this)
    setTimeout(() => CallManager.renderDock(), 50)
  },

  bind() {
    const el = this.el
    this.statusEl = el.querySelector("#lk-status")
    this.tilesEl = el.querySelector("#lk-tiles")
    this.listener = (state) => this.paint(state)

    CallManager.join({
      code: el.dataset.code,
      title: el.dataset.title,
      space: el.dataset.space,
      chatHref: el.dataset.chatHref,
      url: el.dataset.url,
      token: el.dataset.token,
      allowScreen: el.dataset.allowScreenshare,
      allowVideo: el.dataset.allowVideo,
      turnUrl: el.dataset.turnUrl,
      turnUsername: el.dataset.turnUsername,
      turnCredential: el.dataset.turnCredential,
    })

    CallManager.addListener(this.listener)
    CallManager.bindHook(this)
  },

  root() {
    return this.el.closest(".page-mid") || this.el
  },

  paint(state) {
    if (this.statusEl) this.statusEl.textContent = state.status

    const root = this.root()
    const setAct = (selector, label) => {
      const btn = root.querySelector(selector)
      if (!btn) return
      btn.setAttribute("data-tip", label)
      btn.setAttribute("aria-label", label)
      return btn
    }

    const mic = setAct("[data-lk-mic]", state.muted ? "Unmute" : "Mute")
    if (mic) mic.classList.toggle("muted", state.muted)
    const screen = setAct("[data-lk-screen]", state.sharing ? "Stop sharing" : "Share screen")
    if (screen) screen.classList.toggle("on", state.sharing)
    const cam = setAct("[data-lk-cam]", state.camOn ? "Camera off" : "Camera on")
    if (cam) cam.classList.toggle("on", state.camOn)
  },
}

export const MeetingRinger = {
  mounted() {
    this.audio = null
    this.timer = null
    this.stopTimer = null
    this.banner = null
    this.code = null

    this.handleEvent("meeting:incoming", (data) => this.ring(data))
    this.handleEvent("meeting:cancel_ring", () => this.stop())
    this.handleEvent("meeting:mute_self", (data) => {
      CallManager.muteSelf(data && data.code)
    })
    this.handleEvent("meeting:unmute_self", (data) => {
      CallManager.unmuteSelf(data && data.code)
    })
    this.handleEvent("meeting:removed", (data) => {
      CallManager.removed(data && data.code)
    })
    this.handleEvent("meeting:force_end", (data) => {
      const s = CallManager.session
      if (s && (!data || !data.code || data.code === s.code)) CallManager.disconnect()
    })

    this.onNav = () => {
      if (!this.code) return
      if (location.pathname === "/m/" + this.code) this.stop()
      if (CallManager.session && CallManager.session.code === this.code) this.stop()
    }
    window.addEventListener("phx:page-loading-stop", this.onNav)
  },

  ring(data) {
    if (!data || data.code == null) return
    if (CallManager.session && CallManager.session.code === data.code) return
    if (location.pathname === "/m/" + data.code) return

    this.stop()
    this.code = data.code
    this.showBanner(data)
    this.startTone()
    this.stopTimer = setTimeout(() => this.stop(), 30000)
  },

  showBanner(data) {
    const el = document.createElement("div")
    el.className = "ring-banner"
    el.setAttribute("role", "alert")

    const head = document.createElement("div")
    head.className = "ring-head"
    const pulse = document.createElement("span")
    pulse.className = "ring-pulse"
    const title = document.createElement("span")
    title.textContent = "Incoming meeting"
    head.append(pulse, title)

    const sub = document.createElement("div")
    sub.className = "ring-sub"
    sub.textContent =
      (data.actor || "A member") +
      " started “" + (data.title || "a meeting") + "”" +
      (data.space ? " in " + data.space : "") + "."

    const actions = document.createElement("div")
    actions.className = "ring-actions"

    const dismiss = document.createElement("button")
    dismiss.type = "button"
    dismiss.className = "btn btn-ghost"
    dismiss.textContent = "Dismiss"
    dismiss.addEventListener("click", () => this.stop())

    const join = document.createElement("a")
    join.className = "btn btn-primary"
    join.href = "/m/" + encodeURIComponent(data.code)
    join.textContent = "Join"
    join.addEventListener("click", (ev) => { ev.preventDefault(); this.stop(); navigateTo("/m/" + encodeURIComponent(data.code)) })

    actions.append(dismiss, join)
    el.append(head, sub, actions)
    document.body.appendChild(el)
    this.banner = el
  },

  startTone() {
    try {
      const Ctx = window.AudioContext || window.webkitAudioContext
      if (!Ctx) return

      const ctx = new Ctx()
      this.audio = ctx
      if (ctx.state === "suspended") ctx.resume().catch(() => {})

      const burst = (start) => {
        [0, 0.42].forEach((offset) => {
          const t0 = start + offset
          const gain = ctx.createGain()
          gain.gain.setValueAtTime(0.0001, t0)
          gain.gain.exponentialRampToValueAtTime(0.18, t0 + 0.03)
          gain.gain.exponentialRampToValueAtTime(0.0001, t0 + 0.32)
          gain.connect(ctx.destination)

          const osc = ctx.createOscillator()
          osc.type = "sine"
          osc.frequency.value = 660
          osc.connect(gain)
          osc.start(t0)
          osc.stop(t0 + 0.36)

          const osc2 = ctx.createOscillator()
          osc2.type = "sine"
          osc2.frequency.value = 880
          osc2.connect(gain)
          osc2.start(t0)
          osc2.stop(t0 + 0.36)
        })
      }

      const ringOnce = () => {
        if (!this.audio) return
        burst(ctx.currentTime + 0.05)
      }

      ringOnce()
      this.timer = setInterval(ringOnce, 3200)
    } catch (_e) {}
  },

  stopTone() {
    if (this.timer) {
      clearInterval(this.timer)
      this.timer = null
    }
    if (this.audio) {
      try { this.audio.close() } catch (_e) {}
      this.audio = null
    }
    if (this.stopTimer) {
      clearTimeout(this.stopTimer)
      this.stopTimer = null
    }
  },

  stop() {
    this.stopTone()
    if (this.banner) {
      this.banner.remove()
      this.banner = null
    }
    this.code = null
  },

  destroyed() {
    window.removeEventListener("phx:page-loading-stop", this.onNav)
    this.stop()
  },
}

if (typeof window !== "undefined") {
  window.addEventListener("phx:page-loading-stop", () => {
    if (CallManager.session) CallManager.renderDock()
  })
  // Rejoin a call that was running before a full page reload or a
  // cross-live_session navigation.
  setTimeout(() => CallManager.restore(), 0)
}
