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
import { DouyinSigner } from './DouyinSign';
import { LiveSite } from './LiveSite';

export const DOUYIN_UA: string =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36';

interface DouyinQualityEntry {
  sdkKey: string;
  label: string;
  sortOrder: number;
  hlsUrl: string;
  flvUrl: string;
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

function firstUrl(obj: Record<string, Object>): string {
  const list = asArray(obj['url_list']);
  if (list.length > 0 && typeof list[0] === 'string') {
    return list[0] as string;
  }
  return '';
}

function qualityLabelForSdkKey(key: string): string {
  const upper = key.toUpperCase();
  if (upper === 'ORIGIN' || upper === 'ORIGION') {
    return '原画';
  }
  if (upper === 'FULL_HD1' || upper === 'UHD') {
    return '蓝光';
  }
  if (upper === 'HD1' || upper === 'HD') {
    return '超清';
  }
  if (upper === 'SD2' || upper === 'SD') {
    return '高清';
  }
  if (upper === 'SD1' || upper === 'LD') {
    return '标清';
  }
  return key;
}

function qualityOrderForSdkKey(key: string): number {
  const upper = key.toUpperCase();
  if (upper === 'ORIGIN' || upper === 'ORIGION') {
    return 100;
  }
  if (upper === 'FULL_HD1' || upper === 'UHD') {
    return 80;
  }
  if (upper === 'HD1' || upper === 'HD') {
    return 60;
  }
  if (upper === 'SD2' || upper === 'SD') {
    return 40;
  }
  if (upper === 'SD1' || upper === 'LD') {
    return 20;
  }
  return 10;
}

export class DouyinSite implements LiveSite {
  readonly id: SiteId = 'douyin';
  readonly name: string = '抖音直播';

  private readonly signer: DouyinSigner = new DouyinSigner(DOUYIN_UA);
  private anonymousCookie: string = '';
  private roomStreamCache: Map<string, DouyinQualityEntry[]> = new Map<string, DouyinQualityEntry[]>();

  private async ensureCookie(): Promise<string> {
    const userCookie = LocalStoreService.getInstance().getSettings().douyinCookie.trim();
    if (userCookie.includes('ttwid=')) {
      return userCookie;
    }
    if (!this.anonymousCookie) {
      try {
        const resp = await HttpClient.get('https://live.douyin.com/?from_nav=1', {
          'User-Agent': DOUYIN_UA,
          'Referer': 'https://live.douyin.com/'
        });
        const ttwid = HttpClient.extractCookieValue(resp.setCookies, 'ttwid');
        const uifid = HttpClient.extractCookieValue(resp.setCookies, 'UIFID_TEMP');
        const parts: string[] = [];
        if (ttwid) {
          parts.push(`ttwid=${ttwid}`);
        }
        if (uifid) {
          parts.push(`UIFID_TEMP=${uifid}`);
        }
        if (parts.length > 0) {
          this.anonymousCookie = parts.join('; ');
        }
      } catch (_e) {
        // continue without cookie
      }
    }
    if (userCookie && this.anonymousCookie) {
      return `${userCookie}; ${this.anonymousCookie}`;
    }
    return userCookie || this.anonymousCookie;
  }

  private async apiHeaders(referer: string = 'https://live.douyin.com/'): Promise<Record<string, string>> {
    const headers: Record<string, string> = {
      'User-Agent': DOUYIN_UA,
      'Referer': referer,
      'Origin': 'https://live.douyin.com'
    };
    const cookie = await this.ensureCookie();
    if (cookie) {
      headers['Cookie'] = cookie;
    }
    return headers;
  }

  private buildSignedUrl(baseUrl: string, params: Record<string, string>): string {
    const all: Record<string, string> = {};
    const keys = Object.keys(params);
    for (let i = 0; i < keys.length; i++) {
      all[keys[i]] = params[keys[i]];
    }
    all['aid'] = '6383';
    all['compress'] = 'gzip';
    all['device_platform'] = 'web';
    all['browser_language'] = 'zh-CN';
    all['browser_platform'] = 'Win32';
    all['browser_name'] = 'Edge';
    all['browser_version'] = '125.0.0.0';
    if (!all['msToken']) {
      all['msToken'] = DouyinSigner.generateMsToken();
    }
    const query = HttpClient.buildQuery(all);
    const aBogus = this.signer.aBogus(query);
    return `${baseUrl}?${query}&a_bogus=${aBogus}`;
  }

