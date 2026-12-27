import { webSocket } from '@kit.NetworkKit';
import { BusinessError, zlib } from '@kit.BasicServicesKit';
import { bytesToUtf8, utf8ToBytes } from '../../common/CryptoUtils';
import { DanmakuMessage, LiveRoomDetail, SiteId } from '../../model/LiveModels';
import { DouyinSigner } from '../sites/DouyinSign';
import { DOUYIN_UA } from '../sites/DouyinSite';
import { ProtoMessage, ProtoWriter } from './ProtobufCodec';
import { TarsStruct, TarsWriter } from './TarsCodec';
import { DanmakuFilterConfig, DanmakuFilterEngine } from './DanmakuFilter';

export interface DanmakuCallbacks {
  onMessage?: (msg: DanmakuMessage) => void;
  onOnlineChange?: (count: number) => void;
  onStatusChange?: (status: string) => void;
}

let danmakuSeq: number = 0;

function nextId(): string {
  return `dm_${Date.now()}_${++danmakuSeq}`;
}

function colorIntToHex(colorInt: number): string {
  if (!colorInt || colorInt <= 0) {
    return '#FFFFFF';
  }
  const rgb = colorInt & 0xffffff;
  const hex = rgb.toString(16).padStart(6, '0');
  return `#${hex}`;
}

function douyuColorToHex(col: number): string {
  switch (col) {
    case 1:
      return '#FF3B30';
    case 2:
      return '#1E87F0';
    case 3:
      return '#7AC84B';
    case 4:
      return '#FF7F00';
    case 5:
      return '#9B39F4';
    case 6:
      return '#FF69B4';
    default:
      return '#FFFFFF';
  }
}

async function inflateBuffer(input: Uint8Array, windowBits: number): Promise<Uint8Array | null> {
  try {
    const zip = zlib.createZipSync();
    const outCapacity = Math.min(4 * 1024 * 1024, Math.max(65536, input.length * 16));
    const inBuf = input.slice().buffer;
    const outBuf = new ArrayBuffer(outCapacity);
    const strm: zlib.ZStream = {
      nextIn: inBuf,
      availableIn: input.length,
      nextOut: outBuf,
      availableOut: outCapacity
    };
    await zip.inflateInit2(strm, windowBits);
    try {
      await zip.inflate(strm, zlib.CompressFlushMode.FINISH);
      const written = strm.totalOut ?? (outCapacity - (strm.availableOut ?? outCapacity));
      if (written > 0 && written <= outCapacity) {
        return new Uint8Array(outBuf, 0, written).slice();
      }
    } finally {
      await zip.inflateEnd(strm);
    }
  } catch (_e) {
    // ignore corrupt compressed frame
  }
  return null;
}

export class DanmakuPacketHelper {
  static encodeBilibiliPacket(op: number, bodyText: string): ArrayBuffer {
    const body = bodyText ? utf8ToBytes(bodyText) : new Uint8Array(0);
    const totalLen = 16 + body.length;
    const buf = new ArrayBuffer(totalLen);
    const view = new DataView(buf);
    view.setUint32(0, totalLen, false);
    view.setUint16(4, 16, false);
    view.setUint16(6, 0, false);
    view.setUint32(8, op, false);
    view.setUint32(12, 1, false);
    if (body.length > 0) {
      new Uint8Array(buf, 16).set(body);
    }
    return buf;
  }

  static encodeDouyuPacket(sttBody: string): ArrayBuffer {
    const body = utf8ToBytes(sttBody);
    const bodyLen = 8 + body.length + 1;
    const totalLen = 4 + bodyLen;
    const buf = new ArrayBuffer(totalLen);
    const view = new DataView(buf);
    view.setUint32(0, bodyLen, true);
    view.setUint32(4, bodyLen, true);
    view.setUint16(8, 689, true);
    view.setUint8(10, 0);
    view.setUint8(11, 0);
    new Uint8Array(buf, 12, body.length).set(body);
    view.setUint8(12 + body.length, 0);
    return buf;
  }

  static decodeDouyuBodies(data: Uint8Array): string[] {
    const out: string[] = [];
    const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
    let offset = 0;
    while (offset + 12 <= data.length) {
      const packetLen = view.getUint32(offset, true);
      if (packetLen < 9 || offset + 4 + packetLen > data.length) {
        break;
      }
      const bodyStart = offset + 12;
      const bodyEnd = offset + 3 + packetLen; // strip trailing 0x00
      if (bodyEnd > bodyStart) {
        out.push(bytesToUtf8(data.subarray(bodyStart, bodyEnd)));
      }
      offset += 4 + packetLen;
    }
    return out;
  }

