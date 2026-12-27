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
import { DEFAULT_DESKTOP_UA, HttpClient } from '../net/HttpClient';
import { LocalStoreService } from '../store/LocalStoreService';
import { LiveSite } from './LiveSite';

function asRec(val: Object | null | undefined): Record<string, Object> {
  return val && typeof val === 'object' ? (val as Record<string, Object>) : {};
}

function asArr(val: Object | null | undefined): Object[] {
  return Array.isArray(val) ? (val as Object[]) : [];
}

function strV(obj: Record<string, Object>, key: string, fb: string = ''): string {
  const v = obj[key];
  return v === undefined || v === null ? fb : String(v);
}

function numV(obj: Record<string, Object>, key: string, fb: number = 0): number {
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
  return fb;
}

// ==================== 1. Twitch ====================
const TWITCH_CLIENT_ID: string = 'kimne78kx3ncx6brgo4mv6wki5h1ko';
const TWITCH_ACCESS_TOKEN_HASH: string = '0828119ded1c13477966434e15800ff57ddacf13ba1911c129dc2200705b0712';

export class TwitchSite implements LiveSite {
  readonly id: SiteId = 'twitch';
  readonly name: string = 'Twitch';

  private gqlHeaders(): Record<string, string> {
    const h: Record<string, string> = {
      'User-Agent': DEFAULT_DESKTOP_UA,
      'Client-ID': TWITCH_CLIENT_ID,
      'Origin': 'https://www.twitch.tv',
      'Referer': 'https://www.twitch.tv/'
    };
    const cookie = LocalStoreService.getInstance().getSiteCookie('twitch');
    const authMatch = cookie.match(/auth-token=([^;]+)/);
    if (authMatch && authMatch[1]) {
      h['Authorization'] = `OAuth ${authMatch[1]}`;
    }
    return h;
  }

