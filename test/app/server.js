// A tiny service for the action's own tests, with a page for the browser journey
// tests. BROKEN=1 renames an item in the list, a change a replay of the
// recording, and the journey, must catch.
const http = require('node:http');
const port = Number(process.env.PORT || 8080);
const broken = process.env.BROKEN === '1';
const items = [
  { id: 1, name: 'lamp', price: 30 },
  { id: 2, name: 'notebook', price: 4 },
];
http
  .createServer((req, res) => {
    const url = new URL(req.url, 'http://x');
    const send = (status, body) => {
      res.writeHead(status, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(body));
    };
    if (url.pathname === '/health') return send(200, { ok: true });
    if (url.pathname === '/') {
      // the page the browser journey tests open; it lists the items from /items
      res.writeHead(200, { 'Content-Type': 'text/html' });
      return res.end(`<!doctype html><title>Shop</title><h1>Shop</h1><ul id="items"></ul>
<script>fetch('/items').then((r) => r.json()).then((items) => {
  document.getElementById('items').innerHTML = items.map((i) => '<li>' + i.name + '</li>').join('');
});</script>`);
    }
    if (url.pathname === '/items') return send(200, broken ? items.map((i) => (i.id === 1 ? { ...i, name: 'desk lamp' } : i)) : items);
    const m = url.pathname.match(/^\/items\/(\d+)$/);
    if (m) {
      const item = items.find((i) => i.id === Number(m[1]));
      if (!item) return send(404, { error: 'no such item' });
      return send(200, item);
    }
    send(404, { error: 'not found' });
  })
  .listen(port, () => console.log('listening on', port));
