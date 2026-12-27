import { base64DecodeString, md5Hex } from '../../common/CryptoUtils';
import {
  LiveCategory,
  LivePageResult,
  LivePlayLine,
  LivePlayQuality,
  LiveRoomDetail,
  LiveRoomItem,
  LiveSubCategory,
  SiteId
} from '../../model/LiveModels';
import { HttpClient } from '../net/HttpClient';
import { LiveSite } from './LiveSite';

interface HuyaStreamEntry {
  cdnType: string;
  streamName: string;
  flvUrl: string;
  flvAntiCode: string;
  hlsUrl: string;
  hlsAntiCode: string;
  presenterUid: string;
}

const HUYA_API_UA: string =
  'Mozilla/5.0 (Linux; Android 11; Pixel 5) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/90.0.4430.91 Mobile Safari/537.36 Edg/117.0.0.0';

const HUYA_MEDIA_UA: string =
  'HYSDK(Windows,30000002)_APP(pc_exe&7100004&official)_SDK(trans&2.40.0.6448)';

interface HuyaParentDef {
  id: string;
  name: string;
}

const HUYA_PARENTS: HuyaParentDef[] = [
  { id: '1', name: '网游' },
  { id: '2', name: '单机' },
  { id: '8', name: '娱乐' },
  { id: '3', name: '手游' }
];

function asRecord(val: Object | null | undefined): Record<string, Object> {
  if (val && typeof val === 'object') {
    return val as Record<string, Object>;
  }
  return {};
}

function asArray(val: Object | null | undefined): Object[] {
  if (Array.isArray(val)) {
    return val as Object[];
  }
  return [];
}

function strVal(obj: Record<string, Object>, key: string, fallback: string = ''): string {
  const v = obj[key];
  if (v === undefined || v === null) {
    return fallback;
  }
  return String(v);
}

function numVal(obj: Record<string, Object>, key: string, fallback: number = 0): number {
  const v = obj[key];
  if (typeof v === 'number' && !isNaN(v)) {
    return v;
  }
  if (typeof v === 'string') {
    const n = Number(v);
    if (!isNaN(n)) {
      return n;
    }
  }
  return fallback;
}

function fixUrl(u: string): string {
  if (!u) {
    return '';
  }
  if (u.startsWith('//')) {
    return `https:${u}`;
  }
  if (u.startsWith('http://') && u.includes('.huya.com')) {
    return `https://${u.substring(7)}`;
  }
  return u;
}

function parseQueryString(qs: string): Map<string, string> {
  const map = new Map<string, string>();
  const cleaned = qs.startsWith('?') ? qs.substring(1) : qs;
  if (!cleaned) {
    return map;
  }
  const parts = cleaned.split('&');
  for (let i = 0; i < parts.length; i++) {
    const p = parts[i];
    const eq = p.indexOf('=');
    if (eq > 0) {
      const k = decodeURIComponent(p.substring(0, eq));
      const v = decodeURIComponent(p.substring(eq + 1));
      map.set(k, v);
    }
  }
  return map;
}

export class HuyaSite implements LiveSite {
  readonly id: SiteId = 'huya';
  readonly name: string = '虎牙直播';

  private viewerUid: number = 0;
  private lastSignMs: number = 0;
  private roomStreamCache: Map<string, HuyaStreamEntry[]> = new Map<string, HuyaStreamEntry[]>();
  private roomBitRateCache: Map<string, LivePlayQuality[]> = new Map<string, LivePlayQuality[]>();

  private async ensureViewerUid(): Promise<number> {
    if (this.viewerUid > 0) {
      return this.viewerUid;
    }
    try {
      const resp = await HttpClient.postJson(
        'https://udblgn.huya.com/web/anonymousLogin',
        '{"appId":5002,"byPass":3,"context":"","version":"2.4","data":{}}',
        { 'User-Agent': HUYA_API_UA }
      );
      const root = asRecord(JSON.parse(resp.body) as Object);
      const data = asRecord(root['data']);
      const uid = numVal(data, 'uid');
      if (uid > 0) {
        this.viewerUid = uid;
        return uid;
      }
    } catch (_e) {
      // fall back to random anonymous uid
    }
    this.viewerUid = 1400000000000 + Math.floor(Math.random() * 100000000000);
    return this.viewerUid;
  }