  private parseRoomObject(itemObj: Record<string, Object>, fallbackWebRid: string = ''): LiveRoomItem | null {
    let room = asRecord(itemObj['room']);
    if (!room['title'] && !room['owner']) {
      const innerData = itemObj['data'];
      if (typeof innerData === 'string') {
        try {
          room = asRecord(JSON.parse(innerData) as Object);
        } catch (_e) {
          room = itemObj;
        }
      } else if (innerData && typeof innerData === 'object') {
        room = asRecord(innerData);
      } else {
        room = itemObj;
      }
    }
    const owner = asRecord(room['owner']);
    const webRid =
      strVal(itemObj, 'web_rid') ||
      strVal(room, 'web_rid') ||
      strVal(owner, 'web_rid') ||
      fallbackWebRid ||
      strVal(room, 'id_str');
    if (!webRid) {
      return null;
    }
    const cover = firstUrl(asRecord(room['cover']));
    const avatar = firstUrl(asRecord(owner['avatar_thumb']));
    const viewStats = asRecord(room['room_view_stats']);
    const stats = asRecord(room['stats']);
    const online =
      numVal(viewStats, 'display_value') ||
      numVal(room, 'user_count') ||
      numVal(stats, 'user_count_str');
    return {
      siteId: 'douyin',
      roomId: webRid,
      title: strVal(room, 'title') || strVal(owner, 'nickname') || `抖音直播 ${webRid}`,
      userName: strVal(owner, 'nickname') || '抖音主播',
      userAvatar: avatar,
      cover,
      online,
      areaName: strVal(itemObj, 'tag_name') || strVal(room, 'tag_name') || '抖音直播',
      liveStatus: numVal(room, 'status', 2) === 2
    };
  }

