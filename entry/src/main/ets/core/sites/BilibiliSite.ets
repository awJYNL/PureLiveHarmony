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
import { LocalStoreService } from '../store/LocalStoreService';
import { LiveSite } from './LiveSite';

interface WbiKeys {
  imgKey: string;
  subKey: string;
  fetchedAt: number;
}

const BILI_UA: string =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36';

const WBI_MIXIN_TABLE: number[] = [
  46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
  27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
  37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
  22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52
];

function stripEmTags(text: string): string {
  return text.replace(/<em[^>]*>/gi, '').replace(/<\/em>/gi, '');
}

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
  if (u.startsWith('http://')) {
    return `https://${u.substring(7)}`;
  }
  return u;
}

export class BilibiliSite implements LiveSite {
  readonly id: SiteId = 'bilibili';
  readonly name: string = '哔哩哔哩';

  private guestBuvidCookie: string = '';
  private guestBuvid3: string = '';
  private wbiKeys: WbiKeys | null = null;

  private async getCookieHeader(): Promise<string> {
    const userCookie = LocalStoreService.getInstance().getSettings().bilibiliCookie.trim();
    if (userCookie.includes('buvid3=')) {
      const m = userCookie.match(/buvid3=([^;]+)/);
      if (m && m[1]) {
        this.guestBuvid3 = m[1];
      }
      return userCookie;
    }
    if (!this.guestBuvidCookie) {
      try {
        const resp = await HttpClient.get('https://api.bilibili.com/x/frontend/finger/spi', {
          'User-Agent': BILI_UA,
          'Referer': 'https://live.bilibili.com/'
        });
        const root = asRecord(JSON.parse(resp.body) as Object);
        const data = asRecord(root['data']);
        const b3 = strVal(data, 'b_3');
        const b4 = strVal(data, 'b_4');
        if (b3) {
          this.guestBuvid3 = b3;
          this.guestBuvidCookie = `buvid3=${b3}; buvid4=${b4}`;
        }
      } catch (_e) {
        // ignore guest cookie failure
      }
    }
    if (userCookie && this.guestBuvidCookie) {
      return `${userCookie}; ${this.guestBuvidCookie}`;
    }
    return userCookie || this.guestBuvidCookie;
  }

  private async getApiHeaders(): Promise<Record<string, string>> {
    const headers: Record<string, string> = {
      'User-Agent': BILI_UA,
      'Referer': 'https://live.bilibili.com/',
      'Origin': 'https://live.bilibili.com'
    };
    const cookie = await this.getCookieHeader();
    if (cookie) {
      headers['Cookie'] = cookie;
    }
    return headers;
  }

  private async getWbiKeys(): Promise<WbiKeys | null> {
    const now = Date.now();
    if (this.wbiKeys && now - this.wbiKeys.fetchedAt < 6 * 3600 * 1000) {
      return this.wbiKeys;
    }
    try {
      const headers = await this.getApiHeaders();
      const resp = await HttpClient.get('https://api.bilibili.com/x/web-interface/nav', headers);
      const root = asRecord(JSON.parse(resp.body) as Object);
      const data = asRecord(root['data']);
      const wbiImg = asRecord(data['wbi_img']);
      const imgUrl = strVal(wbiImg, 'img_url');
      const subUrl = strVal(wbiImg, 'sub_url');
      const imgKey = this.extractKeyStem(imgUrl);
      const subKey = this.extractKeyStem(subUrl);
      if (imgKey && subKey) {
        this.wbiKeys = { imgKey, subKey, fetchedAt: now };
        return this.wbiKeys;
      }
    } catch (_e) {
      // ignore
    }
    return this.wbiKeys;
  }

  private extractKeyStem(url: string): string {
    if (!url) {
      return '';
    }
    const lastSlash = url.lastIndexOf('/');
    const file = lastSlash >= 0 ? url.substring(lastSlash + 1) : url;
    const dot = file.lastIndexOf('.');
    return dot > 0 ? file.substring(0, dot) : file;
  }

