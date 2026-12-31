// ooll.space client: LiveView + small hooks. Kept dependency-free and light.
import "phoenix_html"
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/ooll"
import topbar from "../vendor/topbar"
import {LiveKitMeeting, MeetingRinger} from "./hooks/livekit_meeting"

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")

const Hooks = {}
Hooks.LiveKitMeeting = LiveKitMeeting
Hooks.MeetingRinger = MeetingRinger

// ---------- Reactions: live counters + own state ----------
function paintCounts({key, likes, dislikes, comments, state}) {
  document.querySelectorAll(`[data-react="${key}"]`).forEach(el => {
    if (likes !== undefined) el.querySelector(".rc.l").textContent = likes
    if (dislikes !== undefined) el.querySelector(".rc.d").textContent = dislikes
    if (state !== undefined) {
      const up = el.querySelector(".rb.up"), down = el.querySelector(".rb.down")
      const lc = el.querySelector(".rc.l"), dc = el.querySelector(".rc.d")
      up.classList.toggle("on", state === 1); up.setAttribute("aria-pressed", state === 1)
      down.classList.toggle("on", state === -1); down.setAttribute("aria-pressed", state === -1)
      lc.classList.toggle("on-up", state === 1); dc.classList.toggle("on-down", state === -1)
    }
  })
  if (comments !== undefined) {
    document.querySelectorAll(`[data-comments="${key}"]`).forEach(el => el.textContent = comments)
  }
}
window.addEventListener("phx:counts", e => paintCounts(e.detail))

// ---------- Copy link ----------
async function copyText(text) {
  try { await navigator.clipboard.writeText(text); return true }
  catch (_) {
    const ta = document.createElement("textarea"); ta.value = text; document.body.appendChild(ta)
    ta.select(); let ok = document.execCommand("copy"); ta.remove(); return ok
  }
}
document.addEventListener("click", async e => {
  const btn = e.target.closest("[data-copy]")
  if (!btn) return
  e.preventDefault()
  if (await copyText(btn.dataset.copy)) {
    btn.classList.add("copied")
    const label = btn.querySelector("[data-copy-label]")
    const old = label && label.textContent
    if (label) label.textContent = "Copied"
    setTimeout(() => { btn.classList.remove("copied"); if (label) label.textContent = old }, 1600)
  }
})

// ---------- Web Share API (mobile), falls back to copy ----------
document.addEventListener("click", async e => {
  const btn = e.target.closest("[data-share]")
  if (!btn) return
  e.preventDefault()
  const url = btn.dataset.share, title = btn.dataset.title || document.title
  if (navigator.share) { try { await navigator.share({title, url}) } catch (_) {} }
  else if (await copyText(url)) { btn.classList.add("copied"); setTimeout(() => btn.classList.remove("copied"), 1600) }
})

// ---------- Collapsible sidenav ----------
function setNavCollapsed(collapsed, persist) {
  document.documentElement.classList.toggle("nav-collapsed", collapsed)
  if (persist) {
    try {
      if (collapsed) localStorage.setItem("ooll:nav-collapsed", "1")
      else localStorage.removeItem("ooll:nav-collapsed")
    } catch (_e) {}
  }
}
try { if (localStorage.getItem("ooll:nav-collapsed") === "1") setNavCollapsed(true, false) } catch (_e) {}
document.addEventListener("click", e => {
  const btn = e.target.closest("[data-nav-toggle]")
  if (!btn) return
  setNavCollapsed(!document.documentElement.classList.contains("nav-collapsed"), true)
})

// Collapse the sidebar while a meeting is live, then restore the user choice.
Hooks.AutoCollapseNav = {
  mounted() { setNavCollapsed(true, false) },
  destroyed() {
    let saved = false
    try { saved = localStorage.getItem("ooll:nav-collapsed") === "1" } catch (_e) {}
    setNavCollapsed(saved, false)
  }
}