  /**
   * Exact Huya AntiCode MD5 + 32-bit bit rotation signing formula ported from PureLive huya_api.dart.
   */
  static signAntiCode(
    antiCode: string,
    uid: number,
    streamName: string,
    nowMs: number,
    base64DecodeFn?: (input: string) => string
  ): string {
    const params = parseQueryString(antiCode);
    const fm = params.get('fm') ?? '';
    if (!fm) {
      return antiCode;
    }
    const ctype = params.get('ctype') || 'huya_webh5';
    const tStr = params.get('t') || '100';
    const wsTime = (params.get('wsTime') || '').toLowerCase();
    const fs = params.get('fs') || 'bgct';
    const isWap = tStr === '103';

    const decodeFn = base64DecodeFn ?? base64DecodeString;
    const template = decodeFn(fm);
    const seqId = uid + nowMs;
    const hash = md5Hex(`${seqId}|${ctype}|${tStr}`);

    // 32-bit rotate-left-8 on low 32 bits, preserving high bits (BigInt-safe for 53-bit JS numbers)
    const uidBig = BigInt(uid);
    const mask32 = BigInt(0xffffffff);
    const low32 = uidBig & mask32;
    const high = uidBig - low32;
    const rotatedLow = ((low32 << BigInt(8)) | (low32 >> BigInt(24))) & mask32;
    const rotatedStr = (high | rotatedLow).toString();
    const uidStr = uidBig.toString();

    const secretInput = template
      .replace('$0', isWap ? uidStr : rotatedStr)
      .replace('$1', streamName)
      .replace('$2', hash)
      .replace('$3', wsTime);
    const wsSecret = md5Hex(secretInput);

    const out: Record<string, string> = {};
    params.forEach((v: string, k: string) => {
      if (k !== 'fm') {
        out[k] = v;
      }
    });
    out['wsSecret'] = wsSecret;
    out['wsTime'] = wsTime;
    out['seqid'] = String(seqId);
    out['ctype'] = ctype;
    out['ver'] = '1';
    out['fs'] = fs;
    out['t'] = tStr;
    if (isWap) {
      out['uid'] = uidStr;
      out['uuid'] = String(Math.floor(nowMs % 10000000000));
    } else {
      out['u'] = rotatedStr;
    }
    return HttpClient.buildQuery(out);
  }

  private nextMonotonicMs(): number {
    const now = Date.now();
    this.lastSignMs = now > this.lastSignMs ? now : this.lastSignMs + 1;
    return this.lastSignMs;
  }