  static parseDouyuStt(raw: string): Map<string, string> {
    const map = new Map<string, string>();
    const parts = raw.split('/');
    for (let i = 0; i < parts.length; i++) {
      const part = parts[i];
      const idx = part.indexOf('@=');
      if (idx > 0) {
        const k = part.substring(0, idx).replace(/@S/g, '/').replace(/@A/g, '@');
        const v = part.substring(idx + 2).replace(/@S/g, '/').replace(/@A/g, '@');
        map.set(k, v);
      }
    }
    return map;
  }

  static encodeHuyaRegister(presenterUid: string): ArrayBuffer {
    const inner = new TarsWriter();
    inner.writeStringList(0, [`live:${presenterUid}`, `chat:${presenterUid}`]);
    inner.writeString(1, '');
    const outer = new TarsWriter();
    outer.writeInt(0, 16);
    outer.writeBytes(1, inner.toBytes());
    return outer.toBytes().slice().buffer;
  }

  static encodeHuyaHeartbeat(): ArrayBuffer {
    const outer = new TarsWriter();
    outer.writeInt(0, 20);
    outer.writeBytes(1, new Uint8Array(0));
    return outer.toBytes().slice().buffer;
  }

  static encodeDouyinHeartbeat(): ArrayBuffer {
    const w = new ProtoWriter();
    w.writeString(7, 'hb');
    return w.toBytes().slice().buffer;
  }

  static encodeDouyinAck(logId: number, internalExt: string): ArrayBuffer {
    const w = new ProtoWriter();
    w.writeInt(2, logId);
    w.writeString(7, 'ack');
    w.writeString(8, internalExt);
    return w.toBytes().slice().buffer;
  }
}

export class DanmakuClient {
  private ws: webSocket.WebSocket | null = null;
  private detail: LiveRoomDetail | null = null;
  private callbacks: DanmakuCallbacks = {};
  private heartbeatTimer: number = -1;
  private reconnectTimer: number = -1;
  private reconnectCount: number = 0;
  private stopped: boolean = true;
  private readonly filterEngine: DanmakuFilterEngine = new DanmakuFilterEngine();

  configureFilter(cfg: DanmakuFilterConfig): void {
    this.filterEngine.configure(cfg);
  }

  setBlockKeywords(keywords: string[]): void {
    this.filterEngine.configure({
      blockKeywords: keywords,
      highlightKeywords: [],
      dedupEnabled: true,
      dedupWindowMs: 4000,
      similarityEnabled: false,
      similarityThreshold: 0.8
    });
  }

  start(detail: LiveRoomDetail, callbacks: DanmakuCallbacks): void {
    this.stop();
    this.detail = detail;
    this.callbacks = callbacks;
    this.stopped = false;
    this.reconnectCount = 0;
    if (detail.siteId === 'iptv') {
      this.callbacks.onStatusChange?.('IPTV 无弹幕');
      return;
    }
    this.connect();
  }

  stop(): void {
    this.stopped = true;
    this.clearTimers();
    const sock = this.ws;
    this.ws = null;
    if (sock) {
      try {
        sock.off('open');
        sock.off('message');
        sock.off('close');
        sock.off('error');
        void sock.close();
      } catch (_e) {
        // ignore
      }
    }
  }

