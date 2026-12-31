// LiveKit meeting hook: audio by default, native screen share, optional camera.
// The LiveKit client is loaded from a CDN at runtime so the bundle stays small.
const LIVEKIT_CDN = "https://cdn.jsdelivr.net/npm/livekit-client@2/+esm"

export const LiveKitMeeting = {
  async mounted() {
    const url = this.el.dataset.url
    const token = this.el.dataset.token
    const allowScreen = this.el.dataset.allowScreenshare !== "false"
    const allowVideo = this.el.dataset.allowVideo === "true"

    this.statusEl = this.el.querySelector("#lk-status")
    this.tilesEl = this.el.querySelector("#lk-tiles")
    this.status = (text) => { if (this.statusEl) this.statusEl.textContent = text }

    if (!token || !url) {
      this.status("Audio is not connected.")
      return
    }

    this.status("Connecting…")

    let mod
    try {
      mod = await import(/* webpackIgnore: true */ LIVEKIT_CDN)
    } catch (_e) {
      this.status("Could not load the audio client. Check your connection and reload.")
      return
    }

    const {Room, RoomEvent, Track} = mod
    const turnUrl = this.el.dataset.turnUrl
    const roomOpts = {adaptiveStream: true, dynacast: true}

    if (turnUrl) {
      roomOpts.rtcConfig = {
        iceServers: [{
          urls: turnUrl,
          username: this.el.dataset.turnUsername || undefined,
          credential: this.el.dataset.turnCredential || undefined
        }]
      }
    }

    const room = new Room(roomOpts)
    this.room = room

    this.handleEvent("meeting:mute_all", async () => {
      try {
        if (room.localParticipant.isMicrophoneEnabled) {
          await room.localParticipant.setMicrophoneEnabled(false)
          const btn = this.el.querySelector("[data-lk-mic]")
          const span = btn && btn.querySelector("span")
          if (span) span.textContent = "Unmute"
          this.pushState()
          this.status("A host asked everyone to mute.")
        }
      } catch (_e) {}
    })

    const label = (wrap, text) => {
      const el = document.createElement("span")
      el.className = "lk-label"
      el.textContent = text
      wrap.appendChild(el)
    }

    const tileFor = (track, text) => {
      const wrap = document.createElement("div")
      wrap.className = "lk-tile"
      const el = track.attach()
      wrap.appendChild(el)
      label(wrap, text)
      if (this.tilesEl) this.tilesEl.appendChild(wrap)
      track.on("ended", () => wrap.remove())
      return wrap
    }

    room.on(RoomEvent.TrackSubscribed, (track, _pub, participant) => {
      const name = participant?.name || participant?.identity || "Guest"
      if (track.kind === Track.Kind.Audio) {
        const el = track.attach()
        el.autoplay = true
        el.style.display = "none"
        this.el.appendChild(el)
      } else {
        tileFor(track, name)
      }
    })

    room.on(RoomEvent.TrackUnsubscribed, (track) => {
      track.detach().forEach((el) => el.remove())
    })

    room.on(RoomEvent.LocalTrackPublished, (pub) => {
      if (pub.track && pub.track.kind === Track.Kind.Video) {
        const wrap = tileFor(pub.track, "You")
        wrap.classList.add("lk-local")
      }
    })

    room.on(RoomEvent.Disconnected, () => {
      this.status("You left the room.")
    })

    try {
      await room.connect(url, token)
      await room.localParticipant.setMicrophoneEnabled(true)
      this.status("Connected. Your microphone is on.")
      this.pushState()
    } catch (e) {
      this.status("Could not join audio: " + (e?.message || e))
    }

    const setLabel = (btn, text) => {
      const span = btn.querySelector("span")
      if (span) span.textContent = text
      else btn.textContent = text
    }

    this.el.addEventListener("click", async (ev) => {
      const mic = ev.target.closest("[data-lk-mic]")
      const screen = ev.target.closest("[data-lk-screen]")
      const cam = ev.target.closest("[data-lk-cam]")
      const leave = ev.target.closest("[data-lk-leave]")

      if (mic) {
        try {
          const on = !room.localParticipant.isMicrophoneEnabled
          await room.localParticipant.setMicrophoneEnabled(on)
          setLabel(mic, on ? "Mute" : "Unmute")
          this.pushState()
        } catch (_e) {
          this.status("Could not use the microphone.")
        }
      }

      if (screen) {
        if (!allowScreen) return
        try {
          const on = !room.localParticipant.isScreenShareEnabled
          await room.localParticipant.setScreenShareEnabled(on)
          setLabel(screen, on ? "Stop sharing" : "Share screen")
          this.pushState()
        } catch (_e) {
          this.status("Screen share was cancelled.")
        }
      }

      if (cam) {
        if (!allowVideo) return
        try {
          const on = !room.localParticipant.isCameraEnabled
          await room.localParticipant.setCameraEnabled(on)
          setLabel(cam, on ? "Camera off" : "Camera on")
          this.pushState()
        } catch (_e) {
          this.status("Could not use the camera.")
        }
      }

      if (leave) {
        try { room.disconnect() } catch (_e) {}
        this.status("You left audio.")
        this.pushState()
      }
    })
  },

  pushState() {
    const lp = this.room && this.room.localParticipant
    if (!lp) return

    this.pushEvent("media-state", {
      muted: !lp.isMicrophoneEnabled,
      screensharing: !!lp.isScreenShareEnabled
    })
  },

  destroyed() {
    try { if (this.room) this.room.disconnect() } catch (_e) {}
  }
}