  async getRecommendRooms(_page: number): Promise<LivePageResult> {
    const headers = await this.apiHeaders();
    const url =
      'https://live.douyin.com/webcast/feed/?aid=6383&app_name=douyin_web&need_map=1&is_draw=1&inner_from_drawer=0&enter_source=web_homepage_hot_web_live_card&source_key=web_homepage_hot_web_live_card';
    const resp = await HttpClient.get(url, headers);
    const root = asRecord(JSON.parse(resp.body) as Object);
    const rawData = root['data'];
    const list = Array.isArray(rawData) ? asArray(rawData) : asArray(asRecord(rawData)['data']);
    const items: LiveRoomItem[] = [];
    const seen = new Set<string>();
    for (let i = 0; i < list.length; i++) {
      const parsed = this.parseRoomObject(asRecord(list[i]));
      if (parsed && !seen.has(parsed.roomId)) {
        seen.add(parsed.roomId);
        items.push(parsed);
      }
    }
    return { hasMore: items.length > 0, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    // Built-in core partitions matching Douyin live web navigation, ensuring fast reliable browsing
    const defaults: LiveCategory[] = [
      {
        id: '1',
        name: '游戏',
        children: [
          { id: '1,4', parentId: '1', name: '热门游戏', pic: '' },
          { id: '2,4', parentId: '1', name: '英雄联盟', pic: '' },
          { id: '3,4', parentId: '1', name: '王者荣耀', pic: '' },
          { id: '4,4', parentId: '1', name: '和平精英', pic: '' },
          { id: '5,4', parentId: '1', name: '无畏契约', pic: '' }
        ]
      },
      {
        id: '2',
        name: '娱乐',
        children: [
          { id: '720,1', parentId: '2', name: '热门娱乐', pic: '' },
          { id: '4,1', parentId: '2', name: '音乐', pic: '' },
          { id: '5,1', parentId: '2', name: '舞蹈', pic: '' }
        ]
      }
    ];
    try {
      const resp = await HttpClient.get('https://live.douyin.com/?from_nav=1', await this.apiHeaders());
      const m = resp.body.match(/"categoryData":(\[[\s\S]*?\]),"pathname"/);
      if (m && m[1]) {
        const unescaped = m[1].replace(/\\"/g, '"');
        const arr = asArray(JSON.parse(unescaped) as Object);
        const parsedCats: LiveCategory[] = [];
        for (let i = 0; i < arr.length; i++) {
          const item = asRecord(arr[i]);
          const part = asRecord(item['partition']);
          const id = strVal(part, 'id_str');
          const title = strVal(part, 'title');
          const subs = asArray(item['sub_partition']);
          const children: LiveSubCategory[] = [];
          for (let j = 0; j < subs.length; j++) {
            const subObj = asRecord(subs[j]);
            const subPart = asRecord(subObj['partition']);
            const sid = strVal(subPart, 'id_str');
            const stype = strVal(subPart, 'type') || '4';
            const stitle = strVal(subPart, 'title');
            if (sid && stitle) {
              children.push({
                id: `${sid},${stype}`,
                parentId: id,
                name: stitle,
                pic: ''
              });
            }
          }
          if (id && title && children.length > 0) {
            parsedCats.push({ id, name: title, children });
          }
        }
        if (parsedCats.length > 0) {
          return parsedCats;
        }
      }
    } catch (_e) {
      // use defaults
    }
    return defaults;
  }

  async getCategoryRooms(_parentId: string, areaId: string, page: number): Promise<LivePageResult> {
    const parts = areaId.split(',');
    const partition = parts[0] || areaId;
    const partitionType = parts.length > 1 ? parts[1] : '4';
    const offset = (page - 1) * 15;
    const params: Record<string, string> = {
      'app_name': 'douyin_web',
      'live_id': '1',
      'language': 'zh-CN',
      'enter_from': 'link_share',
      'cookie_enabled': 'true',
      'screen_width': '1920',
      'screen_height': '1080',
      'count': '15',
      'offset': String(offset),
      'partition': partition,
      'partition_type': partitionType,
      'req_from': '2'
    };
    const headers = await this.apiHeaders();
    const signedUrl = this.buildSignedUrl('https://live.douyin.com/webcast/web/partition/detail/room/v2/', params);
    let body = '';
    try {
      const resp = await HttpClient.get(signedUrl, headers);
      body = resp.body;
    } catch (_e) {
      body = '';
    }
    if (!body || body.includes('bdturing-verify')) {
      const fallbackUrl =
        `https://webcast.amemv.com/webcast/web/partition/detail/room/v2/?${HttpClient.buildQuery(params)}`;
      const resp2 = await HttpClient.get(fallbackUrl, headers);
      body = resp2.body;
    }
    const root = asRecord(JSON.parse(body) as Object);
    const data = asRecord(root['data']);
    const list = asArray(data['data']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const parsed = this.parseRoomObject(asRecord(list[i]));
      if (parsed) {
        items.push(parsed);
      }
    }
    return { hasMore: items.length >= 10, items };
  }

  async searchRooms(keyword: string, page: number): Promise<LivePageResult> {
    const headers = await this.apiHeaders();
    // Anonymous partition search fallback (works reliably without login)
    try {
      const resp = await HttpClient.get(
        `https://live.douyin.com/webcast/web/partition/search/?keyword=${encodeURIComponent(keyword)}&aid=6383`,
        headers
      );
      const root = asRecord(JSON.parse(resp.body) as Object);
      const data = asRecord(root['data']);
      const results = asArray(data['SearchResult']);
      const items: LiveRoomItem[] = [];
      const seen = new Set<string>();
      for (let i = 0; i < Math.min(2, results.length); i++) {
        const sr = asRecord(results[i]);
        const pid = strVal(sr, 'id_str') || strVal(sr, 'partition_id');
        const ptype = strVal(sr, 'type') || '4';
        if (pid) {
          const partRes = await this.getCategoryRooms('', `${pid},${ptype}`, page);
          for (let j = 0; j < partRes.items.length; j++) {
            const room = partRes.items[j];
            if (!seen.has(room.roomId)) {
              seen.add(room.roomId);
              items.push(room);
            }
          }
        }
      }
      if (items.length > 0) {
        return { hasMore: false, items };
      }
    } catch (_e) {
      // ignore
    }

    // If user entered a numeric Douyin web_rid directly, resolve it directly
    if (/^\d{5,20}$/.test(keyword.trim())) {
      try {
        const detail = await this.getRoomDetail(keyword.trim());
        return {
          hasMore: false,
          items: [
            {
              siteId: 'douyin',
              roomId: detail.roomId,
              title: detail.title,
              userName: detail.userName,
              userAvatar: detail.userAvatar,
              cover: detail.cover,
              online: detail.online,
              areaName: detail.areaName,
              liveStatus: detail.liveStatus
            }
          ]
        };
      } catch (_e) {
        // ignore
      }
    }
    return { hasMore: false, items: [] };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const cleanId = roomId.trim();
    const headers = await this.apiHeaders(`https://live.douyin.com/${cleanId}`);
    let roomObj: Record<string, Object> = {};
    let ownerObj: Record<string, Object> = {};
    let isLive = false;

    if (cleanId.length >= 17 && /^\d+$/.test(cleanId)) {
      const reflowResp = await HttpClient.get(
        `https://webcast.amemv.com/webcast/room/reflow/info/?type_id=0&live_id=1&room_id=${encodeURIComponent(cleanId)}&sec_user_id=&version_code=99.99.99&app_id=6383`,
        headers
      );
      const root = asRecord(JSON.parse(reflowResp.body) as Object);
      const data = asRecord(root['data']);
      roomObj = asRecord(data['room']);
      ownerObj = asRecord(roomObj['owner']);
      isLive = numVal(roomObj, 'status') === 2;
    } else {
      const enterUrl = this.buildSignedUrl('https://live.douyin.com/webcast/room/web/enter/', {
        'app_name': 'douyin_web',
        'enter_from': 'web_live',
        'live_id': '1',
        'web_rid': cleanId,
        'is_need_double_stream': 'false'
      });
      const resp = await HttpClient.get(enterUrl, headers);
      const root = asRecord(JSON.parse(resp.body) as Object);
      const data = asRecord(root['data']);
      const list = asArray(data['data']);
      if (list.length > 0) {
        roomObj = asRecord(list[0]);
      }
      ownerObj = asRecord(roomObj['owner']);
      if (!ownerObj['nickname']) {
        ownerObj = asRecord(data['user']);
      }
      isLive = numVal(roomObj, 'status') === 2 && numVal(data, 'room_status', 0) === 0;
    }

    const realRoomId = strVal(roomObj, 'id_str') || strVal(roomObj, 'id') || cleanId;
    const streamUrl = asRecord(roomObj['stream_url']);
    this.extractAndCacheStreams(cleanId, streamUrl);

    const viewStats = asRecord(roomObj['room_view_stats']);
    const cookie = await this.ensureCookie();
    const mediaHeaders: Record<string, string> = {
      'User-Agent': DOUYIN_UA,
      'Origin': 'https://live.douyin.com',
      'Referer': `https://live.douyin.com/${cleanId}`
    };
    if (cookie) {
      mediaHeaders['Cookie'] = cookie;
    }

    return {
      siteId: 'douyin',
      roomId: cleanId,
      realRoomId,
      title: strVal(roomObj, 'title') || `抖音直播间 ${cleanId}`,
      userName: strVal(ownerObj, 'nickname') || '抖音主播',
      userAvatar: firstUrl(asRecord(ownerObj['avatar_thumb'])),
      cover: firstUrl(asRecord(roomObj['cover'])),
      online: numVal(viewStats, 'display_value') || numVal(roomObj, 'user_count'),
      areaName: '抖音直播',
      introduction: '',
      notice: '',
      liveStatus: isLive,
      isRecord: false,
      url: `https://live.douyin.com/${cleanId}`,
      danmakuToken: '',
      danmakuExtra: {
        'realRoomId': realRoomId,
        'webRid': cleanId,
        'cookie': cookie
      },
      headers: mediaHeaders
    };
  }

  private extractAndCacheStreams(roomId: string, streamUrl: Record<string, Object>): void {
    const qualityMap = new Map<string, DouyinQualityEntry>();

    const hlsMap = asRecord(streamUrl['hls_pull_url_map']);
    const flvMap = asRecord(streamUrl['flv_pull_url']);

    const addEntry = (sdkKey: string, hls: string, flv: string): void => {
      const upper = sdkKey.toUpperCase();
      if (upper === 'AO' || hls.includes('only_audio=1') || flv.includes('only_audio=1')) {
        return;
      }
      const existing = qualityMap.get(upper);
      if (existing) {
        if (!existing.hlsUrl && hls) {
          existing.hlsUrl = hls;
        }
        if (!existing.flvUrl && flv) {
          existing.flvUrl = flv;
        }
      } else {
        qualityMap.set(upper, {
          sdkKey: upper,
          label: qualityLabelForSdkKey(upper),
          sortOrder: qualityOrderForSdkKey(upper),
          hlsUrl: hls,
          flvUrl: flv
        });
      }
    };

    const hlsKeys = Object.keys(hlsMap);
    for (let i = 0; i < hlsKeys.length; i++) {
      const k = hlsKeys[i];
      addEntry(k, strVal(hlsMap, k), '');
    }
    const flvKeys = Object.keys(flvMap);
    for (let i = 0; i < flvKeys.length; i++) {
      const k = flvKeys[i];
      addEntry(k, '', strVal(flvMap, k));
    }

    // Also inspect live_core_sdk_data.pull_data.stream_data JSON string
    const sdkData = asRecord(streamUrl['live_core_sdk_data']);
    const pullData = asRecord(sdkData['pull_data']);
    const streamDataRaw = strVal(pullData, 'stream_data');
    if (streamDataRaw) {
      try {
        const parsed = asRecord(JSON.parse(streamDataRaw) as Object);
        const dataMap = asRecord(parsed['data']);
        const keys = Object.keys(dataMap);
        for (let i = 0; i < keys.length; i++) {
          const k = keys[i];
          const main = asRecord(asRecord(dataMap[k])['main']);
          addEntry(k, strVal(main, 'hls'), strVal(main, 'flv'));
        }
      } catch (_e) {
        // ignore
      }
    }

    const list: DouyinQualityEntry[] = [];
    qualityMap.forEach((v: DouyinQualityEntry) => {
      if (v.hlsUrl || v.flvUrl) {
        list.push(v);
      }
    });
    list.sort((a: DouyinQualityEntry, b: DouyinQualityEntry) => b.sortOrder - a.sortOrder);
    this.roomStreamCache.set(roomId, list);
  }

  async getPlayQualities(detail: LiveRoomDetail): Promise<LivePlayQuality[]> {
    const list = this.roomStreamCache.get(detail.roomId) ?? [];
    const qualities: LivePlayQuality[] = [];
    for (let i = 0; i < list.length; i++) {
      qualities.push({
        quality: list[i].label,
        sortOrder: list[i].sortOrder,
        code: list[i].sdkKey,
        extra: ''
      });
    }
    if (qualities.length === 0) {
      qualities.push({ quality: '原画', sortOrder: 100, code: 'ORIGIN', extra: '' });
    }
    return qualities;
  }

  async getPlayUrls(detail: LiveRoomDetail, quality: LivePlayQuality): Promise<LivePlayLine[]> {
    const list = this.roomStreamCache.get(detail.roomId) ?? [];
    let target: DouyinQualityEntry | null = null;
    for (let i = 0; i < list.length; i++) {
      if (list[i].sdkKey === quality.code) {
        target = list[i];
        break;
      }
    }
    if (!target && list.length > 0) {
      target = list[0];
    }
    const lines: LivePlayLine[] = [];
    if (target) {
      if (target.hlsUrl) {
        lines.push({
          lineName: `${target.label} (HLS)`,
          url: target.hlsUrl,
          format: 'hls',
          headers: detail.headers
        });
      }
      if (target.flvUrl) {
        lines.push({
          lineName: `${target.label} (FLV)`,
          url: target.flvUrl,
          format: 'flv',
          headers: detail.headers
        });
      }
    }
    return lines;
  }
}