  private clearTimers(): void {
    if (this.heartbeatTimer !== -1) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = -1;
    }
    if (this.reconnectTimer !== -1) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
  }

  private connect(): void {
    if (this.stopped || !this.detail) {
      return;
    }
    const detail = this.detail;
    const siteId: SiteId = detail.siteId;
    let url = '';
    const headers: Record<string, string> = {};

    if (siteId === 'bilibili') {
      const host = detail.danmakuExtra['host'] || 'broadcastlv.chat.bilibili.com';
      url = `wss://${host}/sub`;
      headers['User-Agent'] = detail.headers['User-Agent'] || DOUYIN_UA;
      headers['Origin'] = 'https://live.bilibili.com';
      headers['Referer'] = `https://live.bilibili.com/${detail.realRoomId}`;
      if (detail.danmakuExtra['cookie']) {
        headers['Cookie'] = detail.danmakuExtra['cookie'];
      }
    } else if (siteId === 'douyu') {
      url = 'wss://danmuproxy.douyu.com:8506';
    } else if (siteId === 'huya') {
      url = 'wss://wsapi.huya.com';
    } else if (siteId === 'douyin') {
      const realRoomId = detail.danmakuExtra['realRoomId'] || detail.realRoomId;
      const webRid = detail.danmakuExtra['webRid'] || detail.roomId;
      const visitorId = DouyinSigner.generateVisitorId();
      const signer = new DouyinSigner(DOUYIN_UA);
      const sig = encodeURIComponent(signer.danmakuSignature(realRoomId, visitorId));
      const cursor = `h-1_t-${Date.now()}_r-1_d-1_u-1`;
      url =
        `wss://webcast100-ws-web-lq.douyin.com/webcast/im/push/v2/?app_name=douyin_web&version_code=180800&webcast_sdk_version=1.0.15&update_version_code=1.0.15&compress=gzip&cursor=${encodeURIComponent(cursor)}&host=https://live.douyin.com&aid=6383&live_id=1&did_rule=3&support_wrds=1&im_path=/webcast/im/fetch/&user_unique_id=${visitorId}&room_id=${encodeURIComponent(realRoomId)}&identity=audience&heartbeatDuration=0&signature=${sig}`;
      headers['User-Agent'] = DOUYIN_UA;
      headers['Origin'] = 'https://live.douyin.com';
      headers['Referer'] = `https://live.douyin.com/${webRid}`;
      if (detail.danmakuExtra['cookie']) {
        headers['Cookie'] = detail.danmakuExtra['cookie'];
      }
    } else if (siteId === 'twitch') {
      url = 'wss://irc-ws.chat.twitch.tv:443';
    } else if (siteId === 'kick') {
      const cid = detail.danmakuExtra['chatroomId'];
      if (!cid) {
        this.callbacks.onStatusChange?.('Kick 弹幕通道不可用');
        return;
      }
      url = 'wss://ws-us2.pusher.com/app/32cbd69e4b950bf97679?protocol=7&client=js&version=8.4.0&flash=false';
    } else {
      this.callbacks.onStatusChange?.('当前平台暂未接入实时弹幕');
      return;
    }

    this.callbacks.onStatusChange?.('正在连接弹幕...');
    const sock = webSocket.createWebSocket();
    this.ws = sock;

    sock.on('open', (_err: BusinessError) => {
      if (this.stopped || this.ws !== sock) {
        return;
      }
      this.reconnectCount = 0;
      this.callbacks.onStatusChange?.('弹幕已连接');
      this.onSocketOpen(siteId, detail);
    });

    sock.on('message', (_err: BusinessError, value: string | ArrayBuffer) => {
      if (this.stopped || this.ws !== sock) {
        return;
      }
      void this.onSocketMessage(siteId, value);
    });

    sock.on('close', () => {
      if (this.stopped || this.ws !== sock) {
        return;
      }
      this.scheduleReconnect();
    });

    sock.on('error', () => {
      if (this.stopped || this.ws !== sock) {
        return;
      }
      this.scheduleReconnect();
    });

    const opts: webSocket.WebSocketRequestOptions = Object.keys(headers).length > 0 ? { header: headers } : {};
    void sock.connect(url, opts).catch(() => {
      this.scheduleReconnect();
    });
  }

  private scheduleReconnect(): void {
    if (this.stopped) {
      return;
    }
    this.clearTimers();
    if (this.reconnectCount >= 6) {
      this.callbacks.onStatusChange?.('弹幕连接中断');
      return;
    }
    this.reconnectCount++;
    const delayMs = Math.min(15000, 1500 * this.reconnectCount);
    this.callbacks.onStatusChange?.(`弹幕重连中 (${this.reconnectCount})...`);
    this.reconnectTimer = setTimeout(() => {
      this.connect();
    }, delayMs);
  }

  private sendBytes(buf: ArrayBuffer): void {
    if (!this.ws || this.stopped) {
      return;
    }
    try {
      void this.ws.send(buf);
    } catch (_e) {
      // ignore send failure
    }
  }

  private onSocketOpen(siteId: SiteId, detail: LiveRoomDetail): void {
    this.clearTimers();
    if (siteId === 'bilibili') {
      const roomNum = Number(detail.realRoomId) || 0;
      const authPayload = JSON.stringify({
        'uid': 0,
        'roomid': roomNum,
        'protover': 2,
        'buvid': detail.danmakuExtra['buvid3'] || '',
        'platform': 'web',
        'type': 2,
        'key': detail.danmakuToken || ''
      });
      this.sendBytes(DanmakuPacketHelper.encodeBilibiliPacket(7, authPayload));
      this.heartbeatTimer = setInterval(() => {
        this.sendBytes(DanmakuPacketHelper.encodeBilibiliPacket(2, ''));
      }, 30000);
    } else if (siteId === 'douyu') {
      const rid = detail.danmakuExtra['rid'] || detail.realRoomId;
      this.sendBytes(DanmakuPacketHelper.encodeDouyuPacket(`type@=loginreq/roomid@=${rid}/`));
      this.sendBytes(DanmakuPacketHelper.encodeDouyuPacket(`type@=joingroup/rid@=${rid}/gid@=-9999/`));
      this.heartbeatTimer = setInterval(() => {
        this.sendBytes(DanmakuPacketHelper.encodeDouyuPacket('type@=mrkl/'));
      }, 45000);
    } else if (siteId === 'huya') {
      const uid = detail.danmakuExtra['presenterUid'] || detail.realRoomId;
      this.sendBytes(DanmakuPacketHelper.encodeHuyaRegister(uid));
      this.sendBytes(DanmakuPacketHelper.encodeHuyaHeartbeat());
      this.heartbeatTimer = setInterval(() => {
        this.sendBytes(DanmakuPacketHelper.encodeHuyaHeartbeat());
      }, 60000);
    } else if (siteId === 'douyin') {
      this.sendBytes(DanmakuPacketHelper.encodeDouyinHeartbeat());
      this.heartbeatTimer = setInterval(() => {
        this.sendBytes(DanmakuPacketHelper.encodeDouyinHeartbeat());
      }, 10000);
    } else if (siteId === 'twitch') {
      const login = (detail.danmakuExtra['login'] || detail.realRoomId).toLowerCase();
      const nick = `justinfan${10000 + Math.floor(Math.random() * 89999)}`;
      this.sendText('CAP REQ :twitch.tv/tags twitch.tv/commands');
      this.sendText('PASS SCHMOOPIIE');
      this.sendText(`NICK ${nick}`);
      this.sendText(`JOIN #${login}`);
      this.heartbeatTimer = setInterval(() => {
        this.sendText('PING :tmi.twitch.tv');
      }, 60000);
    } else if (siteId === 'kick') {
      const cid = detail.danmakuExtra['chatroomId'];
      this.sendText(`{"event":"pusher:subscribe","data":{"auth":"","channel":"chatrooms.${cid}.v2"}}`);
      this.heartbeatTimer = setInterval(() => {
        this.sendText('{"event":"pusher:ping","data":{}}');
      }, 45000);
    }
  }

  private sendText(text: string): void {
    if (!this.ws || this.stopped) {
      return;
    }
    try {
      void this.ws.send(text);
    } catch (_e) {
      // ignore
    }
  }

  private emitChat(userName: string, message: string, color: string): void {
    const rawMsg: DanmakuMessage = {
      id: nextId(),
      type: 'chat',
      userName: userName || '观众',
      message: message.trim(),
      color: color || '#FFFFFF',
      timestamp: Date.now()
    };
    const res = this.filterEngine.evaluate(rawMsg);
    if (!res.allowed) {
      return;
    }
    this.callbacks.onMessage?.(res.message);
  }

  private async onSocketMessage(siteId: SiteId, value: string | ArrayBuffer): Promise<void> {
    if (typeof value === 'string') {
      if (siteId === 'twitch') {
        this.decodeTwitchIrc(value);
      } else if (siteId === 'kick') {
        this.decodeKickPusher(value);
      }
      return;
    }
    const bytes = new Uint8Array(value);
    if (bytes.length === 0) {
      return;
    }
    if (siteId === 'bilibili') {
      await this.decodeBilibiliStream(bytes, 0);
    } else if (siteId === 'douyu') {
      this.decodeDouyuFrame(bytes);
    } else if (siteId === 'huya') {
      this.decodeHuyaFrame(bytes);
    } else if (siteId === 'douyin') {
      await this.decodeDouyinFrame(bytes);
    }
  }

  private async decodeBilibiliStream(bytes: Uint8Array, depth: number): Promise<void> {
    if (depth > 2) {
      return;
    }
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    let offset = 0;
    while (offset + 16 <= bytes.length) {
      const packetLen = view.getUint32(offset, false);
      const headerLen = view.getUint16(offset + 4, false);
      const ver = view.getUint16(offset + 6, false);
      const op = view.getUint32(offset + 8, false);
      if (packetLen < headerLen || headerLen < 16 || offset + packetLen > bytes.length) {
        break;
      }
      const body = bytes.subarray(offset + headerLen, offset + packetLen);
      if (op === 3 && body.length >= 4) {
        const pop = new DataView(body.buffer, body.byteOffset, body.byteLength).getUint32(0, false);
        this.callbacks.onOnlineChange?.(pop);
      } else if (op === 8) {
        this.sendBytes(DanmakuPacketHelper.encodeBilibiliPacket(2, ''));
      } else if (op === 5) {
        if (ver === 2) {
          const inflated = await inflateBuffer(body, 15);
          if (inflated) {
            await this.decodeBilibiliStream(inflated, depth + 1);
          }
        } else if (ver === 0 || ver === 1) {
          this.handleBilibiliJson(bytesToUtf8(body));
        }
      }
      offset += packetLen;
    }
  }

  private handleBilibiliJson(text: string): void {
    try {
      const obj = JSON.parse(text) as Record<string, Object>;
      const cmd = String(obj['cmd'] ?? '');
      if (cmd.includes('DANMU_MSG') && !cmd.includes('RECALL')) {
        const info = obj['info'] as Object[];
        if (Array.isArray(info) && info.length >= 3) {
          const msg = String(info[1] ?? '');
          const meta0 = info[0] as Object[];
          const meta2 = info[2] as Object[];
          const colorInt = Array.isArray(meta0) && meta0.length > 3 ? Number(meta0[3]) : 0;
          const userName = Array.isArray(meta2) && meta2.length > 1 ? String(meta2[1] ?? '') : 'B站观众';
          this.emitChat(userName, msg, colorIntToHex(colorInt));
        }
      } else if (cmd === 'ONLINE_RANK_COUNT') {
        const data = obj['data'] as Record<string, Object>;
        if (data) {
          const count = Number(data['online_count'] ?? data['count'] ?? 0);
          if (!isNaN(count) && count > 0) {
            this.callbacks.onOnlineChange?.(count);
          }
        }
      }
    } catch (_e) {
      // ignore malformed JSON
    }
  }

  private decodeDouyuFrame(bytes: Uint8Array): void {
    const bodies = DanmakuPacketHelper.decodeDouyuBodies(bytes);
    for (let i = 0; i < bodies.length; i++) {
      const map = DanmakuPacketHelper.parseDouyuStt(bodies[i]);
      const type = map.get('type') ?? '';
      if (type === 'chatmsg') {
        const txt = map.get('txt') ?? '';
        const nn = map.get('nn') ?? '斗鱼水友';
        const col = Number(map.get('col') ?? '0');
        this.emitChat(nn, txt, douyuColorToHex(isNaN(col) ? 0 : col));
      } else if (type === 'oni') {
        const vn = Number(map.get('vn') ?? '0');
        if (!isNaN(vn) && vn > 0) {
          this.callbacks.onOnlineChange?.(vn);
        }
      }
    }
  }

  private decodeHuyaFrame(bytes: Uint8Array): void {
    try {
      const outer = TarsStruct.decode(bytes);
      const cmd = outer.integer(0);
      const payload = outer.bytes(1);
      if (!payload) {
        return;
      }
      if (cmd === 7) {
        const push = TarsStruct.decode(payload);
        const uri = push.integer(1);
        const body = push.bytes(2);
        if (body) {
          this.handleHuyaPush(uri, body);
        }
      } else if (cmd === 22) {
        const batch = TarsStruct.decode(payload);
        const items = batch.list(1);
        for (let i = 0; i < items.length; i++) {
          const entry = items[i].structVal;
          if (!entry) {
            continue;
          }
          const uri = entry.integer(0);
          const body = entry.bytes(1);
          if (body) {
            this.handleHuyaPush(uri, body);
          }
        }
      }
    } catch (_e) {
      // ignore malformed Tars frame
    }
  }

  private handleHuyaPush(uri: number, body: Uint8Array): void {
    if (uri === 1400) {
      const notice = TarsStruct.decode(body);
      const sender = notice.struct(0);
      const userName = sender ? sender.string(2, '虎牙观众') : '虎牙观众';
      const content = notice.string(3, '');
      const fmt = notice.struct(6);
      const colorInt = fmt ? fmt.integer(0, 0) : 0;
      this.emitChat(userName, content, colorIntToHex(colorInt));
    } else if (uri === 8006) {
      const attendee = TarsStruct.decode(body);
      const count = attendee.integer(0, 0);
      if (count > 0) {
        this.callbacks.onOnlineChange?.(count);
      }
    }
  }

  private async decodeDouyinFrame(bytes: Uint8Array): Promise<void> {
    try {
      const push = ProtoMessage.decode(bytes);
      let payload = push.bytes(8);
      if (!payload || payload.length === 0) {
        return;
      }
      const isGzip =
        push.string(6).toLowerCase() === 'gzip' ||
        (payload.length >= 2 && payload[0] === 0x1f && payload[1] === 0x8b);
      if (isGzip) {
        const inflated = await inflateBuffer(payload, 31);
        if (!inflated) {
          return;
        }
        payload = inflated;
      }

      const response = ProtoMessage.decode(payload);
      if (response.flag(9)) {
        this.sendBytes(DanmakuPacketHelper.encodeDouyinAck(push.integer(2), response.string(5)));
      }
      const envelopes = response.messages(1);
      for (let i = 0; i < envelopes.length; i++) {
        const env = envelopes[i];
        const method = env.string(1);
        const msgBytes = env.bytes(2);
        if (!msgBytes) {
          continue;
        }
        if (method === 'WebcastChatMessage') {
          const chat = ProtoMessage.decode(msgBytes);
          const user = chat.message(2);
          const userName = user ? user.string(3, '抖音观众') : '抖音观众';
          const content = chat.string(3, '');
          this.emitChat(userName, content, '#FFFFFF');
        } else if (method === 'WebcastRoomUserSeqMessage') {
          const seq = ProtoMessage.decode(msgBytes);
          const total = seq.integer(3, 0);
          if (total > 0) {
            this.callbacks.onOnlineChange?.(total);
          }
        }
      }
    } catch (_e) {
      // ignore malformed protobuf
    }
  }

  private decodeTwitchIrc(raw: string): void {
    const lines = raw.split('\r\n');
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i].trim();
      if (!line) {
        continue;
      }
      if (line.startsWith('PING')) {
        this.sendText(line.replace('PING', 'PONG'));
        continue;
      }
      const privIdx = line.indexOf(' PRIVMSG #');
      if (privIdx < 0) {
        continue;
      }
      const msgSep = line.indexOf(' :', privIdx);
      if (msgSep < 0) {
        continue;
      }
      const msgText = line.substring(msgSep + 2);
      const nameMatch = line.match(/display-name=([^;\s]+)/);
      const colorMatch = line.match(/color=(#[0-9A-Fa-f]{6})/);
      const userName = nameMatch && nameMatch[1] ? nameMatch[1] : 'Twitch';
      const color = colorMatch && colorMatch[1] ? colorMatch[1] : '#FFFFFF';
      this.emitChat(userName, msgText, color);
    }
  }

  private decodeKickPusher(raw: string): void {
    try {
      const root = JSON.parse(raw) as Record<string, Object>;
      const ev = String(root['event'] ?? '');
      if (!ev.includes('ChatMessageEvent')) {
        return;
      }
      const dataStr = String(root['data'] ?? '');
      if (!dataStr) {
        return;
      }
      const payload = JSON.parse(dataStr) as Record<string, Object>;
      const content = String(payload['content'] ?? '');
      const sender = payload['sender'] as Record<string, Object>;
      const userName = sender ? String(sender['username'] ?? 'Kick') : 'Kick';
      const identity = sender ? (sender['identity'] as Record<string, Object>) : undefined;
      const color = identity && identity['color'] ? String(identity['color']) : '#FFFFFF';
      this.emitChat(userName, content, color);
    } catch (_e) {
      // ignore
    }
  }
}