  async getRecommendRooms(_page: number): Promise<LivePageResult> {
    const body = JSON.stringify({
      query: '{ streams(first: 24) { edges { node { id title viewersCount previewImageURL(width: 440, height: 248) game { displayName } broadcaster { login displayName profileImageURL(width: 70) } } } } }'
    });
    const resp = await HttpClient.postJson('https://gql.twitch.tv/gql', body, this.gqlHeaders());
    const root = asRec(JSON.parse(resp.body) as Object);
    const edges = asArr(asRec(asRec(root['data'])['streams'])['edges']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < edges.length; i++) {
      const node = asRec(asRec(edges[i])['node']);
      const bc = asRec(node['broadcaster']);
      const login = strV(bc, 'login');
      if (!login) {
        continue;
      }
      items.push({
        siteId: 'twitch',
        roomId: login.toLowerCase(),
        title: strV(node, 'title'),
        userName: strV(bc, 'displayName') || login,
        userAvatar: strV(bc, 'profileImageURL'),
        cover: strV(node, 'previewImageURL'),
        online: numV(node, 'viewersCount'),
        areaName: strV(asRec(node['game']), 'displayName') || 'Twitch',
        liveStatus: true
      });
    }
    return { hasMore: false, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    return [{ id: 'top', name: 'Twitch', children: [{ id: 'top', parentId: 'top', name: 'Top Streams', pic: '' }] }];
  }

  async getCategoryRooms(_p: string, _a: string, page: number): Promise<LivePageResult> {
    return this.getRecommendRooms(page);
  }

  async searchRooms(keyword: string, _page: number): Promise<LivePageResult> {
    const clean = keyword.trim().toLowerCase();
    if (/^[a-z0-9_]{2,30}$/.test(clean)) {
      try {
        const d = await this.getRoomDetail(clean);
        return {
          hasMore: false,
          items: [{
            siteId: 'twitch',
            roomId: d.roomId,
            title: d.title,
            userName: d.userName,
            userAvatar: d.userAvatar,
            cover: d.cover,
            online: d.online,
            areaName: d.areaName,
            liveStatus: d.liveStatus
          }]
        };
      } catch (_e) {
        // ignore
      }
    }
    return { hasMore: false, items: [] };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const login = roomId.trim().toLowerCase();
    const body = JSON.stringify({
      query: `query { user(login: "${login.replace(/"/g, '')}") { id login displayName description profileImageURL(width: 150) stream { id title viewersCount previewImageURL(width: 640, height: 360) game { displayName } } } }`
    });
    const resp = await HttpClient.postJson('https://gql.twitch.tv/gql', body, this.gqlHeaders());
    const root = asRec(JSON.parse(resp.body) as Object);
    const user = asRec(asRec(root['data'])['user']);
    const stream = asRec(user['stream']);
    const isLive = !!strV(stream, 'id');
    return {
      siteId: 'twitch',
      roomId: login,
      realRoomId: login,
      title: strV(stream, 'title') || strV(user, 'displayName') || login,
      userName: strV(user, 'displayName') || login,
      userAvatar: strV(user, 'profileImageURL'),
      cover: strV(stream, 'previewImageURL'),
      online: numV(stream, 'viewersCount'),
      areaName: strV(asRec(stream['game']), 'displayName') || 'Twitch',
      introduction: strV(user, 'description'),
      notice: '',
      liveStatus: isLive,
      isRecord: false,
      url: `https://www.twitch.tv/${login}`,
      danmakuToken: '',
      danmakuExtra: { 'login': login },
      headers: { 'User-Agent': DEFAULT_DESKTOP_UA, 'Referer': `https://www.twitch.tv/${login}` }
    };
  }

  async getPlayQualities(_d: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [{ quality: 'Source (HLS)', sortOrder: 100, code: 'source', extra: '' }];
  }

  async getPlayUrls(detail: LiveRoomDetail, _q: LivePlayQuality): Promise<LivePlayLine[]> {
    const safeLogin = JSON.stringify(detail.realRoomId);
    const body =
      `{"operationName":"PlaybackAccessToken","variables":{"isLive":true,"login":${safeLogin},"isVod":false,"vodID":"","playerType":"site"},"extensions":{"persistedQuery":{"version":1,"sha256Hash":"${TWITCH_ACCESS_TOKEN_HASH}"}}}`;
    const resp = await HttpClient.postJson('https://gql.twitch.tv/gql', body, this.gqlHeaders());
    const root = asRec(JSON.parse(resp.body) as Object);
    const tok = asRec(asRec(root['data'])['streamPlaybackAccessToken']);
    const value = strV(tok, 'value');
    const sig = strV(tok, 'signature');
    if (!value || !sig) {
      return [];
    }
    const qs = HttpClient.buildQuery({
      'allow_source': 'true',
      'allow_audio_only': 'true',
      'fast_bread': 'true',
      'p': String(Math.floor(Math.random() * 999999)),
      'sig': sig,
      'token': value
    });
    return [{
      lineName: 'Twitch HLS Master',
      url: `https://usher.ttvnw.net/api/channel/hls/${encodeURIComponent(detail.realRoomId)}.m3u8?${qs}`,
      format: 'hls',
      headers: detail.headers
    }];
  }
}

// ==================== 2. YouTube Live ====================
export class YoutubeSite implements LiveSite {
  readonly id: SiteId = 'youtube';
  readonly name: string = 'YouTube';
  private cache: Map<string, LivePlayLine[]> = new Map<string, LivePlayLine[]>();

  private headers(): Record<string, string> {
    return {
      'User-Agent': DEFAULT_DESKTOP_UA,
      'Cookie': 'SOCS=CAI',
      'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8'
    };
  }