  async getRecommendRooms(page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://www.huya.com/cache.php?m=LiveList&do=getLiveListByPage&tagAll=0&page=${page}`,
      {
        'User-Agent': HUYA_API_UA,
        'Origin': 'https://www.huya.com',
        'Referer': 'https://www.huya.com/'
      }
    );
    return this.parseLiveListResponse(resp.body, page);
  }

  private parseLiveListResponse(body: string, page: number): LivePageResult {
    const root = asRecord(JSON.parse(body) as Object);
    const data = asRecord(root['data']);
    const datas = asArray(data['datas']);
    const totalPage = numVal(data, 'totalPage', 1);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < datas.length; i++) {
      const r = asRecord(datas[i]);
      const rid = strVal(r, 'profileRoom');
      if (!rid) {
        continue;
      }
      let cover = fixUrl(strVal(r, 'screenshot'));
      if (cover && !cover.includes('?')) {
        cover = `${cover}?x-oss-process=style/w338_h190&`;
      }
      items.push({
        siteId: 'huya',
        roomId: rid,
        title: strVal(r, 'introduction') || strVal(r, 'roomName'),
        userName: strVal(r, 'nick'),
        userAvatar: fixUrl(strVal(r, 'avatar180')),
        cover,
        online: numVal(r, 'totalCount'),
        areaName: strVal(r, 'gameFullName'),
        liveStatus: true
      });
    }
    return { hasMore: page < totalPage, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    const categories: LiveCategory[] = [];
    for (let i = 0; i < HUYA_PARENTS.length; i++) {
      const p = HUYA_PARENTS[i];
      try {
        const resp = await HttpClient.get(
          `https://live.cdn.huya.com/liveconfig/game/bussLive?bussType=${p.id}`,
          { 'User-Agent': HUYA_API_UA }
        );
        const root = asRecord(JSON.parse(resp.body) as Object);
        const list = asArray(root['data']);
        const children: LiveSubCategory[] = [];
        for (let j = 0; j < list.length; j++) {
          const g = asRecord(list[j]);
          const gid = strVal(g, 'gid');
          const name = strVal(g, 'gameFullName');
          if (gid && name) {
            children.push({
              id: gid,
              parentId: p.id,
              name,
              pic: `https://huyaimg.msstatic.com/cdnimage/game/${gid}-MS.jpg`
            });
          }
        }
        categories.push({ id: p.id, name: p.name, children });
      } catch (_e) {
        categories.push({ id: p.id, name: p.name, children: [] });
      }
    }
    return categories;
  }

  async getCategoryRooms(_parentId: string, areaId: string, page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://www.huya.com/cache.php?m=LiveList&do=getLiveListByPage&tagAll=0&gameId=${encodeURIComponent(areaId)}&page=${page}`,
      {
        'User-Agent': HUYA_API_UA,
        'Origin': 'https://www.huya.com',
        'Referer': 'https://www.huya.com/'
      }
    );
    return this.parseLiveListResponse(resp.body, page);
  }

  async searchRooms(keyword: string, page: number): Promise<LivePageResult> {
    const rows = 24;
    const start = (page - 1) * rows;
    const resp = await HttpClient.get(
      `https://search.cdn.huya.com/?m=Search&do=getSearchContent&q=${encodeURIComponent(keyword)}&uid=0&v=4&typ=-5&livestate=0&rows=${rows}&start=${start}`,
      { 'User-Agent': HUYA_API_UA }
    );
    const root = asRecord(JSON.parse(resp.body) as Object);
    const response = asRecord(root['response']);
    const block3 = asRecord(response['3']);
    const docs = asArray(block3['docs']);
    const items: LiveRoomItem[] = [];
    const sliceStart = docs.length > rows ? start : 0;
    for (let i = sliceStart; i < docs.length; i++) {
      const d = asRecord(docs[i]);
      const rid = strVal(d, 'room_id');
      if (!rid) {
        continue;
      }
      items.push({
        siteId: 'huya',
        roomId: rid,
        title: strVal(d, 'game_introduction') || strVal(d, 'game_roomName'),
        userName: strVal(d, 'game_nick'),
        userAvatar: fixUrl(strVal(d, 'game_imgUrl')),
        cover: fixUrl(strVal(d, 'game_screenshot')),
        online: numVal(d, 'game_total_count'),
        areaName: strVal(d, 'gameName'),
        liveStatus: true
      });
    }
    return { hasMore: items.length >= rows, items };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const resp = await HttpClient.get(
      `https://mp.huya.com/cache.php?m=Live&do=profileRoom&roomid=${encodeURIComponent(roomId)}&showSecret=1&_=${Date.now()}`,
      {
        'Accept': '*/*',
        'Origin': 'https://www.huya.com',
        'Referer': `https://www.huya.com/${roomId}`,
        'User-Agent': HUYA_API_UA,
        'Cache-Control': 'no-cache',
        'Pragma': 'no-cache'
      }
    );
    const root = asRecord(JSON.parse(resp.body) as Object);
    const data = asRecord(root['data']);
    const liveData = asRecord(data['liveData']);
    const profileInfo = asRecord(data['profileInfo']);
    const stream = asRecord(data['stream']);
    const liveStatusStr = strVal(data, 'liveStatus').toUpperCase();
    const presenterUid = strVal(profileInfo, 'uid') || strVal(liveData, 'uid');

    // Parse baseSteamInfoList (note Huya's official typo "baseSteamInfoList")
    const baseList = asArray(stream['baseSteamInfoList']);
    const entries: HuyaStreamEntry[] = [];
    for (let i = 0; i < baseList.length; i++) {
      const b = asRecord(baseList[i]);
      const streamName = strVal(b, 'sStreamName');
      if (!streamName) {
        continue;
      }
      entries.push({
        cdnType: strVal(b, 'sCdnType') || `CDN${i + 1}`,
        streamName,
        flvUrl: fixUrl(strVal(b, 'sFlvUrl')),
        flvAntiCode: strVal(b, 'sFlvAntiCode'),
        hlsUrl: fixUrl(strVal(b, 'sHlsUrl')),
        hlsAntiCode: strVal(b, 'sHlsAntiCode'),
        presenterUid: strVal(b, 'lPresenterUid') || presenterUid
      });
    }
    this.roomStreamCache.set(roomId, entries);

    // Parse bitrate qualities
    const qualities: LivePlayQuality[] = [];
    const bitRateRaw = liveData['bitRateInfo'];
    let bitRateList: Object[] = [];
    if (typeof bitRateRaw === 'string' && bitRateRaw.length > 0) {
      try {
        bitRateList = asArray(JSON.parse(bitRateRaw) as Object);
      } catch (_e) {
        bitRateList = [];
      }
    } else {
      bitRateList = asArray(bitRateRaw);
    }
    if (bitRateList.length === 0) {
      const flvObj = asRecord(stream['flv']);
      bitRateList = asArray(flvObj['rateArray']);
    }
    for (let i = 0; i < bitRateList.length; i++) {
      const q = asRecord(bitRateList[i]);
      const rate = numVal(q, 'iBitRate');
      const name = strVal(q, 'sDisplayName') || (rate === 0 ? '原画' : `${rate}`);
      qualities.push({
        quality: name,
        sortOrder: rate === 0 ? 100000 : rate,
        code: String(rate),
        extra: ''
      });
    }
    if (qualities.length === 0) {
      qualities.push({ quality: '原画', sortOrder: 100000, code: '0', extra: '' });
    }
    qualities.sort((a: LivePlayQuality, b: LivePlayQuality) => b.sortOrder - a.sortOrder);
    this.roomBitRateCache.set(roomId, qualities);

    return {
      siteId: 'huya',
      roomId,
      realRoomId: roomId,
      title: strVal(liveData, 'introduction') || strVal(liveData, 'roomName') || `虎牙直播间 ${roomId}`,
      userName: strVal(profileInfo, 'nick') || '主播',
      userAvatar: fixUrl(strVal(profileInfo, 'avatar180')),
      cover: fixUrl(strVal(liveData, 'screenshot')),
      online: numVal(liveData, 'totalCount') || numVal(liveData, 'userCount'),
      areaName: strVal(liveData, 'gameFullName'),
      introduction: strVal(data, 'welcomeText'),
      notice: '',
      liveStatus: liveStatusStr === 'ON',
      isRecord: liveStatusStr === 'REPLAY',
      url: `https://www.huya.com/${roomId}`,
      danmakuToken: '',
      danmakuExtra: { 'presenterUid': presenterUid },
      headers: {
        'User-Agent': HUYA_MEDIA_UA,
        'Origin': 'https://www.huya.com',
        'Referer': `https://www.huya.com/${roomId}`
      }
    };
  }

  async getPlayQualities(detail: LiveRoomDetail): Promise<LivePlayQuality[]> {
    const cached = this.roomBitRateCache.get(detail.roomId);
    if (cached && cached.length > 0) {
      return cached;
    }
    return [{ quality: '原画', sortOrder: 100000, code: '0', extra: '' }];
  }

  async getPlayUrls(detail: LiveRoomDetail, quality: LivePlayQuality): Promise<LivePlayLine[]> {
    const entries = this.roomStreamCache.get(detail.roomId) ?? [];
    const uid = await this.ensureViewerUid();
    const bitRate = Number(quality.code || '0');
    const ratioParam = bitRate > 0 ? `&ratio=${bitRate}` : '';
    const lines: LivePlayLine[] = [];

    for (let i = 0; i < entries.length; i++) {
      const e = entries[i];
      if (e.hlsUrl && e.hlsAntiCode) {
        const signed = HuyaSite.signAntiCode(e.hlsAntiCode, uid, e.streamName, this.nextMonotonicMs());
        const fullUrl = `${e.hlsUrl}/${e.streamName}.m3u8?${signed}${ratioParam}&codec=264`;
        lines.push({
          lineName: `${e.cdnType} (HLS)`,
          url: fullUrl,
          format: 'hls',
          headers: detail.headers
        });
      }
      if (e.flvUrl && e.flvAntiCode) {
        const signed = HuyaSite.signAntiCode(e.flvAntiCode, uid, e.streamName, this.nextMonotonicMs());
        const fullUrl = `${e.flvUrl}/${e.streamName}.flv?${signed}${ratioParam}&codec=264`;
        lines.push({
          lineName: `${e.cdnType} (FLV)`,
          url: fullUrl,
          format: 'flv',
          headers: detail.headers
        });
      }
    }
    return lines;
  }
}
