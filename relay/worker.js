// 文件互传异地中转：每个配对房间一个 Durable Object，
// 电脑与手机都通过 WebSocket 连进来，消息与文件分片实时转发，不落盘存储。
export class Room {
  constructor(state, env) {
    this.state = state;
    this.env = env;
  }

  async fetch(request) {
    const url = new URL(request.url);
    const role = url.searchParams.get('role');
    const key = url.searchParams.get('key') || '';
    if (role !== 'computer' && role !== 'phone') {
      return new Response('bad role', { status: 400 });
    }
    if (request.headers.get('Upgrade') !== 'websocket') {
      return new Response('文件互传中转服务运行中', { status: 200 });
    }
    const keyHash = await sha256(key);
    const saved = await this.state.storage.get('keyHash');
    if (!saved) {
      if (role !== 'computer') return new Response('room not registered', { status: 404 });
      await this.state.storage.put('keyHash', keyHash);
    } else if (saved !== keyHash) {
      return new Response('unauthorized', { status: 401 });
    }
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.state.acceptWebSocket(server, [role]);
    // 通知对方上线，并告诉自己对方在不在线
    const other = role === 'computer' ? 'phone' : 'computer';
    this.sendTo(other, JSON.stringify({ type: 'presence', role, online: true }));
    server.send(JSON.stringify({
      type: 'presence', role: other,
      online: this.state.getWebSockets(other).length > 0,
    }));
    return new Response(null, { status: 101, webSocket: client });
  }

  sendTo(role, data) {
    for (const ws of this.state.getWebSockets(role)) {
      try { ws.send(data); } catch (_) {}
    }
  }

  async webSocketMessage(ws, message) {
    const tags = this.state.getTags(ws);
    const role = tags[0];
    const other = role === 'computer' ? 'phone' : 'computer';
    if (typeof message === 'string') {
      let obj = null;
      try { obj = JSON.parse(message); } catch (_) {}
      if (obj && obj.type === 'ping') {
        ws.send(JSON.stringify({ type: 'pong' }));
        return;
      }
      if (this.state.getWebSockets(other).length === 0) {
        ws.send(JSON.stringify({ type: 'peer-offline' }));
        return;
      }
    }
    this.sendTo(other, message);
  }

  async webSocketClose(ws) {
    const role = this.state.getTags(ws)[0];
    const other = role === 'computer' ? 'phone' : 'computer';
    // 等一小会再判断，避免重连闪断误报
    const stillOnline = this.state.getWebSockets(role).filter((s) => s !== ws).length > 0;
    if (!stillOnline) {
      this.sendTo(other, JSON.stringify({ type: 'presence', role, online: false }));
    }
  }

  async webSocketError(ws) {
    await this.webSocketClose(ws);
  }
}

async function sha256(text) {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const match = url.pathname.match(/^\/room\/([A-Za-z0-9-]{8,64})$/);
    if (!match) {
      return new Response('文件互传中转服务运行中', { status: 200 });
    }
    const id = env.ROOM.idFromName(match[1]);
    return env.ROOM.get(id).fetch(request);
  },
};