  static signWbiQuery(params: Record<string, string>, imgKey: string, subKey: string, wtsSec?: number): string {
    const origin = imgKey + subKey;
    let mixin = '';
    for (let i = 0; i < WBI_MIXIN_TABLE.length; i++) {
      const idx = WBI_MIXIN_TABLE[i];
      if (idx < origin.length) {
        mixin += origin.charAt(idx);
      }
    }
    const mixinKey = mixin.substring(0, 32);
    const merged: Record<string, string> = {};
    const srcKeys = Object.keys(params);
    for (let i = 0; i < srcKeys.length; i++) {
      merged[srcKeys[i]] = params[srcKeys[i]];
    }
    merged['wts'] = String(wtsSec ?? Math.floor(Date.now() / 1000));
    const keys = Object.keys(merged).sort();
    const parts: string[] = [];
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      const cleaned = merged[k].replace(/[!'()*]/g, '');
      parts.push(`${encodeURIComponent(k)}=${encodeURIComponent(cleaned)}`);
    }
    const query = parts.join('&');
    const wRid = md5Hex(query + mixinKey);
    return `${query}&w_rid=${wRid}`;
  }

  private async wbiGetJson(baseUrl: string, params: Record<string, string>): Promise<Record<string, Object>> {
    const headers = await this.getApiHeaders();
    const keys = await this.getWbiKeys();
    const query = keys
      ? BilibiliSite.signWbiQuery(params, keys.imgKey, keys.subKey)
      : HttpClient.buildQuery(params);
    const resp = await HttpClient.get(`${baseUrl}?${query}`, headers);
    return asRecord(JSON.parse(resp.body) as Object);
  }

  private parseRoomItem(raw: Record<string, Object>): LiveRoomItem {
    const roomId = strVal(raw, 'roomid') || strVal(raw, 'room_id');
    const cover = fixUrl(strVal(raw, 'keyframe') || strVal(raw, 'cover') || strVal(raw, 'user_cover'));
    const avatar = fixUrl(strVal(raw, 'face') || strVal(raw, 'uface'));
    const watchedShow = asRecord(raw['watched_show']);
    let online = numVal(raw, 'online');
    if (online <= 0 && watchedShow['num'] !== undefined) {
      online = numVal(watchedShow, 'num');
    }
    return {
      siteId: 'bilibili',
      roomId,
      title: stripEmTags(strVal(raw, 'title')),
      userName: stripEmTags(strVal(raw, 'uname')),
      userAvatar: avatar,
      cover: cover ? (cover.includes('@') ? cover : `${cover}@400w.jpg`) : '',
      online,
      areaName: strVal(raw, 'area_v2_name') || strVal(raw, 'area_name') || strVal(raw, 'cate_name'),
      liveStatus: true
    };
  }

  async getRecommendRooms(page: number): Promise<LivePageResult> {
    const headers = await this.getApiHeaders();
    const primaryUrl =
      `https://api.live.bilibili.com/room/v1/Area/getListByAreaID?areaId=0&parent_area_id=0&sort=online&pageSize=30&page=${page}`;
    try {
      const resp = await HttpClient.get(primaryUrl, headers);
      const root = asRecord(JSON.parse(resp.body) as Object);
      const list = asArray(root['data']);
      if (list.length > 0) {
        const items: LiveRoomItem[] = [];
        for (let i = 0; i < list.length; i++) {
          const item = this.parseRoomItem(asRecord(list[i]));
          if (item.roomId) {
            items.push(item);
          }
        }
        return { hasMore: items.length >= 20, items };
      }
    } catch (_e) {
      // fall through to backup
    }

    const fallbackUrl =
      `https://api.live.bilibili.com/xlive/web-interface/v1/webMain/getMoreRecList?platform=web&page=${page}`;
    const resp = await HttpClient.get(fallbackUrl, headers);
    const root = asRecord(JSON.parse(resp.body) as Object);
    const data = asRecord(root['data']);
    const list = asArray(data['recommend_room_list']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const item = this.parseRoomItem(asRecord(list[i]));
      if (item.roomId) {
        items.push(item);
      }
    }
    return { hasMore: items.length >= 10, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    const headers = await this.getApiHeaders();
    const resp = await HttpClient.get(
      'https://api.live.bilibili.com/room/v1/Area/getList?need_entrance=1&parent_id=0',
      headers
    );
    const root = asRecord(JSON.parse(resp.body) as Object);
    const data = asArray(root['data']);
    const categories: LiveCategory[] = [];
    for (let i = 0; i < data.length; i++) {
      const cat = asRecord(data[i]);
      const id = strVal(cat, 'id');
      const name = strVal(cat, 'name');
      const rawChildren = asArray(cat['list']);
      const children: LiveSubCategory[] = [];
      for (let j = 0; j < rawChildren.length; j++) {
        const sub = asRecord(rawChildren[j]);
        const pic = fixUrl(strVal(sub, 'pic'));
        children.push({
          id: strVal(sub, 'id'),
          parentId: strVal(sub, 'parent_id') || id,
          name: strVal(sub, 'name'),
          pic: pic ? `${pic}@100w.png` : ''
        });
      }
      categories.push({ id, name, children });
    }
    return categories;
  }

  async getCategoryRooms(parentId: string, areaId: string, page: number): Promise<LivePageResult> {
    const headers = await this.getApiHeaders();
    const url =
      `https://api.live.bilibili.com/room/v1/area/getRoomList?platform=web&parent_area_id=${encodeURIComponent(parentId)}&area_id=${encodeURIComponent(areaId)}&sort_type=online&page=${page}&page_size=30`;
    const resp = await HttpClient.get(url, headers);
    const root = asRecord(JSON.parse(resp.body) as Object);
    const rawData = root['data'];
    const list = Array.isArray(rawData) ? asArray(rawData) : asArray(asRecord(rawData)['list']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const item = this.parseRoomItem(asRecord(list[i]));
      if (item.roomId) {
        items.push(item);
      }
    }
    return { hasMore: items.length >= 20, items };
  }

  async searchRooms(keyword: string, page: number): Promise<LivePageResult> {
    const headers = await this.getApiHeaders();
    const url =
      `https://api.bilibili.com/x/web-interface/search/type?context=&search_type=live&cover_type=user_cover&order=&keyword=${encodeURIComponent(keyword)}&category_id=&highlight=0&single_column=0&page=${page}&page_size=24`;
    const resp = await HttpClient.get(url, headers);
    const root = asRecord(JSON.parse(resp.body) as Object);
    const data = asRecord(root['data']);
    const result = asRecord(data['result']);
    const liveRooms = asArray(result['live_room']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < liveRooms.length; i++) {
      const raw = asRecord(liveRooms[i]);
      const item = this.parseRoomItem(raw);
      item.liveStatus = numVal(raw, 'live_status', 1) === 1;
      if (item.roomId) {
        items.push(item);
      }
    }
    return { hasMore: items.length >= 15, items };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const root = await this.wbiGetJson(
      'https://api.live.bilibili.com/xlive/web-room/v1/index/getInfoByRoom',
      { 'room_id': roomId }
    );
    const data = asRecord(root['data']);
    const roomInfo = asRecord(data['room_info']);
    const anchorInfo = asRecord(data['anchor_info']);
    const baseInfo = asRecord(anchorInfo['base_info']);
    const newsInfo = asRecord(data['news_info']);

    const longId = strVal(roomInfo, 'room_id') || roomId;
    const liveStatusNum = numVal(roomInfo, 'live_status');
    const cookie = await this.getCookieHeader();

    let danmakuToken = '';
    let danmakuHost = 'broadcastlv.chat.bilibili.com';
    try {
      const dmRoot = await this.wbiGetJson(
        'https://api.live.bilibili.com/xlive/web-room/v1/index/getDanmuInfo',
        { 'id': longId, 'type': '0' }
      );
      const dmData = asRecord(dmRoot['data']);
      danmakuToken = strVal(dmData, 'token');
      const hostList = asArray(dmData['host_list']);
      if (hostList.length > 0) {
        const firstHost = asRecord(hostList[0]);
        const h = strVal(firstHost, 'host');
        const port = numVal(firstHost, 'wss_port', 443);
        if (h) {
          danmakuHost = port === 443 ? h : `${h}:${port}`;
        }
      }
    } catch (_e) {
      // danmaku info optional if blocked
    }

    const mediaHeaders: Record<string, string> = {
      'User-Agent': BILI_UA,
      'Origin': 'https://live.bilibili.com',
      'Referer': `https://live.bilibili.com/${longId}`
    };
    if (cookie) {
      mediaHeaders['Cookie'] = cookie;
    }

    return {
      siteId: 'bilibili',
      roomId,
      realRoomId: longId,
      title: strVal(roomInfo, 'title') || `B站直播间 ${roomId}`,
      userName: strVal(baseInfo, 'uname') || '主播',
      userAvatar: fixUrl(strVal(baseInfo, 'face')),
      cover: fixUrl(strVal(roomInfo, 'cover') || strVal(roomInfo, 'keyframe')),
      online: numVal(roomInfo, 'online'),
      areaName: strVal(roomInfo, 'area_name'),
      introduction: strVal(roomInfo, 'description'),
      notice: strVal(newsInfo, 'content'),
      liveStatus: liveStatusNum === 1,
      isRecord: liveStatusNum === 2,
      url: `https://live.bilibili.com/${longId}`,
      danmakuToken,
      danmakuExtra: {
        'host': danmakuHost,
        'buvid3': this.guestBuvid3,
        'cookie': cookie
      },
      headers: mediaHeaders
    };
  }

  async getPlayQualities(detail: LiveRoomDetail): Promise<LivePlayQuality[]> {
    const headers = await this.getApiHeaders();
    const url =
      `https://api.live.bilibili.com/xlive/web-room/v2/index/getRoomPlayInfo?room_id=${encodeURIComponent(detail.realRoomId)}&protocol=0,1&format=0,1,2&codec=0,1&qn=10000&platform=web&ptype=8&dolby=5&panorama=1&no_playurl=0`;
    const resp = await HttpClient.get(url, headers);
    const root = asRecord(JSON.parse(resp.body) as Object);
    const data = asRecord(root['data']);
    const playurlInfo = asRecord(data['playurl_info']);
    const playurl = asRecord(playurlInfo['playurl']);

    const descMap: Map<number, string> = new Map<number, string>();
    const qnDescs = asArray(playurl['g_qn_desc']);
    for (let i = 0; i < qnDescs.length; i++) {
      const item = asRecord(qnDescs[i]);
      descMap.set(numVal(item, 'qn'), strVal(item, 'desc'));
    }

    const qnSet: Set<number> = new Set<number>();
    const streams = asArray(playurl['stream']);
    for (let i = 0; i < streams.length; i++) {
      const formats = asArray(asRecord(streams[i])['format']);
      for (let j = 0; j < formats.length; j++) {
        const codecs = asArray(asRecord(formats[j])['codec']);
        for (let k = 0; k < codecs.length; k++) {
          const codec = asRecord(codecs[k]);
          const curQn = numVal(codec, 'current_qn');
          if (curQn > 0) {
            qnSet.add(curQn);
          }
          const acceptQns = asArray(codec['accept_qn']);
          for (let m = 0; m < acceptQns.length; m++) {
            const q = Number(acceptQns[m]);
            if (!isNaN(q) && q > 0) {
              qnSet.add(q);
            }
          }
        }
      }
    }

    const qualities: LivePlayQuality[] = [];
    qnSet.forEach((qn: number) => {
      qualities.push({
        quality: descMap.get(qn) ?? `画质 ${qn}`,
        sortOrder: qn,
        code: String(qn),
        extra: ''
      });
    });
    qualities.sort((a: LivePlayQuality, b: LivePlayQuality) => b.sortOrder - a.sortOrder);
    if (qualities.length === 0) {
      qualities.push({ quality: '原画', sortOrder: 10000, code: '10000', extra: '' });
    }
    return qualities;
  }

  async getPlayUrls(detail: LiveRoomDetail, quality: LivePlayQuality): Promise<LivePlayLine[]> {
    const headers = await this.getApiHeaders();
    const qn = quality.code || '10000';
    const url =
      `https://api.live.bilibili.com/xlive/web-room/v2/index/getRoomPlayInfo?room_id=${encodeURIComponent(detail.realRoomId)}&protocol=0,1&format=0,1,2&codec=0,1&qn=${encodeURIComponent(qn)}&platform=web&ptype=8&dolby=5&panorama=1&no_playurl=0`;
    const resp = await HttpClient.get(url, headers);
    const root = asRecord(JSON.parse(resp.body) as Object);
    const data = asRecord(root['data']);
    const playurlInfo = asRecord(data['playurl_info']);
    const playurl = asRecord(playurlInfo['playurl']);
    const streams = asArray(playurl['stream']);

    const lines: LivePlayLine[] = [];
    let lineIdx = 1;
    for (let i = 0; i < streams.length; i++) {
      const stream = asRecord(streams[i]);
      const protocolName = strVal(stream, 'protocol_name');
      const formats = asArray(stream['format']);
      for (let j = 0; j < formats.length; j++) {
        const fmt = asRecord(formats[j]);
        const formatName = strVal(fmt, 'format_name');
        const codecs = asArray(fmt['codec']);
        for (let k = 0; k < codecs.length; k++) {
          const codec = asRecord(codecs[k]);
          const codecName = strVal(codec, 'codec_name');
          const baseUrl = strVal(codec, 'base_url');
          const urlInfos = asArray(codec['url_info']);
          for (let m = 0; m < urlInfos.length; m++) {
            const info = asRecord(urlInfos[m]);
            const host = strVal(info, 'host');
            const extra = strVal(info, 'extra');
            if (!host || !baseUrl) {
              continue;
            }
            const fullUrl = `${host}${baseUrl}${extra}`;
            const isHls = protocolName === 'http_hls' || fullUrl.includes('.m3u8');
            const isMcdn = host.includes('mcdn');
            const tag = isHls ? (formatName === 'fmp4' ? 'HLS-fMP4' : 'HLS') : 'FLV';
            lines.push({
              lineName: `${tag} 线路${lineIdx++}${codecName ? ` (${codecName})` : ''}${isMcdn ? ' [MCDN]' : ''}`,
              url: fullUrl,
              format: isHls ? 'hls' : 'flv',
              headers: detail.headers
            });
          }
        }
      }
    }
    return lines;
  }
}
