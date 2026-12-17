// Keep all job data, cookies and API responses out of Cache Storage.
self.addEventListener('fetch', event => {
  if (event.request.mode !== 'navigate') return
  event.respondWith(fetch(event.request).catch(() => new Response(
    '<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">' +
    '<title>SWE Factory</title><body style="font:1rem system-ui;color:#172746;padding:8%">' +
    '<h2>SWE Factory is offline</h2><p>Check the host Mac and your private connection.</p>' +
    '<a href="/">Reconnect</a></body>',
    { headers: { 'Content-Type': 'text/html', 'Cache-Control': 'no-store' } }
  )))
})
