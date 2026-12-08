// ooll.space service worker: cache static assets, network-first for pages,
// offline fallback page. LiveView sockets and uploads are never intercepted.
const VERSION = "ooll-v1"
const STATIC = ["/offline.html", "/icons/icon-192.png", "/icons/icon.svg", "/manifest.webmanifest"]

self.addEventListener("install", e => {
  e.waitUntil(caches.open(VERSION).then(c => c.addAll(STATIC)).then(() => self.skipWaiting()))
})

self.addEventListener("activate", e => {
  e.waitUntil(
    caches.keys().then(keys => Promise.all(keys.filter(k => k !== VERSION).map(k => caches.delete(k))))
      .then(() => self.clients.claim())
  )
})

self.addEventListener("fetch", e => {
  const req = e.request
  if (req.method !== "GET") return
  const url = new URL(req.url)
  if (url.origin !== location.origin) return
  if (url.pathname.startsWith("/live") || url.pathname.startsWith("/auth") || url.pathname.startsWith("/dev")) return

  // Fingerprinted assets and fonts: cache first.
  if (url.pathname.startsWith("/assets/") || url.pathname.startsWith("/fonts/") || url.pathname.startsWith("/icons/")) {
    e.respondWith(
      caches.match(req).then(hit => hit || fetch(req).then(res => {
        if (res.ok) { const copy = res.clone(); caches.open(VERSION).then(c => c.put(req, copy)) }
        return res
      }))
    )
    return
  }

  // Pages: network first, offline page when there's no connection.
  if (req.mode === "navigate") {
    e.respondWith(fetch(req).catch(() => caches.match("/offline.html")))
  }
})