// ---------- Theme ----------
document.addEventListener("click", e => {
  if (!e.target.closest("[data-theme-toggle]")) return
  const html = document.documentElement
  const next = html.dataset.theme === "dark" ? "light" : "dark"
  html.dataset.theme = next
  localStorage.setItem("ooll:theme", next)
  document.querySelector('meta[name="theme-color"]')?.setAttribute("content", next === "dark" ? "#0E1116" : "#FAF8F4")
})

// ---------- Lightbox ----------
let lb = null
function openLightbox(images, index) {
  closeLightbox()
  lb = document.createElement("div")
  lb.className = "lightbox"
  lb.setAttribute("role", "dialog")
  lb.setAttribute("aria-label", "Photos")
  let i = index
  const img = document.createElement("img")
  const count = document.createElement("div"); count.className = "lb-count"
  const show = () => { img.src = images[i].full; img.alt = images[i].alt || ""; count.textContent = `${i + 1} / ${images.length}` }
  const btn = (cls, label, svg, fn) => { const b = document.createElement("button"); b.className = cls; b.setAttribute("aria-label", label); b.innerHTML = svg; b.onclick = ev => { ev.stopPropagation(); fn() }; return b }
  const chev = d => `<svg viewBox="0 0 24 24" width="20" height="20"><path d="${d}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>`
  lb.append(img, count, btn("lb-close", "Close", chev("M6 6l12 12M18 6 6 18"), closeLightbox))
  if (images.length > 1) {
    lb.append(btn("lb-btn lb-prev", "Previous", chev("m15 6-6 6 6 6"), () => { i = (i - 1 + images.length) % images.length; show() }))
    lb.append(btn("lb-btn lb-next", "Next", chev("m9 6 6 6-6 6"), () => { i = (i + 1) % images.length; show() }))
  }
  lb.onclick = closeLightbox
  img.onclick = ev => ev.stopPropagation()
  let x0 = null
  lb.addEventListener("touchstart", ev => x0 = ev.touches[0].clientX, {passive: true})
  lb.addEventListener("touchend", ev => {
    if (x0 === null) return
    const dx = ev.changedTouches[0].clientX - x0
    if (Math.abs(dx) > 40) { i = (i + (dx < 0 ? 1 : -1) + images.length) % images.length; show() }
    x0 = null
  })
  lb._key = ev => {
    if (ev.key === "Escape") closeLightbox()
    if (ev.key === "ArrowRight") { i = (i + 1) % images.length; show() }
    if (ev.key === "ArrowLeft") { i = (i - 1 + images.length) % images.length; show() }
  }
  document.addEventListener("keydown", lb._key)
  show()
  document.body.appendChild(lb)
}
function closeLightbox() { if (lb) { document.removeEventListener("keydown", lb._key); lb.remove(); lb = null } }
document.addEventListener("click", e => {
  const cell = e.target.closest("[data-lb-index]")
  if (!cell) return
  const gallery = cell.closest("[data-gallery]")
  if (!gallery) return
  e.preventDefault()
  openLightbox(JSON.parse(gallery.dataset.gallery), parseInt(cell.dataset.lbIndex, 10))
})

// ---------- Carousel dots ----------
Hooks.Carousel = {
  mounted() {
    const track = this.el.querySelector(".carousel-track")
    const dots = this.el.querySelectorAll(".carousel-dots i")
    track.addEventListener("scroll", () => {
      const w = track.firstElementChild ? track.firstElementChild.getBoundingClientRect().width + 6 : 1
      const i = Math.round(track.scrollLeft / w)
      dots.forEach((d, j) => d.classList.toggle("on", i === j))
    }, {passive: true})
  }
}

