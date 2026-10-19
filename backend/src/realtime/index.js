const { WebSocketServer } = require('ws');
const { verifyAccessToken } = require('../utils/jwt.utils');

/**
 * The live channel: one WebSocket per signed-in app, over which the server
 * pushes what changed — today, a message arriving in a conversation — instead
 * of the app asking every few seconds.
 *
 * Push only. Everything a client *does* still goes through the REST API, so
 * validation, idempotency and the offline outbox stay in one place; anything a
 * client sends down the socket is ignored. A frame is `{ event, data }`.
 *
 * Authenticated like a REST call: `Authorization: Bearer <access token>` on the
 * upgrade request, and a token whose session was logged out is refused. The
 * socket is closed (code 4001) when the token expires, and the app reconnects
 * with a fresh one — so a socket never outlives the token it was opened with.
 */

const PATH = '/api/v1/realtime';
const HEARTBEAT_MS = 30 * 1000;
/** A phone that reconnects in a loop must not pile up sockets. */
const MAX_SOCKETS_PER_USER = 5;

/** userId → the open sockets of that user's signed-in apps. */
const sockets = new Map();
let wss = null;
let heartbeat = null;

// Required lazily: the auth service pulls in modules that load this one.
const isSessionLive = (sid) => require('../modules/auth/auth.service').isSessionLive(sid);

/** Refuse the upgrade with a plain HTTP status. */
function refuse(socket, status, reason) {
  socket.write(`HTTP/1.1 ${status} ${reason}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
  socket.destroy();
}

/** The token's claims if it is valid and its session still live; otherwise null. */
async function authenticate(req) {
  const header = req.headers.authorization;
  if (!header || !header.startsWith('Bearer ')) return null;
  let claims;
  try {
    claims = verifyAccessToken(header.slice(7));
  } catch {
    return null;
  }
  if (claims.sid && !await isSessionLive(claims.sid)) return null;
  return claims;
}

function forget(ws) {
  clearTimeout(ws.expiry);
  const set = sockets.get(ws.user.sub);
  if (!set) return;
  set.delete(ws);
  if (set.size === 0) sockets.delete(ws.user.sub);
}

function register(ws, claims) {
  ws.user = claims;
  ws.isAlive = true;

  let set = sockets.get(claims.sub);
  if (!set) sockets.set(claims.sub, set = new Set());
  if (set.size >= MAX_SOCKETS_PER_USER) {
    const oldest = set.values().next().value;
    forget(oldest);
    oldest.terminate();
  }
  set.add(ws);

  ws.expiry = setTimeout(() => ws.close(4001, 'Token expired'),
    Math.max(claims.exp * 1000 - Date.now(), 0));
  ws.on('pong', () => { ws.isAlive = true; });
  ws.on('close', () => forget(ws));
  ws.on('error', () => forget(ws));
}

/** Start accepting sockets on the API's HTTP server. */
function attach(server) {
  wss = new WebSocketServer({ noServer: true, maxPayload: 4 * 1024 });

  server.on('upgrade', (req, socket, head) => {
    socket.on('error', () => socket.destroy());
    if (new URL(req.url, 'http://localhost').pathname !== PATH) {
      refuse(socket, 404, 'Not Found');
      return;
    }
    authenticate(req)
      .then((claims) => {
        if (!claims) return refuse(socket, 401, 'Unauthorized');
        return wss.handleUpgrade(req, socket, head, (ws) => register(ws, claims));
      })
      .catch(() => refuse(socket, 500, 'Internal Server Error'));
  });

  // A phone that lost signal never says goodbye; one that misses a ping is dropped.
  heartbeat = setInterval(() => {
    for (const set of sockets.values()) {
      for (const ws of set) {
        if (!ws.isAlive) { forget(ws); ws.terminate(); continue; }
        ws.isAlive = false;
        ws.ping();
      }
    }
  }, HEARTBEAT_MS);
  heartbeat.unref();
}

/**
 * Push an event to every open app of this user. Best effort and never throws:
 * whatever is pushed is already saved, and an app that missed it reads it on
 * its next load. A socket whose session has since been logged out is closed
 * instead of being sent to.
 */
async function sendToUser(userId, event, data) {
  const set = sockets.get(userId);
  if (!set) return;
  const frame = JSON.stringify({ event, data });
  for (const ws of [...set]) {
    try {
      if (ws.user.sid && !await isSessionLive(ws.user.sid)) {
        forget(ws);
        ws.close(4401, 'Session ended');
        continue;
      }
      if (ws.readyState === ws.OPEN) ws.send(frame);
    } catch (err) {
      console.error('[realtime] send failed:', err.message);
    }
  }
}

/** Close every socket and stop listening. For shutdown and the tests. */
function close() {
  clearInterval(heartbeat);
  for (const set of sockets.values()) for (const ws of set) ws.terminate();
  sockets.clear();
  if (wss) wss.close();
  wss = null;
}

module.exports = { attach, sendToUser, close, PATH };
