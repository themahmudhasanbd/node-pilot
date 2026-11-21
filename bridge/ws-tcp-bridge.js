#!/usr/bin/env node
/**
 * Node Pailot — WebSocket ⇄ TCP bridge for the web build.
 *
 * Browsers cannot open raw TCP sockets, so the web app tunnels raw SSH (and
 * VNC) bytes over a WebSocket to this bridge, which relays them to a real
 * TCP endpoint.
 *
 * PROTOCOL (per WebSocket connection):
 *   1. Client sends ONE text frame: {"token":"…","host":"…","port":22}
 *   2. Bridge validates the token, allow-list of ports, resolves + opens the
 *      TCP connection:
 *        - success → replies text {"ok":true}, then pipes binary ⇄ binary
 *        - failure → replies text {"ok":false,"error":"…"}, closes socket
 *
 * HARDENING:
 *   - Shared secret required (NP_WS_TOKEN from .env) — this is NOT an open
 *     relay. Without it the socket is closed immediately.
 *   - Target ports restricted to 22 (SSH) and 5900–5999 (VNC).
 *   - Only one setup frame is accepted; further text frames are ignored.
 *   - TCP connect timeout, idle timeout, and hard per-connection byte caps.
 */
const fs = require('fs');
const path = require('path');
const http = require('http');
const net = require('net');
const { WebSocketServer } = require('ws');

// ── Config ──────────────────────────────────────────────────────────────────
const envPath = path.join(__dirname, '.env');
const env = Object.fromEntries(
  fs.existsSync(envPath)
    ? fs.readFileSync(envPath, 'utf8').split('\n')
        .filter((l) => l.includes('=') && !l.trim().startsWith('#'))
        .map((l) => {
          const i = l.indexOf('=');
          return [l.slice(0, i).trim(), l.slice(i + 1).trim()];
        })
    : []
);

const TOKEN = process.env.NP_WS_TOKEN || env.NP_WS_TOKEN || '';
if (!TOKEN) {
  console.error('FATAL: NP_WS_TOKEN missing (set it in .env)');
  process.exit(1);
}

const PORT = Number(process.env.NP_WS_PORT || env.NP_WS_PORT || 32200);
const MAX_CONN_BYTES = 512 * 1024 * 1024; // 512 MB per tunnel
const IDLE_TIMEOUT_MS = 30 * 60 * 1000; // 30 min
const CONNECT_TIMEOUT_MS = 15 * 1000;

const ALLOWED_PORTS = (process.env.NP_ALLOWED_PORTS || env.NP_ALLOWED_PORTS || '22,5900-5999')
  .split(',')
  .flatMap((part) => {
    const m = part.trim().match(/^(\d+)-(\d+)$/);
    if (m) {
      const out = [];
      for (let p = Number(m[1]); p <= Number(m[2]); p++) out.push(p);
      return out;
    }
    const n = Number(part);
    return Number.isInteger(n) && n > 0 ? [n] : [];
  });
const allowedPortSet = new Set(ALLOWED_PORTS);

// ── Server ──────────────────────────────────────────────────────────────────
const server = http.createServer((req, res) => {
  // Plain HTTP is only a health endpoint; the real transport is WS.
  res.writeHead(200, { 'content-type': 'application/json' });
  res.end(JSON.stringify({ ok: true, service: 'nodepailot-ws-tcp-bridge' }));
});

const wss = new WebSocketServer({ server, maxPayload: 1024 * 1024 });

wss.on('connection', (ws, req) => {
  let tcp = null;
  let configured = false;
  let bytesRelayed = 0;

  const kill = (reason) => {
    try { ws.close(1000, reason); } catch (_) { /* already closing */ }
    if (tcp) { try { tcp.destroy(); } catch (_) {} }
  };

  const idleTimer = setTimeout(() => kill('idle-timeout'), IDLE_TIMEOUT_MS);

  const clearIdle = () => {
    clearTimeout(idleTimer);
    idleTimer.unref?.();
  };

  ws.on('close', () => {
    clearTimeout(idleTimer);
    if (tcp) { try { tcp.destroy(); } catch (_) {} }
  });

  ws.on('error', () => {
    clearTimeout(idleTimer);
    if (tcp) { try { tcp.destroy(); } catch (_) {} }
  });

  ws.on('message', (data, isBinary) => {
    // 1) Exactly one setup frame (JSON text), then binary-only relay.
    if (!configured) {
      configured = true;
      let setup = null;
      try { setup = JSON.parse(data.toString('utf8')); } catch (_) { setup = null; }
      if (!setup || typeof setup !== 'object') return fail('bad-setup');

      if (typeof setup.token !== 'string' || setup.token !== TOKEN) return fail('unauthorized');
      if (typeof setup.host !== 'string' || !/^[A-Za-z0-9._-]+$/.test(setup.host)) return fail('bad-host');
      const port = Number(setup.port);
      if (!Number.isInteger(port) || !allowedPortSet.has(port)) return fail('port-not-allowed');

      tcp = net.connect({ host: setup.host, port, timeout: CONNECT_TIMEOUT_MS });
      tcp.once('connect', () => {
        ws.send(JSON.stringify({ ok: true }));
        tcp.setTimeout(IDLE_TIMEOUT_MS);
        tcp.on('data', (chunk) => {
          bytesRelayed += chunk.length;
          if (bytesRelayed > MAX_CONN_BYTES) return kill('byte-cap');
          if (ws.readyState === 1) ws.send(chunk, { binary: true });
        });
        tcp.on('error', () => kill('tcp-error'));
        tcp.on('close', () => kill('tcp-closed'));
        tcp.on('timeout', () => kill('tcp-idle'));
      });
      tcp.once('timeout', () => fail('connect-timeout'));
      tcp.once('error', (err) => fail(`connect-failed:${err.code || 'unknown'}`));
      return;
    }

    if (isBinary && tcp && tcp.writable) {
      tcp.write(data);
    }
    // Extra text frames after setup: ignored (prevents protocol abuse).

    function fail(msg) {
      try { ws.send(JSON.stringify({ ok: false, error: msg })); } catch (_) {}
      setTimeout(() => kill(msg), 50);
    }
  });
});

server.listen(PORT, '127.0.0.1', () => {
  console.log(`nodepailot-ws-tcp-bridge listening on 127.0.0.1:${PORT}`);
  console.log(`allowed ports: ${[...allowedPortSet].join(', ')}`);
});