// ---------- Auto-growing textarea, Enter to send ----------
Hooks.Composer = {
  mounted() {
    const ta = this.el.querySelector("textarea")
    if (!ta) return
    const grow = () => { ta.style.height = "auto"; ta.style.height = Math.min(ta.scrollHeight, 240) + "px" }
    ta.addEventListener("input", grow)
    if (this.el.dataset.enterSends !== undefined) {
      ta.addEventListener("keydown", e => {
        if (e.key === "Enter" && !e.shiftKey && !e.isComposing) {
          e.preventDefault()
          this.el.requestSubmit ? this.el.requestSubmit() : this.el.dispatchEvent(new Event("submit", {bubbles: true, cancelable: true}))
        }
      })
    }
    this.handleEvent("composer:reset", ({id}) => { if (!id || id === this.el.id) { ta.value = ""; grow() } })
    grow()
  }
}

// ---------- Chat: stick to bottom, load older at top ----------
Hooks.Chat = {
  mounted() {
    this.atBottom = true
    this.el.addEventListener("scroll", () => {
      this.atBottom = this.el.scrollHeight - this.el.scrollTop - this.el.clientHeight < 80
      if (this.el.scrollTop < 60 && this.el.dataset.more === "true" && !this.loading) {
        this.loading = true
        this.prevHeight = this.el.scrollHeight
        this.pushEvent("load-older", {}, () => {
          requestAnimationFrame(() => { this.el.scrollTop = this.el.scrollHeight - this.prevHeight; this.loading = false })
        })
      }
    }, {passive: true})
    this.toBottom()
  },
  updated() { if (this.atBottom) this.toBottom() },
  toBottom() { this.el.scrollTop = this.el.scrollHeight }
}

// ---------- Local time labels ----------
Hooks.LocalTime = {
  mounted() { this.fmt() }, updated() { this.fmt() },
  fmt() {
    const d = new Date(this.el.getAttribute("datetime"))
    if (isNaN(d)) return
    this.el.textContent = d.toLocaleTimeString([], {hour: "2-digit", minute: "2-digit"})
    this.el.title = d.toLocaleString()
  }
}

// ---------- Scroll to and highlight an anchor (#c-123) ----------
Hooks.Highlight = {
  mounted() {
    if (location.hash) {
      const el = document.getElementById(location.hash.slice(1))
      if (el) { el.scrollIntoView({block: "center"}); el.classList.add("highlight") }
    }
  }
}

// Infinite: push "load-more" when the sentinel scrolls into view.
Hooks.Infinite = {
  mounted() {
    this.io = new IntersectionObserver(es => {
      if (es.some(e => e.isIntersecting)) this.pushEvent(this.el.dataset.event || "load-more", {})
    }, {rootMargin: "400px"})
    this.io.observe(this.el)
  },
  updated() { this.io.unobserve(this.el); this.io.observe(this.el) },
  destroyed() { this.io.disconnect() }
}

// ---------- "/" focuses search ----------
document.addEventListener("keydown", e => {
  if (e.key !== "/" || e.target.closest("input, textarea, [contenteditable]")) return
  const s = document.querySelector("#global-search")
  if (s) { e.preventDefault(); s.focus() }
})
document.addEventListener("click", e => {
  const t = e.target.closest("[data-search-open]")
  if (!t) return
  const bar = document.querySelector(".topbar")
  bar.classList.add("search-open")
  document.querySelector("#global-search")?.focus()
})
document.addEventListener("focusout", e => {
  if (e.target.id === "global-search") setTimeout(() => document.querySelector(".topbar")?.classList.remove("search-open"), 200)
})

const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {...colocatedHooks, ...Hooks},
})

topbar.config({barColors: {0: "#008751", 1: "#E8A33D"}, shadowColor: "rgba(0, 0, 0, .2)", barThickness: 2})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())
window.addEventListener("phx:page-loading-stop", () => closeLightbox())

liveSocket.connect()
window.liveSocket = liveSocket

// ---------- PWA ----------
if ("serviceWorker" in navigator && location.protocol === "https:" || location.hostname === "localhost") {
  window.addEventListener("load", () => navigator.serviceWorker?.register("/sw.js").catch(() => {}))
}

if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    reloader.enableServerLogs()
    window.liveReloader = reloader
  })
}