  async getRecommendRooms(_page: number): Promise<LivePageResult> {
    const body =
      '{"context":{"client":{"clientName":"WEB","clientVersion":"2.20250101.00.00","hl":"zh-CN","gl":"US"}},"browseId":"UC4R8DWoMoI7CAwX8_LjQHig"}';
    const resp = await HttpClient.postJson(
      'https://www.youtube.com/youtubei/v1/browse?prettyPrint=false',
      body,
      this.headers()
    );
    const items: LiveRoomItem[] = [];
    const seen = new Set<string>();
    const vidRe = /"videoId":"([A-Za-z0-9_-]{11})"[\s\S]{0,600}?"title":\{"runs":\[\{"text":"([^"]+)"\}/g;
    let m = vidRe.exec(resp.body);
    while (m !== null && items.length < 24) {
      const vid = m[1];
      if (!seen.has(vid)) {
        seen.add(vid);
        items.push({
          siteId: 'youtube',
          roomId: vid,
          title: m[2],
          userName: 'YouTube Live',
          userAvatar: '',
          cover: `https://i.ytimg.com/vi/${vid}/hqdefault.jpg`,
          online: 0,
          areaName: 'YouTube Live',
          liveStatus: true
        });
      }
      m = vidRe.exec(resp.body);
    }
    return { hasMore: false, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    return [{ id: 'live', name: 'YouTube', children: [{ id: 'live', parentId: 'live', name: '热门直播', pic: '' }] }];
  }

  async getCategoryRooms(_p: string, _a: string, page: number): Promise<LivePageResult> {
    return this.getRecommendRooms(page);
  }

  async searchRooms(keyword: string, _page: number): Promise<LivePageResult> {
    const body =
      `{"context":{"client":{"clientName":"WEB","clientVersion":"2.20250101.00.00","hl":"zh-CN","gl":"US"}},"query":${JSON.stringify(keyword)},"params":"EgJAAQ%3D%3D"}`;
    const resp = await HttpClient.postJson(
      'https://www.youtube.com/youtubei/v1/search?prettyPrint=false',
      body,
      this.headers()
    );
    const items: LiveRoomItem[] = [];
    const seen = new Set<string>();
    const vidRe = /"videoId":"([A-Za-z0-9_-]{11})"[\s\S]{0,600}?"title":\{"runs":\[\{"text":"([^"]+)"\}/g;
    let m = vidRe.exec(resp.body);
    while (m !== null && items.length < 20) {
      const vid = m[1];
      if (!seen.has(vid)) {
        seen.add(vid);
        items.push({
          siteId: 'youtube',
          roomId: vid,
          title: m[2],
          userName: 'YouTube',
          userAvatar: '',
          cover: `https://i.ytimg.com/vi/${vid}/hqdefault.jpg`,
          online: 0,
          areaName: 'YouTube Live',
          liveStatus: true
        });
      }
      m = vidRe.exec(resp.body);
    }
    return { hasMore: false, items };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    let videoId = roomId.trim();
    if (videoId.startsWith('UC') || videoId.startsWith('@')) {
      const url = videoId.startsWith('@')
        ? `https://www.youtube.com/${videoId}/live`
        : `https://www.youtube.com/channel/${videoId}/live`;
      const htmlResp = await HttpClient.get(url, this.headers());
      const canon = htmlResp.body.match(/watch\?v=([A-Za-z0-9_-]{11})/);
      if (canon && canon[1]) {
        videoId = canon[1];
      }
    }

    const playerBody =
      `{"context":{"client":{"clientName":"ANDROID","clientVersion":"20.10.38","androidSdkVersion":34,"hl":"zh-CN"}},"videoId":${JSON.stringify(videoId)}}`;
    const resp = await HttpClient.postJson(
      'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
      playerBody,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const vd = asRec(root['videoDetails']);
    const sd = asRec(root['streamingData']);
    const hls = strV(sd, 'hlsManifestUrl');
    const lines: LivePlayLine[] = [];
    if (hls) {
      lines.push({ lineName: 'YouTube HLS', url: hls, format: 'hls', headers: this.headers() });
    }
    this.cache.set(roomId, lines);
    return {
      siteId: 'youtube',
      roomId,
      realRoomId: videoId,
      title: strV(vd, 'title') || `YouTube ${videoId}`,
      userName: strV(vd, 'author') || 'YouTube',
      userAvatar: '',
      cover: `https://i.ytimg.com/vi/${videoId}/hqdefault.jpg`,
      online: numV(vd, 'viewCount'),
      areaName: 'YouTube Live',
      introduction: strV(vd, 'shortDescription'),
      notice: '',
      liveStatus: lines.length > 0,
      isRecord: false,
      url: `https://www.youtube.com/watch?v=${videoId}`,
      danmakuToken: '',
      danmakuExtra: {},
      headers: this.headers()
    };
  }

  async getPlayQualities(_d: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [{ quality: 'HLS Auto', sortOrder: 100, code: '0', extra: '' }];
  }

  async getPlayUrls(detail: LiveRoomDetail, _q: LivePlayQuality): Promise<LivePlayLine[]> {
    return this.cache.get(detail.roomId) ?? [];
  }
}

// ==================== 3. CHZZK (치지직) ====================
export class ChzzkSite implements LiveSite {
  readonly id: SiteId = 'chzzk';
  readonly name: string = 'CHZZK';
  private cache: Map<string, LivePlayLine[]> = new Map<string, LivePlayLine[]>();
  private headers(): Record<string, string> {
    return { 'User-Agent': DEFAULT_DESKTOP_UA, 'Referer': 'https://chzzk.naver.com/' };
  }

  async getRecommendRooms(_page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get('https://api.chzzk.naver.com/service/v1/lives?size=24', this.headers());
    const root = asRec(JSON.parse(resp.body) as Object);
    const data = asArr(asRec(root['content'])['data']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < data.length; i++) {
      const r = asRec(data[i]);
      const ch = asRec(r['channel']);
      const cid = strV(ch, 'channelId');
      if (!cid) {
        continue;
      }
      items.push({
        siteId: 'chzzk',
        roomId: cid,
        title: strV(r, 'liveTitle'),
        userName: strV(ch, 'channelName'),
        userAvatar: strV(ch, 'channelImageUrl'),
        cover: strV(r, 'liveImageUrl').replace('{type}', '480'),
        online: numV(r, 'concurrentUserCount'),
        areaName: strV(r, 'liveCategoryValue') || 'CHZZK',
        liveStatus: true
      });
    }
    return { hasMore: false, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    const resp = await HttpClient.get(
      'https://api.chzzk.naver.com/service/v1/categories/live?size=30',
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const data = asArr(asRec(root['content'])['data']);
    const children: LiveSubCategory[] = [];
    for (let i = 0; i < data.length; i++) {
      const c = asRec(data[i]);
      const type = strV(c, 'categoryType');
      const id = strV(c, 'categoryId');
      if (type && id) {
        children.push({
          id: `${type}/${id}`,
          parentId: 'chzzk',
          name: strV(c, 'categoryValue'),
          pic: strV(c, 'posterImageUrl')
        });
      }
    }
    return [{ id: 'chzzk', name: 'CHZZK 分类', children }];
  }

  async getCategoryRooms(_p: string, areaId: string, _page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://api.chzzk.naver.com/service/v2/categories/${areaId}/lives?size=24`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const data = asArr(asRec(root['content'])['data']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < data.length; i++) {
      const r = asRec(data[i]);
      const ch = asRec(r['channel']);
      const cid = strV(ch, 'channelId');
      if (!cid) {
        continue;
      }
      items.push({
        siteId: 'chzzk',
        roomId: cid,
        title: strV(r, 'liveTitle'),
        userName: strV(ch, 'channelName'),
        userAvatar: strV(ch, 'channelImageUrl'),
        cover: strV(r, 'liveImageUrl').replace('{type}', '480'),
        online: numV(r, 'concurrentUserCount'),
        areaName: strV(r, 'liveCategoryValue'),
        liveStatus: true
      });
    }
    return { hasMore: false, items };
  }

  async searchRooms(keyword: string, page: number): Promise<LivePageResult> {
    const offset = (page - 1) * 20;
    const resp = await HttpClient.get(
      `https://api.chzzk.naver.com/service/v1/search/channels?keyword=${encodeURIComponent(keyword)}&offset=${offset}&size=20`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const data = asArr(asRec(root['content'])['data']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < data.length; i++) {
      const ch = asRec(asRec(data[i])['channel']);
      const cid = strV(ch, 'channelId');
      if (!cid) {
        continue;
      }
      items.push({
        siteId: 'chzzk',
        roomId: cid,
        title: strV(ch, 'channelDescription') || strV(ch, 'channelName'),
        userName: strV(ch, 'channelName'),
        userAvatar: strV(ch, 'channelImageUrl'),
        cover: strV(ch, 'channelImageUrl'),
        online: 0,
        areaName: 'CHZZK',
        liveStatus: strV(ch, 'openLive') === 'true'
      });
    }
    return { hasMore: false, items };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const resp = await HttpClient.get(
      `https://api.chzzk.naver.com/service/v3.1/channels/${encodeURIComponent(roomId)}/live-detail`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const content = asRec(root['content']);
    const ch = asRec(content['channel']);
    const lines: LivePlayLine[] = [];
    const playbackStr = strV(content, 'livePlaybackJson');
    if (playbackStr) {
      try {
        const pb = asRec(JSON.parse(playbackStr) as Object);
        const mediaList = asArr(pb['media']);
        for (let i = 0; i < mediaList.length; i++) {
          const m = asRec(mediaList[i]);
          const path = strV(m, 'path');
          if (path) {
            lines.push({
              lineName: strV(m, 'mediaId') || `HLS ${i + 1}`,
              url: path,
              format: 'hls',
              headers: this.headers()
            });
          }
        }
      } catch (_e) {
        // ignore
      }
    }
    this.cache.set(roomId, lines);
    return {
      siteId: 'chzzk',
      roomId,
      realRoomId: roomId,
      title: strV(content, 'liveTitle') || `CHZZK ${roomId}`,
      userName: strV(ch, 'channelName') || roomId,
      userAvatar: strV(ch, 'channelImageUrl'),
      cover: strV(content, 'liveImageUrl').replace('{type}', '480'),
      online: numV(content, 'concurrentUserCount'),
      areaName: strV(content, 'liveCategoryValue') || 'CHZZK',
      introduction: '',
      notice: '',
      liveStatus: strV(content, 'status') === 'OPEN',
      isRecord: false,
      url: `https://chzzk.naver.com/live/${roomId}`,
      danmakuToken: '',
      danmakuExtra: {},
      headers: this.headers()
    };
  }

  async getPlayQualities(_d: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [{ quality: 'HLS Auto', sortOrder: 100, code: '0', extra: '' }];
  }

  async getPlayUrls(detail: LiveRoomDetail, _q: LivePlayQuality): Promise<LivePlayLine[]> {
    return this.cache.get(detail.roomId) ?? [];
  }
}

// ==================== 4. SOOP (AfreecaTV) ====================
export class SoopSite implements LiveSite {
  readonly id: SiteId = 'soop';
  readonly name: string = 'SOOP';
  private headers(): Record<string, string> {
    const h: Record<string, string> = { 'User-Agent': DEFAULT_DESKTOP_UA, 'Referer': 'https://www.sooplive.com/' };
    const c = LocalStoreService.getInstance().getSiteCookie('soop');
    if (c) {
      h['Cookie'] = c;
    }
    return h;
  }

  async getRecommendRooms(page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://live.sooplive.com/api/main_broad_list_api.php?selectType=action&selectValue=all&orderType=view_cnt&pageNo=${page}&lang=ko_KR`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const list = asArr(root['broad']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const r = asRec(list[i]);
      const bjid = strV(r, 'user_id');
      if (!bjid) {
        continue;
      }
      const thumb = strV(r, 'broad_thumb');
      items.push({
        siteId: 'soop',
        roomId: bjid.toLowerCase(),
        title: strV(r, 'broad_title'),
        userName: strV(r, 'user_nick') || bjid,
        userAvatar: strV(r, 'profile_img').startsWith('//') ? `https:${strV(r, 'profile_img')}` : strV(r, 'profile_img'),
        cover: thumb.startsWith('//') ? `https:${thumb}` : thumb,
        online: numV(r, 'total_view_cnt'),
        areaName: 'SOOP',
        liveStatus: true
      });
    }
    return { hasMore: items.length >= 20, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    return [{ id: 'soop', name: 'SOOP', children: [{ id: 'all', parentId: 'soop', name: 'All Live', pic: '' }] }];
  }

  async getCategoryRooms(_p: string, _a: string, page: number): Promise<LivePageResult> {
    return this.getRecommendRooms(page);
  }

  async searchRooms(keyword: string, page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://sch.sooplive.com/api.php?m=liveSearch&szKeyword=${encodeURIComponent(keyword)}&nPageNo=${page}&nListCnt=24&v=2.0`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const list = asArr(root['REAL_BROAD']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const r = asRec(list[i]);
      const bjid = strV(r, 'user_id');
      if (!bjid) {
        continue;
      }
      items.push({
        siteId: 'soop',
        roomId: bjid.toLowerCase(),
        title: strV(r, 'broad_title'),
        userName: strV(r, 'user_nick'),
        userAvatar: '',
        cover: strV(r, 'broad_img').startsWith('//') ? `https:${strV(r, 'broad_img')}` : strV(r, 'broad_img'),
        online: numV(r, 'total_view_cnt'),
        areaName: 'SOOP',
        liveStatus: true
      });
    }
    return { hasMore: false, items };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const bjid = roomId.trim().toLowerCase();
    const resp = await HttpClient.postForm(
      `https://live.sooplive.com/afreeca/player_live_api.php?bjid=${encodeURIComponent(bjid)}`,
      `bid=${encodeURIComponent(bjid)}&type=live&player_type=html5&stream_type=common&quality=HD&mode=landing`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const ch = asRec(root['CHANNEL']);
    const bno = strV(ch, 'BNO');
    const rmd = strV(ch, 'RMD');
    const cdn = strV(ch, 'CDN') || 'gs_cdn';
    return {
      siteId: 'soop',
      roomId: bjid,
      realRoomId: bno || bjid,
      title: strV(ch, 'TITLE') || `SOOP ${bjid}`,
      userName: strV(ch, 'BJNICK') || bjid,
      userAvatar: '',
      cover: '',
      online: 0,
      areaName: 'SOOP',
      introduction: '',
      notice: '',
      liveStatus: numV(ch, 'RESULT') === 1 && !!bno,
      isRecord: false,
      url: `https://play.sooplive.com/${bjid}`,
      danmakuToken: '',
      danmakuExtra: { 'bno': bno, 'rmd': rmd, 'cdn': cdn },
      headers: this.headers()
    };
  }

  async getPlayQualities(_d: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [
      { quality: 'Original', sortOrder: 100, code: 'original', extra: '' },
      { quality: 'HD', sortOrder: 60, code: 'hd', extra: '' }
    ];
  }

  async getPlayUrls(detail: LiveRoomDetail, quality: LivePlayQuality): Promise<LivePlayLine[]> {
    const bno = detail.danmakuExtra['bno'];
    const rmd = detail.danmakuExtra['rmd'];
    const cdn = detail.danmakuExtra['cdn'] || 'gs_cdn';
    if (!bno || !rmd) {
      return [];
    }
    const aidResp = await HttpClient.postForm(
      `https://live.sooplive.com/afreeca/player_live_api.php?bjid=${encodeURIComponent(detail.roomId)}`,
      `bid=${encodeURIComponent(detail.roomId)}&bno=${encodeURIComponent(bno)}&type=aid&quality=${encodeURIComponent(quality.code)}&player_type=html5&stream_type=common`,
      this.headers()
    );
    const aidJson = asRec(JSON.parse(aidResp.body) as Object);
    const aid = strV(asRec(aidJson['CHANNEL']), 'AID');
    if (!aid) {
      return [];
    }
    const assignResp = await HttpClient.get(
      `${rmd}/broad_stream_assign.html?return_type=${encodeURIComponent(cdn)}&broad_key=${encodeURIComponent(`${bno}-common-${quality.code}-hls`)}`,
      this.headers()
    );
    const assignJson = asRec(JSON.parse(assignResp.body) as Object);
    const viewUrl = strV(assignJson, 'view_url');
    if (!viewUrl) {
      return [];
    }
    return [{
      lineName: `SOOP HLS (${quality.quality})`,
      url: `${viewUrl}?aid=${encodeURIComponent(aid)}`,
      format: 'hls',
      headers: this.headers()
    }];
  }
}

// ==================== 5. Kick ====================
export class KickSite implements LiveSite {
  readonly id: SiteId = 'kick';
  readonly name: string = 'Kick';
  private cache: Map<string, LivePlayLine[]> = new Map<string, LivePlayLine[]>();
  private headers(): Record<string, string> {
    return { 'User-Agent': DEFAULT_DESKTOP_UA, 'Accept': 'application/json', 'Referer': 'https://kick.com/' };
  }

  async getRecommendRooms(page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://kick.com/stream/livestreams/en?page=${page}&limit=24&sort=desc`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const data = asArr(root['data']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < data.length; i++) {
      const r = asRec(data[i]);
      const ch = asRec(r['channel']);
      const slug = strV(ch, 'slug');
      if (!slug) {
        continue;
      }
      items.push({
        siteId: 'kick',
        roomId: slug.toLowerCase(),
        title: strV(r, 'session_title'),
        userName: strV(asRec(ch['user']), 'username') || slug,
        userAvatar: strV(asRec(ch['user']), 'profilepic'),
        cover: strV(asRec(r['thumbnail']), 'src'),
        online: numV(r, 'viewer_count'),
        areaName: 'Kick',
        liveStatus: true
      });
    }
    return { hasMore: items.length >= 20, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    return [{ id: 'kick', name: 'Kick', children: [{ id: 'all', parentId: 'kick', name: 'Top Live', pic: '' }] }];
  }

  async getCategoryRooms(_p: string, _a: string, page: number): Promise<LivePageResult> {
    return this.getRecommendRooms(page);
  }

  async searchRooms(keyword: string, _page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://kick.com/api/search?searched_word=${encodeURIComponent(keyword)}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const chs = asArr(root['channels']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < chs.length; i++) {
      const c = asRec(chs[i]);
      const slug = strV(c, 'slug');
      if (!slug) {
        continue;
      }
      items.push({
        siteId: 'kick',
        roomId: slug.toLowerCase(),
        title: strV(c, 'username') || slug,
        userName: strV(c, 'username') || slug,
        userAvatar: strV(c, 'profilePic'),
        cover: strV(c, 'profilePic'),
        online: 0,
        areaName: 'Kick',
        liveStatus: strV(c, 'isLive') === 'true'
      });
    }
    return { hasMore: false, items };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const slug = roomId.trim().toLowerCase();
    const resp = await HttpClient.get(`https://kick.com/api/v2/channels/${encodeURIComponent(slug)}`, this.headers());
    const root = asRec(JSON.parse(resp.body) as Object);
    const ls = asRec(root['livestream']);
    const user = asRec(root['user']);
    const chatroom = asRec(root['chatroom']);
    const playbackUrl = strV(root, 'playback_url');
    const lines: LivePlayLine[] = [];
    if (playbackUrl) {
      lines.push({ lineName: 'Kick IVS HLS', url: playbackUrl, format: 'hls', headers: this.headers() });
    }
    this.cache.set(slug, lines);
    return {
      siteId: 'kick',
      roomId: slug,
      realRoomId: slug,
      title: strV(ls, 'session_title') || strV(user, 'username') || slug,
      userName: strV(user, 'username') || slug,
      userAvatar: strV(user, 'profile_pic'),
      cover: strV(asRec(ls['thumbnail']), 'url'),
      online: numV(ls, 'viewer_count'),
      areaName: 'Kick',
      introduction: strV(user, 'bio'),
      notice: '',
      liveStatus: !!strV(ls, 'id'),
      isRecord: false,
      url: `https://kick.com/${slug}`,
      danmakuToken: '',
      danmakuExtra: { 'chatroomId': strV(chatroom, 'id') },
      headers: this.headers()
    };
  }

  async getPlayQualities(_d: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [{ quality: 'HLS Auto', sortOrder: 100, code: '0', extra: '' }];
  }

  async getPlayUrls(detail: LiveRoomDetail, _q: LivePlayQuality): Promise<LivePlayLine[]> {
    return this.cache.get(detail.roomId.toLowerCase()) ?? [];
  }
}

// ==================== 6. TwitCasting ====================
export class TwitcastingSite implements LiveSite {
  readonly id: SiteId = 'twitcasting';
  readonly name: string = 'TwitCasting';
  private headers(): Record<string, string> {
    return { 'User-Agent': DEFAULT_DESKTOP_UA, 'Referer': 'https://twitcasting.tv/' };
  }

  async getRecommendRooms(_page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      'https://frontendapi.twitcasting.tv/top/category?id=popular&count=30',
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const list = asArr(root['movies']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const m = asRec(list[i]);
      const movie = asRec(m['movie']);
      const author = asRec(m['author']);
      const screenId = strV(author, 'id');
      if (!screenId) {
        continue;
      }
      items.push({
        siteId: 'twitcasting',
        roomId: screenId.toLowerCase(),
        title: strV(movie, 'title') || strV(author, 'name'),
        userName: strV(author, 'name'),
        userAvatar: strV(author, 'profileImage'),
        cover: strV(movie, 'largeThumbnail') || strV(movie, 'thumbnail'),
        online: numV(movie, 'currentViewers'),
        areaName: 'TwitCasting',
        liveStatus: true
      });
    }
    return { hasMore: false, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    return [{ id: 'tc', name: 'TwitCasting', children: [{ id: 'popular', parentId: 'tc', name: 'Popular', pic: '' }] }];
  }

  async getCategoryRooms(_p: string, _a: string, page: number): Promise<LivePageResult> {
    return this.getRecommendRooms(page);
  }

  async searchRooms(_kw: string, _page: number): Promise<LivePageResult> {
    return { hasMore: false, items: [] };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const id = roomId.trim().toLowerCase();
    const resp = await HttpClient.get(
      `https://twitcasting.tv/streamserver.php?target=${encodeURIComponent(id)}&mode=client&player=pc_web`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const movie = asRec(root['movie']);
    const live = strV(movie, 'live') === 'true';
    return {
      siteId: 'twitcasting',
      roomId: id,
      realRoomId: id,
      title: `TwitCasting ${id}`,
      userName: id,
      userAvatar: '',
      cover: '',
      online: 0,
      areaName: 'TwitCasting',
      introduction: '',
      notice: '',
      liveStatus: live,
      isRecord: false,
      url: `https://twitcasting.tv/${id}`,
      danmakuToken: '',
      danmakuExtra: {},
      headers: this.headers()
    };
  }

  async getPlayQualities(_d: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [
      { quality: 'High', sortOrder: 100, code: 'high', extra: '' },
      { quality: 'Medium', sortOrder: 60, code: 'medium', extra: '' },
      { quality: 'Low', sortOrder: 30, code: 'low', extra: '' }
    ];
  }

  async getPlayUrls(detail: LiveRoomDetail, quality: LivePlayQuality): Promise<LivePlayLine[]> {
    const resp = await HttpClient.get(
      `https://twitcasting.tv/streamserver.php?target=${encodeURIComponent(detail.realRoomId)}&mode=client&player=pc_web`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const tcHls = asRec(root['tc-hls']);
    const streams = asRec(tcHls['streams']);
    const u = strV(streams, quality.code) || strV(streams, 'high') || strV(streams, 'medium');
    if (!u) {
      return [];
    }
    return [{
      lineName: `TC HLS (${quality.quality})`,
      url: u.startsWith('//') ? `https:${u}` : u,
      format: 'hls',
      headers: this.headers()
    }];
  }
}

// ==================== 7. SHOWROOM ====================
export class ShowroomSite implements LiveSite {
  readonly id: SiteId = 'showroom';
  readonly name: string = 'SHOWROOM';
  private headers(): Record<string, string> {
    return { 'User-Agent': DEFAULT_DESKTOP_UA, 'Referer': 'https://www.showroom-live.com/' };
  }

  async getRecommendRooms(_page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get('https://www.showroom-live.com/api/live/onlives', this.headers());
    const root = asRec(JSON.parse(resp.body) as Object);
    const groups = asArr(root['onlives']);
    const items: LiveRoomItem[] = [];
    const seen = new Set<string>();
    for (let i = 0; i < groups.length && items.length < 30; i++) {
      const lives = asArr(asRec(groups[i])['lives']);
      for (let j = 0; j < lives.length && items.length < 30; j++) {
        const r = asRec(lives[j]);
        const rid = strV(r, 'room_id');
        if (!rid || seen.has(rid)) {
          continue;
        }
        seen.add(rid);
        items.push({
          siteId: 'showroom',
          roomId: rid,
          title: strV(r, 'main_name'),
          userName: strV(r, 'main_name'),
          userAvatar: strV(r, 'image_square') || strV(r, 'image'),
          cover: strV(r, 'image'),
          online: numV(r, 'view_num'),
          areaName: 'SHOWROOM',
          liveStatus: true
        });
      }
    }
    return { hasMore: false, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    return [{ id: 'sr', name: 'SHOWROOM', children: [{ id: 'all', parentId: 'sr', name: 'On Air', pic: '' }] }];
  }

  async getCategoryRooms(_p: string, _a: string, page: number): Promise<LivePageResult> {
    return this.getRecommendRooms(page);
  }

  async searchRooms(_kw: string, _page: number): Promise<LivePageResult> {
    return { hasMore: false, items: [] };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const resp = await HttpClient.get(
      `https://www.showroom-live.com/api/room/profile?room_id=${encodeURIComponent(roomId)}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    return {
      siteId: 'showroom',
      roomId,
      realRoomId: roomId,
      title: strV(root, 'room_name') || `SHOWROOM ${roomId}`,
      userName: strV(root, 'room_name') || roomId,
      userAvatar: strV(root, 'image_square'),
      cover: strV(root, 'image'),
      online: numV(root, 'view_num'),
      areaName: 'SHOWROOM',
      introduction: strV(root, 'description'),
      notice: '',
      liveStatus: strV(root, 'is_onlive') === 'true',
      isRecord: false,
      url: `https://www.showroom-live.com/r/${strV(root, 'room_url_key') || roomId}`,
      danmakuToken: '',
      danmakuExtra: {},
      headers: this.headers()
    };
  }

  async getPlayQualities(_d: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [{ quality: 'HLS', sortOrder: 100, code: '0', extra: '' }];
  }

  async getPlayUrls(detail: LiveRoomDetail, _q: LivePlayQuality): Promise<LivePlayLine[]> {
    const resp = await HttpClient.get(
      `https://www.showroom-live.com/api/live/streaming_url?room_id=${encodeURIComponent(detail.realRoomId)}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const list = asArr(root['streaming_url_list']);
    const lines: LivePlayLine[] = [];
    for (let i = 0; i < list.length; i++) {
      const s = asRec(list[i]);
      const u = strV(s, 'url');
      if (u && strV(s, 'type') === 'hls') {
        lines.push({
          lineName: strV(s, 'label') || `HLS ${i + 1}`,
          url: u,
          format: 'hls',
          headers: this.headers()
        });
      }
    }
    return lines;
  }
}
