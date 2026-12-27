import { md5Hex } from '../../common/CryptoUtils';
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

interface DouyuEncryption {
  key: string;
  randStr: string;
  encData: string;
  encTime: number;
  expireAt: number;
  isSpecial: number;
  fetchedAt: number;
}

const DOUYU_UA: string =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36';

const DOUYU_BETARD_UA: string =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.43';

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

function generateDid(): string {
  const hex = '0123456789abcdef';
  let out = '';
  for (let i = 0; i < 32; i++) {
    out += hex.charAt(Math.floor(Math.random() * 16));
  }
  return out;
}

function fixDouyuAvatar(av: string): string {
  if (!av) {
    return '';
  }
  if (av.startsWith('http://') || av.startsWith('https://')) {
    return av;
  }
  if (av.startsWith('//')) {
    return `https:${av}`;
  }
  return `https://apic.douyucdn.cn/upload/${av}_middle.jpg`;
}

function fixDouyuCover(url: string): string {
  if (!url) {
    return '';
  }
  let res = url.startsWith('//') ? `https:${url}` : url;
  if (res.includes('.douyucdn.cn')) {
    res = res.replace(/\/dy\d+$/, '/webpdy2');
  }
  return res;
}

export class DouyuSite implements LiveSite {
  readonly id: SiteId = 'douyu';
  readonly name: string = '斗鱼直播';

  private readonly did: string = generateDid();
  private cachedEncryption: DouyuEncryption | null = null;
  private cachedCdns: Map<string, string[]> = new Map<string, string[]>();

  private apiHeaders(roomId?: string): Record<string, string> {
    const ref = roomId ? `https://www.douyu.com/${roomId}` : 'https://www.douyu.com/';
    return {
      'Accept': 'application/json, text/plain, */*',
      'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.7',
      'Origin': 'https://www.douyu.com',
      'Referer': ref,
      'User-Agent': DOUYU_UA,
      'Cookie': `dy_did=${this.did}; acf_did=${this.did};`
    };
  }

  static computeH5Auth(
    randStr: string,
    key: string,
    encTime: number,
    isSpecial: number,
    roomId: string,
    tt: string
  ): string {
    let secret = randStr;
    const loops = Math.max(1, Math.min(4096, encTime));
    for (let i = 0; i < loops; i++) {
      secret = md5Hex(secret + key);
    }
    const salt = isSpecial === 1 ? '' : `${roomId}${tt}`;
    return md5Hex(secret + key + salt);
  }

  private async getEncryption(): Promise<DouyuEncryption> {
    const nowSec = Math.floor(Date.now() / 1000);
    if (
      this.cachedEncryption &&
      Date.now() - this.cachedEncryption.fetchedAt < 5 * 60 * 1000 &&
      this.cachedEncryption.expireAt - nowSec > 30
    ) {
      return this.cachedEncryption;
    }
    const resp = await HttpClient.get(
      `https://www.douyu.com/wgapi/livenc/liveweb/websec/getEncryption?did=${encodeURIComponent(this.did)}`,
      this.apiHeaders()
    );
    const root = asRecord(JSON.parse(resp.body) as Object);
    const data = asRecord(root['data']);
    const enc: DouyuEncryption = {
      key: strVal(data, 'key'),
      randStr: strVal(data, 'rand_str'),
      encData: strVal(data, 'enc_data'),
      encTime: numVal(data, 'enc_time', 1),
      expireAt: numVal(data, 'expire_at', nowSec + 300),
      isSpecial: numVal(data, 'is_special', 0),
      fetchedAt: Date.now()
    };
    if (!enc.key || !enc.encData) {
      throw new Error('斗鱼播放签名参数获取失败');
    }
    this.cachedEncryption = enc;
    return enc;
  }

  private async requestH5Play(roomId: string, rate: number, cdn: string): Promise<Record<string, Object>> {
    const enc = await this.getEncryption();
    const tt = String(Math.floor(Date.now() / 1000));
    const auth = DouyuSite.computeH5Auth(enc.randStr, enc.key, enc.encTime, enc.isSpecial, roomId, tt);
    const form = HttpClient.buildQuery({
      'enc_data': enc.encData,
      'tt': tt,
      'did': this.did,
      'auth': auth,
      'cdn': cdn,
      'rate': String(rate),
      'hevc': '0',
      'fa': '0',
      'ive': '0',
      'ver': 'Douyu_new',
      'iar': '0'
    });
    const resp = await HttpClient.postForm(
      `https://www.douyu.com/lapi/live/getH5PlayV1/${encodeURIComponent(roomId)}`,
      form,
      this.apiHeaders(roomId)
    );
    return asRecord(JSON.parse(resp.body) as Object);
  }

  async getRecommendRooms(page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://www.douyu.com/japi/weblist/apinc/allpage/6/${page}`,
      this.apiHeaders()
    );
    const root = asRecord(JSON.parse(resp.body) as Object);
    const data = asRecord(root['data']);
    const rl = asArray(data['rl']);
    const pgcnt = numVal(data, 'pgcnt', 1);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < rl.length; i++) {
      const r = asRecord(rl[i]);
      if (numVal(r, 'type', 1) !== 1) {
        continue;
      }
      const rid = strVal(r, 'rid');
      if (!rid) {
        continue;
      }
      items.push({
        siteId: 'douyu',
        roomId: rid,
        title: strVal(r, 'rn'),
        userName: strVal(r, 'nn'),
        userAvatar: fixDouyuAvatar(strVal(r, 'av')),
        cover: fixDouyuCover(strVal(r, 'rs16') || strVal(r, 'rs1')),
        online: numVal(r, 'ol'),
        areaName: strVal(r, 'c2name'),
        liveStatus: true
      });
    }
    return { hasMore: page < pgcnt, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    const resp = await HttpClient.get('https://m.douyu.com/api/cate/list', {
      'User-Agent': DOUYU_UA
    });
    const root = asRecord(JSON.parse(resp.body) as Object);
    const data = asRecord(root['data']);
    const cate1List = asArray(data['cate1Info']);
    const cate2List = asArray(data['cate2Info']);

    const subMap: Map<string, LiveSubCategory[]> = new Map<string, LiveSubCategory[]>();
    for (let i = 0; i < cate2List.length; i++) {
      const c2 = asRecord(cate2List[i]);
      const pId = strVal(c2, 'cate1Id');
      const arr = subMap.get(pId) ?? [];
      arr.push({
        id: strVal(c2, 'cate2Id'),
        parentId: pId,
        name: strVal(c2, 'cate2Name'),
        pic: strVal(c2, 'icon') || strVal(c2, 'smallIcon') || strVal(c2, 'pic')
      });
      subMap.set(pId, arr);
    }

    const categories: LiveCategory[] = [];
    for (let i = 0; i < cate1List.length; i++) {
      const c1 = asRecord(cate1List[i]);
      const id = strVal(c1, 'cate1Id');
      categories.push({
        id,
        name: strVal(c1, 'cate1Name'),
        children: subMap.get(id) ?? []
      });
    }
    return categories;
  }

  async getCategoryRooms(_parentId: string, areaId: string, page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://www.douyu.com/gapi/rkc/directory/mixList/2_${encodeURIComponent(areaId)}/${page}`,
      this.apiHeaders()
    );
    const root = asRecord(JSON.parse(resp.body) as Object);
    const data = asRecord(root['data']);
    const rl = asArray(data['rl']);
    const pgcnt = numVal(data, 'pgcnt', 1);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < rl.length; i++) {
      const r = asRecord(rl[i]);
      if (numVal(r, 'type', 1) !== 1) {
        continue;
      }
      const rid = strVal(r, 'rid');
      if (!rid) {
        continue;
      }
      items.push({
        siteId: 'douyu',
        roomId: rid,
        title: strVal(r, 'rn'),
        userName: strVal(r, 'nn'),
        userAvatar: fixDouyuAvatar(strVal(r, 'av')),
        cover: fixDouyuCover(strVal(r, 'rs16') || strVal(r, 'rs1')),
        online: numVal(r, 'ol'),
        areaName: strVal(r, 'c2name'),
        liveStatus: true
      });
    }
    return { hasMore: page < pgcnt, items };
  }

  async searchRooms(keyword: string, page: number): Promise<LivePageResult> {
    const headers = this.apiHeaders();
    headers['Referer'] = 'https://www.douyu.com/search/';
    const resp = await HttpClient.get(
      `https://www.douyu.com/japi/search/api/searchShow?kw=${encodeURIComponent(keyword)}&page=${page}&pageSize=24`,
      headers
    );
    const root = asRecord(JSON.parse(resp.body) as Object);
    const data = asRecord(root['data']);
    const list = asArray(data['relateShow']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const r = asRecord(list[i]);
      const rid = strVal(r, 'rid');
      if (!rid) {
        continue;
      }
      const isLive = numVal(r, 'isLive') === 1 && numVal(r, 'roomType') === 0;
      items.push({
        siteId: 'douyu',
        roomId: rid,
        title: strVal(r, 'roomName'),
        userName: strVal(r, 'nickName'),
        userAvatar: fixDouyuAvatar(strVal(r, 'avatar')),
        cover: fixDouyuCover(strVal(r, 'roomSrc')),
        online: numVal(r, 'hot'),
        areaName: strVal(r, 'cateName'),
        liveStatus: isLive
      });
    }
    return { hasMore: items.length >= 20, items };
  }

  private async resolveRealRoomId(roomId: string): Promise<string> {
    if (/^\d+$/.test(roomId)) {
      return roomId;
    }
    try {
      const resp = await HttpClient.get(`https://www.douyu.com/${encodeURIComponent(roomId)}`, {
        'User-Agent': DOUYU_UA
      });
      const m = resp.body.match(/window\.room_id\s*=\s*(\d+)/);
      if (m && m[1]) {
        return m[1];
      }
    } catch (_e) {
      // keep raw
    }
    return roomId;
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const rid = await this.resolveRealRoomId(roomId);
    const resp = await HttpClient.get(`https://www.douyu.com/betard/${encodeURIComponent(rid)}`, {
      'User-Agent': DOUYU_BETARD_UA,
      'Referer': `https://www.douyu.com/${rid}`
    });
    let parsed: Object = JSON.parse(resp.body) as Object;
    if (typeof parsed === 'string') {
      parsed = JSON.parse(parsed) as Object;
    }
    const root = asRecord(parsed);
    const room = asRecord(root['room']);
    const biz = asRecord(room['room_biz_all']);
    const realId = strVal(room, 'room_id') || rid;
    const title = strVal(room, 'room_name') || `斗鱼直播间 ${realId}`;
    const videoLoop = numVal(room, 'videoLoop') === 1;
    const showStatus = numVal(room, 'show_status') === 1;
    const isLive = showStatus && !videoLoop && !title.startsWith('【回放】');

    return {
      siteId: 'douyu',
      roomId,
      realRoomId: realId,
      title,
      userName: strVal(room, 'owner_name') || '主播',
      userAvatar: fixDouyuAvatar(strVal(room, 'owner_avatar')),
      cover: fixDouyuCover(strVal(room, 'room_pic')),
      online: numVal(biz, 'hot'),
      areaName: strVal(room, 'second_lvl_name'),
      introduction: strVal(room, 'show_details'),
      notice: '',
      liveStatus: isLive,
      isRecord: videoLoop,
      url: `https://www.douyu.com/${realId}`,
      danmakuToken: '',
      danmakuExtra: { 'rid': realId },
      headers: {
        'User-Agent': DOUYU_UA,
        'Origin': 'https://www.douyu.com',
        'Referer': `https://www.douyu.com/${realId}`
      }
    };
  }

  async getPlayQualities(detail: LiveRoomDetail): Promise<LivePlayQuality[]> {
    const root = await this.requestH5Play(detail.realRoomId, -1, '');
    const data = asRecord(root['data']);
    const multirates = asArray(data['multirates']);
    const cdnsWithName = asArray(data['cdnsWithName']);
    const cdns: string[] = [];
    const scdns: string[] = [];

    for (let i = 0; i < cdnsWithName.length; i++) {
      const c = strVal(asRecord(cdnsWithName[i]), 'cdn');
      if (!c) {
        continue;
      }
      if (c.startsWith('scdn')) {
        scdns.push(c);
      } else {
        cdns.push(c);
      }
    }
    const defaultCdn = strVal(data, 'rtmp_cdn');
    if (defaultCdn && !cdns.includes(defaultCdn) && !scdns.includes(defaultCdn)) {
      cdns.unshift(defaultCdn);
    }
    const mergedCdns = cdns.concat(scdns);
    this.cachedCdns.set(detail.realRoomId, mergedCdns.length > 0 ? mergedCdns : ['']);

    const qualities: LivePlayQuality[] = [];
    for (let i = 0; i < multirates.length; i++) {
      const mr = asRecord(multirates[i]);
      const rate = numVal(mr, 'rate');
      const name = strVal(mr, 'name') || (rate === 0 ? '原画' : `画质 ${rate}`);
      qualities.push({
        quality: name,
        sortOrder: rate === 0 ? 10000 : 10000 - rate,
        code: String(rate),
        extra: ''
      });
    }
    if (qualities.length === 0) {
      qualities.push({ quality: '原画', sortOrder: 10000, code: '0', extra: '' });
    }
    return qualities;
  }

  async getPlayUrls(detail: LiveRoomDetail, quality: LivePlayQuality): Promise<LivePlayLine[]> {
    const rate = Number(quality.code || '0');
    const cdns = this.cachedCdns.get(detail.realRoomId) ?? [''];
    const targetCdns = cdns.slice(0, 3);
    const lines: LivePlayLine[] = [];

    for (let i = 0; i < targetCdns.length; i++) {
      const cdn = targetCdns[i];
      try {
        const root = await this.requestH5Play(detail.realRoomId, isNaN(rate) ? 0 : rate, cdn);
        const data = asRecord(root['data']);
        const rtmpUrl = strVal(data, 'rtmp_url') || strVal(data, 'flv_url');
        const rtmpLive = strVal(data, 'rtmp_live');
        let fullUrl = '';
        if (rtmpLive.startsWith('http://') || rtmpLive.startsWith('https://')) {
          fullUrl = rtmpLive;
        } else if (rtmpUrl && rtmpLive) {
          fullUrl = rtmpUrl.endsWith('/') ? `${rtmpUrl}${rtmpLive}` : `${rtmpUrl}/${rtmpLive}`;
        } else {
          fullUrl = strVal(data, 'player_1') || strVal(data, 'stream_url') || strVal(data, 'url');
        }
        if (fullUrl) {
          const isHls = fullUrl.toLowerCase().includes('.m3u8');
          lines.push({
            lineName: `${cdn || '默认线路'} (${isHls ? 'HLS' : 'FLV'})`,
            url: fullUrl,
            format: isHls ? 'hls' : 'flv',
            headers: detail.headers
          });
        }
      } catch (_e) {
        // continue trying next CDN
      }
    }
    return lines;
  }
}
