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

function fixHttp(u: string): string {
  if (!u) {
    return '';
  }
  if (u.startsWith('//')) {
    return `https:${u}`;
  }
  return u;
}

// ==================== 1. 快手直播 (Kuaishou) ====================
export class KuaishouSite implements LiveSite {
  readonly id: SiteId = 'kuaishou';
  readonly name: string = '快手直播';
  private guestCookie: string = '';
  private streamCache: Map<string, LivePlayLine[]> = new Map<string, LivePlayLine[]>();

  private headers(): Record<string, string> {
    const h: Record<string, string> = {
      'User-Agent': DEFAULT_DESKTOP_UA,
      'Referer': 'https://live.kuaishou.com/',
      'Origin': 'https://live.kuaishou.com'
    };
    const c = LocalStoreService.getInstance().getSiteCookie('kuaishou') || this.guestCookie;
    if (c) {
      h['Cookie'] = c;
    }
    return h;
  }

  async getRecommendRooms(_page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get('https://live.kuaishou.com/live_api/home/list', this.headers());
    const root = asRec(JSON.parse(resp.body) as Object);
    const data = asRec(root['data']);
    const groups = asArr(data['gameLiveInfo']);
    const items: LiveRoomItem[] = [];
    const seen = new Set<string>();
    for (let i = 0; i < groups.length; i++) {
      const g = asRec(groups[i]);
      const lives = asArr(g['liveInfo']);
      for (let j = 0; j < lives.length; j++) {
        const l = asRec(lives[j]);
        const author = asRec(l['author']);
        const rid = strV(author, 'id');
        if (!rid || seen.has(rid)) {
          continue;
        }
        seen.add(rid);
        items.push({
          siteId: 'kuaishou',
          roomId: rid,
          title: strV(l, 'caption') || strV(author, 'name'),
          userName: strV(author, 'name'),
          userAvatar: fixHttp(strV(author, 'avatar')),
          cover: fixHttp(strV(l, 'poster')),
          online: numV(l, 'watchingCount'),
          areaName: strV(asRec(l['gameInfo']), 'name') || '快手直播',
          liveStatus: true
        });
      }
    }
    return { hasMore: false, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    const names: string[] = ['热门', '网游', '单机', '手游', '棋牌', '娱乐', '综合', '文化'];
    const cats: LiveCategory[] = [];
    for (let i = 0; i < 4; i++) {
      const typeId = String(i + 1);
      try {
        const resp = await HttpClient.get(
          `https://live.kuaishou.com/live_api/category/data?type=${typeId}&page=1&size=24`,
          this.headers()
        );
        const root = asRec(JSON.parse(resp.body) as Object);
        const list = asArr(asRec(root['data'])['list']);
        const children: LiveSubCategory[] = [];
        for (let j = 0; j < list.length; j++) {
          const item = asRec(list[j]);
          const gid = strV(item, 'id');
          if (gid) {
            children.push({
              id: gid,
              parentId: typeId,
              name: strV(item, 'name'),
              pic: fixHttp(strV(item, 'poster'))
            });
          }
        }
        cats.push({ id: typeId, name: names[i], children });
      } catch (_e) {
        cats.push({ id: typeId, name: names[i], children: [] });
      }
    }
    return cats;
  }

  async getCategoryRooms(_parentId: string, areaId: string, page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://live.kuaishou.com/live_api/gameboard/list?filterType=0&pageSize=20&gameId=${encodeURIComponent(areaId)}&page=${page}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const list = asArr(asRec(root['data'])['list']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const l = asRec(list[i]);
      const author = asRec(l['author']);
      const rid = strV(author, 'id');
      if (!rid) {
        continue;
      }
      items.push({
        siteId: 'kuaishou',
        roomId: rid,
        title: strV(l, 'caption') || strV(author, 'name'),
        userName: strV(author, 'name'),
        userAvatar: fixHttp(strV(author, 'avatar')),
        cover: fixHttp(strV(l, 'poster')),
        online: numV(l, 'watchingCount'),
        areaName: strV(asRec(l['gameInfo']), 'name'),
        liveStatus: true
      });
    }
    return { hasMore: items.length >= 15, items };
  }

  async searchRooms(keyword: string, page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://live.kuaishou.com/live_api/search/author?keyword=${encodeURIComponent(keyword)}&page=${page}&lssid=`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const list = asArr(asRec(root['data'])['list']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const l = asRec(list[i]);
      const author = asRec(l['author']);
      const rid = strV(author, 'id');
      if (!rid) {
        continue;
      }
      items.push({
        siteId: 'kuaishou',
        roomId: rid,
        title: strV(l, 'caption') || strV(author, 'name'),
        userName: strV(author, 'name'),
        userAvatar: fixHttp(strV(author, 'avatar')),
        cover: fixHttp(strV(l, 'poster')),
        online: numV(l, 'watchingCount'),
        areaName: '快手直播',
        liveStatus: true
      });
    }
    return { hasMore: items.length >= 15, items };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const resp = await HttpClient.get(`https://live.kuaishou.com/u/${encodeURIComponent(roomId)}`, this.headers());
    if (resp.setCookies.length > 0 && !this.guestCookie) {
      this.guestCookie = resp.setCookies.map((c: string) => c.split(';')[0]).join('; ');
    }
    const m = resp.body.match(/window\.__INITIAL_STATE__\s*=\s*(\{[\s\S]*?\});\s*\(function/);
    let title = `快手直播 ${roomId}`;
    let userName = roomId;
    let avatar = '';
    let cover = '';
    let isLive = false;
    const lines: LivePlayLine[] = [];

    if (m && m[1]) {
      try {
        const state = asRec(JSON.parse(m[1]) as Object);
        const liveroom = asRec(state['liveroom']);
        const playList = asArr(liveroom['playList']);
        if (playList.length > 0) {
          const cur = asRec(playList[0]);
          const author = asRec(cur['author']);
          const liveStream = asRec(cur['liveStream']);
          userName = strV(author, 'name', userName);
          avatar = fixHttp(strV(author, 'avatar'));
          title = strV(liveStream, 'caption') || strV(author, 'description') || title;
          cover = fixHttp(strV(liveStream, 'poster'));
          isLive = strV(cur, 'isLiving') === 'true' || !!strV(liveStream, 'id');

          const playUrls = asRec(liveStream['playUrls']);
          const h264 = asRec(playUrls['h264']);
          const adaptSet = asRec(h264['adaptationSet']);
          const reps = asArr(adaptSet['representation']);
          for (let i = 0; i < reps.length; i++) {
            const rep = asRec(reps[i]);
            const u = strV(rep, 'url');
            if (u) {
              lines.push({
                lineName: strV(rep, 'name') || `线路 ${i + 1}`,
                url: u,
                format: u.includes('.m3u8') ? 'hls' : 'flv',
                headers: this.headers()
              });
            }
          }
        }
      } catch (_e) {
        // ignore parse failure
      }
    }
    this.streamCache.set(roomId, lines);
    return {
      siteId: 'kuaishou',
      roomId,
      realRoomId: roomId,
      title,
      userName,
      userAvatar: avatar,
      cover,
      online: 0,
      areaName: '快手直播',
      introduction: '',
      notice: '',
      liveStatus: isLive || lines.length > 0,
      isRecord: false,
      url: `https://live.kuaishou.com/u/${roomId}`,
      danmakuToken: '',
      danmakuExtra: {},
      headers: this.headers()
    };
  }

  async getPlayQualities(detail: LiveRoomDetail): Promise<LivePlayQuality[]> {
    const lines = this.streamCache.get(detail.roomId) ?? [];
    if (lines.length === 0) {
      return [{ quality: '原画', sortOrder: 100, code: '0', extra: '' }];
    }
    return lines.map((l: LivePlayLine, idx: number): LivePlayQuality => ({
      quality: l.lineName,
      sortOrder: 100 - idx,
      code: String(idx),
      extra: ''
    }));
  }

  async getPlayUrls(detail: LiveRoomDetail, quality: LivePlayQuality): Promise<LivePlayLine[]> {
    const lines = this.streamCache.get(detail.roomId) ?? [];
    const idx = Number(quality.code) || 0;
    if (idx >= 0 && idx < lines.length) {
      return [lines[idx], ...lines.filter((_x: LivePlayLine, i: number) => i !== idx)];
    }
    return lines;
  }
}

// ==================== 2. 网易CC直播 (CC) ====================
export class CcSite implements LiveSite {
  readonly id: SiteId = 'cc';
  readonly name: string = '网易CC';
  private headers(): Record<string, string> {
    return { 'User-Agent': DEFAULT_DESKTOP_UA, 'Referer': 'https://cc.163.com/' };
  }

  private parseLives(lives: Object[]): LiveRoomItem[] {
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < lives.length; i++) {
      const r = asRec(lives[i]);
      const rid = strV(r, 'ccid') || strV(r, 'cuteid');
      if (!rid) {
        continue;
      }
      items.push({
        siteId: 'cc',
        roomId: rid,
        title: strV(r, 'title') || strV(r, 'nickname'),
        userName: strV(r, 'nickname'),
        userAvatar: fixHttp(strV(r, 'purl') || strV(r, 'portrait')),
        cover: fixHttp(strV(r, 'cover') || strV(r, 'poster')),
        online: numV(r, 'visitor') || numV(r, 'hot_score'),
        areaName: strV(r, 'gamename') || '网易CC',
        liveStatus: true
      });
    }
    return items;
  }

  async getRecommendRooms(page: number): Promise<LivePageResult> {
    const start = (page - 1) * 24;
    const resp = await HttpClient.get(
      `https://cc.163.com/api/category/live/?format=json&start=${start}&size=24`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const items = this.parseLives(asArr(root['lives']));
    return { hasMore: items.length >= 20, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    const resp = await HttpClient.get('https://api.cc.163.com/v1/wapcc/gamecategory?catetype=0', this.headers());
    const root = asRec(JSON.parse(resp.body) as Object);
    const children: LiveSubCategory[] = [];
    const dataObj = asRec(root['data']);
    const catInfo = asRec(dataObj['category_info']);
    const src = asArr(catInfo['game_list']);
    for (let i = 0; i < src.length; i++) {
      const g = asRec(src[i]);
      const gid = strV(g, 'gametype');
      if (gid) {
        children.push({ id: gid, parentId: '0', name: strV(g, 'name'), pic: fixHttp(strV(g, 'cover')) });
      }
    }
    return [{ id: '0', name: '全部游戏', children }];
  }

  async getCategoryRooms(_parentId: string, areaId: string, page: number): Promise<LivePageResult> {
    const start = (page - 1) * 24;
    const resp = await HttpClient.get(
      `https://cc.163.com/api/category/${encodeURIComponent(areaId)}/?format=json&tag_id=0&start=${start}&size=24`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const items = this.parseLives(asArr(root['lives']));
    return { hasMore: items.length >= 20, items };
  }

  async searchRooms(keyword: string, page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://cc.163.com/search/anchor/?query=${encodeURIComponent(keyword)}&size=24&page=${page}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const webcc = asRec(root['webcc_anchor']);
    const items = this.parseLives(asArr(webcc['result']));
    return { hasMore: items.length >= 20, items };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const resp = await HttpClient.get(
      `https://api.cc.163.com/v1/activitylives/anchor/lives?anchor_ccid=${encodeURIComponent(roomId)}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const data = asRec(root['data']);
    const entry = asRec(data[roomId]);
    const channelId = strV(entry, 'channel_id');
    let title = `网易CC ${roomId}`;
    let userName = roomId;
    let avatar = '';
    let cover = '';
    let online = 0;
    let liveStatus = false;

    if (channelId) {
      const chResp = await HttpClient.get(
        `https://cc.163.com/live/channel/?channelids=${encodeURIComponent(channelId)}`,
        this.headers()
      );
      const chRoot = asRec(JSON.parse(chResp.body) as Object);
      const list = asArr(chRoot['data']);
      if (list.length > 0) {
        const info = asRec(list[0]);
        title = strV(info, 'title', title);
        userName = strV(info, 'nickname', userName);
        avatar = fixHttp(strV(info, 'purl'));
        cover = fixHttp(strV(info, 'cover'));
        online = numV(info, 'visitor');
        liveStatus = true;
      }
    }

    return {
      siteId: 'cc',
      roomId,
      realRoomId: roomId,
      title,
      userName,
      userAvatar: avatar,
      cover,
      online,
      areaName: '网易CC',
      introduction: '',
      notice: '',
      liveStatus,
      isRecord: false,
      url: `https://cc.163.com/${roomId}`,
      danmakuToken: '',
      danmakuExtra: {},
      headers: this.headers()
    };
  }

  async getPlayQualities(_detail: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [
      { quality: '原画', sortOrder: 100, code: '原画', extra: '' },
      { quality: '蓝光', sortOrder: 80, code: '蓝光', extra: '' },
      { quality: '超清', sortOrder: 60, code: '超清', extra: '' }
    ];
  }

  async getPlayUrls(detail: LiveRoomDetail, quality: LivePlayQuality): Promise<LivePlayLine[]> {
    const resp = await HttpClient.get(
      `https://vapi.cc.163.com/video_play_url/${encodeURIComponent(detail.realRoomId)}?src=webcc_h5&vbrmode=1&use_new_vbrmap=1&secure=1&vbrname=${encodeURIComponent(quality.code)}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const lines: LivePlayLine[] = [];
    const mainUrl = strV(root, 'videourl');
    const bakUrl = strV(root, 'bakvideourl');
    if (mainUrl) {
      lines.push({
        lineName: '主线路',
        url: mainUrl,
        format: mainUrl.includes('.m3u8') ? 'hls' : 'flv',
        headers: this.headers()
      });
    }
    if (bakUrl) {
      lines.push({
        lineName: '备用线路',
        url: bakUrl,
        format: bakUrl.includes('.m3u8') ? 'hls' : 'flv',
        headers: this.headers()
      });
    }
    lines.push({
      lineName: 'HLS 直连',
      url: `https://cgi.v.cc.163.com/redirect/video/${encodeURIComponent(detail.realRoomId)}.m3u8`,
      format: 'hls',
      headers: this.headers()
    });
    return lines;
  }
}

// ==================== 3. YY 直播 ====================
export class YySite implements LiveSite {
  readonly id: SiteId = 'yy';
  readonly name: string = 'YY 直播';
  private headers(): Record<string, string> {
    return { 'User-Agent': DEFAULT_DESKTOP_UA, 'Referer': 'https://www.yy.com/' };
  }

  async getRecommendRooms(page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://www.yy.com/more/page.action?page=${page}&pageSize=24&biz=other&subBiz=idx&moduleId=-1`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const list = asArr(asRec(root['data'])['data']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const r = asRec(list[i]);
      const sid = strV(r, 'sid');
      if (!sid) {
        continue;
      }
      items.push({
        siteId: 'yy',
        roomId: sid,
        title: strV(r, 'desc') || strV(r, 'name'),
        userName: strV(r, 'name'),
        userAvatar: fixHttp(strV(r, 'avatar')),
        cover: fixHttp(strV(r, 'thumb') || strV(r, 'img')),
        online: numV(r, 'users'),
        areaName: strV(r, 'biz') || 'YY直播',
        liveStatus: true
      });
    }
    return { hasMore: items.length >= 20, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    return [
      {
        id: 'yy_all',
        name: 'YY 分类',
        children: [
          { id: 'other,idx,-1', parentId: 'yy_all', name: '热门推荐', pic: '' },
          { id: 'dance,idx,-1', parentId: 'yy_all', name: '舞蹈', pic: '' },
          { id: 'sing,idx,-1', parentId: 'yy_all', name: '音乐', pic: '' },
          { id: 'talk,idx,-1', parentId: 'yy_all', name: '脱口秀', pic: '' },
          { id: 'game,idx,-1', parentId: 'yy_all', name: '游戏', pic: '' }
        ]
      }
    ];
  }

  async getCategoryRooms(_parentId: string, areaId: string, page: number): Promise<LivePageResult> {
    const p = areaId.split(',');
    const biz = p[0] || 'other';
    const subBiz = p[1] || 'idx';
    const modId = p[2] || '-1';
    const resp = await HttpClient.get(
      `https://www.yy.com/more/page.action?page=${page}&pageSize=24&biz=${encodeURIComponent(biz)}&subBiz=${encodeURIComponent(subBiz)}&moduleId=${encodeURIComponent(modId)}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const list = asArr(asRec(root['data'])['data']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const r = asRec(list[i]);
      const sid = strV(r, 'sid');
      if (!sid) {
        continue;
      }
      items.push({
        siteId: 'yy',
        roomId: sid,
        title: strV(r, 'desc') || strV(r, 'name'),
        userName: strV(r, 'name'),
        userAvatar: fixHttp(strV(r, 'avatar')),
        cover: fixHttp(strV(r, 'thumb')),
        online: numV(r, 'users'),
        areaName: biz,
        liveStatus: true
      });
    }
    return { hasMore: items.length >= 20, items };
  }

  async searchRooms(keyword: string, page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://www.yy.com/apiSearch/doSearch.json?q=${encodeURIComponent(keyword)}&t=120&n=${page}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const docs = asArr(asRec(asRec(root['data'])['searchResult'])['response']);
    const list = docs.length > 0 ? docs : asArr(asRec(asRec(root['data'])['searchResult'])['docs']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const r = asRec(list[i]);
      const sid = strV(r, 'sid') || strV(r, 'uid');
      if (!sid) {
        continue;
      }
      items.push({
        siteId: 'yy',
        roomId: sid,
        title: strV(r, 'liveDesc') || strV(r, 'name'),
        userName: strV(r, 'name'),
        userAvatar: fixHttp(strV(r, 'headurl')),
        cover: fixHttp(strV(r, 'thumb')),
        online: numV(r, 'users'),
        areaName: 'YY直播',
        liveStatus: strV(r, 'liveOn') !== '0'
      });
    }
    return { hasMore: items.length >= 15, items };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const resp = await HttpClient.get(
      `https://www.yy.com/api/liveInfoDetail/${encodeURIComponent(roomId)}/${encodeURIComponent(roomId)}/0`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const data = asRec(root['data']);
    const sid = strV(data, 'sid') || roomId;
    const ssid = strV(data, 'ssid') || sid;
    return {
      siteId: 'yy',
      roomId,
      realRoomId: `${sid}/${ssid}`,
      title: strV(data, 'title') || strV(data, 'desc') || `YY直播间 ${sid}`,
      userName: strV(data, 'name') || 'YY主播',
      userAvatar: fixHttp(strV(data, 'avatar')),
      cover: fixHttp(strV(data, 'thumb')),
      online: numV(data, 'users'),
      areaName: 'YY直播',
      introduction: '',
      notice: '',
      liveStatus: numV(data, 'type', 1) !== 0,
      isRecord: false,
      url: `https://www.yy.com/${sid}`,
      danmakuToken: '',
      danmakuExtra: {},
      headers: this.headers()
    };
  }

  async getPlayQualities(_detail: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [
      { quality: '蓝光 4M', sortOrder: 100, code: '4000', extra: '' },
      { quality: '高清 1.2M', sortOrder: 60, code: '1200', extra: '' }
    ];
  }

  async getPlayUrls(detail: LiveRoomDetail, quality: LivePlayQuality): Promise<LivePlayLine[]> {
    const parts = detail.realRoomId.split('/');
    const sid = parts[0] || detail.roomId;
    const ssid = parts[1] || sid;
    const resp = await HttpClient.get(
      `https://interface.yy.com/hls/new/get/${encodeURIComponent(sid)}/${encodeURIComponent(ssid)}/${encodeURIComponent(quality.code || '4000')}?source=wapyy&callback=`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const hls = strV(root, 'hls');
    const lines: LivePlayLine[] = [];
    if (hls) {
      lines.push({
        lineName: `YY HLS (${quality.quality})`,
        url: hls,
        format: 'hls',
        headers: this.headers()
      });
    }
    return lines;
  }
}

// ==================== 4. AcFun 直播 ====================
export class AcfunSite implements LiveSite {
  readonly id: SiteId = 'acfun';
  readonly name: string = 'AcFun';
  private headers(): Record<string, string> {
    return { 'User-Agent': DEFAULT_DESKTOP_UA, 'Referer': 'https://live.acfun.cn/' };
  }

  async getRecommendRooms(_page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get('https://live.acfun.cn/api/channel/list?count=30&pcursor=', this.headers());
    const root = asRec(JSON.parse(resp.body) as Object);
    const list = asArr(root['liveList']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const r = asRec(list[i]);
      const user = asRec(r['user']);
      const aid = strV(r, 'authorId') || strV(user, 'id');
      if (!aid) {
        continue;
      }
      const covers = asArr(r['coverUrls']);
      items.push({
        siteId: 'acfun',
        roomId: aid,
        title: strV(r, 'title'),
        userName: strV(user, 'name'),
        userAvatar: fixHttp(strV(user, 'headUrl')),
        cover: covers.length > 0 ? fixHttp(String(covers[0])) : '',
        online: numV(r, 'onlineCount'),
        areaName: strV(asRec(r['type']), 'name') || 'AcFun',
        liveStatus: true
      });
    }
    return { hasMore: false, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    return [{ id: '0', name: 'AcFun', children: [{ id: '0', parentId: '0', name: '全部直播', pic: '' }] }];
  }

  async getCategoryRooms(_p: string, _a: string, page: number): Promise<LivePageResult> {
    return this.getRecommendRooms(page);
  }

  async searchRooms(_keyword: string, _page: number): Promise<LivePageResult> {
    return { hasMore: false, items: [] };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const resp = await HttpClient.get(
      `https://live.acfun.cn/api/live/info?authorId=${encodeURIComponent(roomId)}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const user = asRec(root['user']);
    const covers = asArr(root['coverUrls']);
    return {
      siteId: 'acfun',
      roomId,
      realRoomId: roomId,
      title: strV(root, 'title') || `AcFun ${roomId}`,
      userName: strV(user, 'name') || roomId,
      userAvatar: fixHttp(strV(user, 'headUrl')),
      cover: covers.length > 0 ? fixHttp(String(covers[0])) : '',
      online: numV(root, 'onlineCount'),
      areaName: strV(asRec(root['type']), 'name') || 'AcFun',
      introduction: '',
      notice: '',
      liveStatus: !!strV(root, 'liveId'),
      isRecord: false,
      url: `https://live.acfun.cn/live/${roomId}`,
      danmakuToken: '',
      danmakuExtra: {},
      headers: this.headers()
    };
  }

  async getPlayQualities(_detail: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [{ quality: '原画', sortOrder: 100, code: '0', extra: '' }];
  }

  async getPlayUrls(detail: LiveRoomDetail, _quality: LivePlayQuality): Promise<LivePlayLine[]> {
    const did = `web_${Date.now().toString(16)}`;
    const loginResp = await HttpClient.postForm(
      'https://id.app.acfun.cn/rest/app/visitor/login',
      'sid=acfun.api.visitor',
      { 'User-Agent': DEFAULT_DESKTOP_UA, 'Cookie': `_did=${did}` }
    );
    const loginJson = asRec(JSON.parse(loginResp.body) as Object);
    const userId = strV(loginJson, 'userId');
    const st = strV(loginJson, 'acfun.api.visitor_st');
    if (!userId || !st) {
      return [];
    }
    const playResp = await HttpClient.postForm(
      `https://api.kuaishouzt.com/rest/zt/live/web/startPlay?subBiz=mainApp&kpn=ACFUN_APP&kpf=PC_WEB&userId=${encodeURIComponent(userId)}&did=${encodeURIComponent(did)}&acfun.api.visitor_st=${encodeURIComponent(st)}`,
      `authorId=${encodeURIComponent(detail.realRoomId)}&pullStreamType=FLV`,
      this.headers()
    );
    const playJson = asRec(JSON.parse(playResp.body) as Object);
    const data = asRec(playJson['data']);
    const videoPlayResStr = strV(data, 'videoPlayRes');
    const lines: LivePlayLine[] = [];
    if (videoPlayResStr) {
      const vp = asRec(JSON.parse(videoPlayResStr) as Object);
      const manifest = asArr(vp['liveAdaptiveManifest']);
      if (manifest.length > 0) {
        const reps = asArr(asRec(asRec(manifest[0])['adaptationSet'])['representation']);
        for (let i = 0; i < reps.length; i++) {
          const rep = asRec(reps[i]);
          const u = strV(rep, 'url');
          if (u) {
            lines.push({
              lineName: strV(rep, 'name') || `线路 ${i + 1}`,
              url: u,
              format: u.includes('.m3u8') ? 'hls' : 'flv',
              headers: this.headers()
            });
          }
        }
      }
    }
    return lines;
  }
}

// ==================== 5. 微博直播 (Weibo) ====================
export class WeiboSite implements LiveSite {
  readonly id: SiteId = 'weibo';
  readonly name: string = '微博直播';
  private cache: Map<string, LivePlayLine[]> = new Map<string, LivePlayLine[]>();
  private headers(): Record<string, string> {
    return { 'User-Agent': DEFAULT_DESKTOP_UA, 'Referer': 'https://weibo.com/' };
  }

  async getRecommendRooms(_page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      'https://weibo.com/l/!/2/wblive/pc_recommend/list.json?count=60&uid=',
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const list = asArr(asRec(root['data'])['list']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const r = asRec(list[i]);
      const lid = strV(r, 'live_id');
      if (!lid) {
        continue;
      }
      const user = asRec(r['user_info']);
      items.push({
        siteId: 'weibo',
        roomId: lid,
        title: strV(r, 'title') || strV(user, 'screen_name'),
        userName: strV(user, 'screen_name'),
        userAvatar: fixHttp(strV(user, 'avatar_large') || strV(user, 'profile_image_url')),
        cover: fixHttp(strV(r, 'cover')),
        online: numV(r, 'online_users') || numV(r, 'plays'),
        areaName: '微博直播',
        liveStatus: true
      });
    }
    return { hasMore: false, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    return [{ id: '0', name: '微博直播', children: [{ id: '0', parentId: '0', name: '公开推荐', pic: '' }] }];
  }

  async getCategoryRooms(_p: string, _a: string, page: number): Promise<LivePageResult> {
    return this.getRecommendRooms(page);
  }

  async searchRooms(keyword: string, page: number): Promise<LivePageResult> {
    const all = await this.getRecommendRooms(page);
    const kw = keyword.toLowerCase();
    return {
      hasMore: false,
      items: all.items.filter((x: LiveRoomItem) =>
        x.title.toLowerCase().includes(kw) || x.userName.toLowerCase().includes(kw)
      )
    };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const resp = await HttpClient.get(
      `https://weibo.com/l/!/2/wblive/room/show_pc_live.json?live_id=${encodeURIComponent(roomId)}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const data = asRec(root['data']);
    const item = asRec(data['item']);
    const user = asRec(item['user_info']);
    const lines: LivePlayLine[] = [];
    const hls = strV(item, 'live_ld') || strV(item, 'live_hd') || strV(item, 'live_origin');
    const flv = strV(item, 'live_flv_origin') || strV(item, 'live_flv_hd');
    const replay = strV(item, 'replay_origin_url') || strV(item, 'replay_hd_url');
    if (hls) {
      lines.push({ lineName: '微博 HLS', url: hls, format: 'hls', headers: this.headers() });
    }
    if (flv) {
      lines.push({ lineName: '微博 FLV', url: flv, format: 'flv', headers: this.headers() });
    }
    if (lines.length === 0 && replay) {
      lines.push({ lineName: '直播回放', url: replay, format: 'auto', headers: this.headers() });
    }
    this.cache.set(roomId, lines);
    return {
      siteId: 'weibo',
      roomId,
      realRoomId: roomId,
      title: strV(item, 'title') || `微博直播 ${roomId}`,
      userName: strV(user, 'screen_name') || '微博主播',
      userAvatar: fixHttp(strV(user, 'avatar_large')),
      cover: fixHttp(strV(item, 'cover')),
      online: numV(item, 'online_users'),
      areaName: '微博直播',
      introduction: '',
      notice: '',
      liveStatus: numV(item, 'status') === 1,
      isRecord: numV(item, 'status') !== 1 && !!replay,
      url: `https://weibo.com/l/wblive/p/show/${roomId}`,
      danmakuToken: '',
      danmakuExtra: {},
      headers: this.headers()
    };
  }

  async getPlayQualities(_detail: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [{ quality: '原画', sortOrder: 100, code: '0', extra: '' }];
  }

  async getPlayUrls(detail: LiveRoomDetail, _q: LivePlayQuality): Promise<LivePlayLine[]> {
    return this.cache.get(detail.roomId) ?? [];
  }
}

// ==================== 6. 映客直播 (Inke) ====================
export class InkeSite implements LiveSite {
  readonly id: SiteId = 'inke';
  readonly name: string = '映客直播';
  private cache: Map<string, LivePlayLine[]> = new Map<string, LivePlayLine[]>();
  private headers(): Record<string, string> {
    return { 'User-Agent': DEFAULT_DESKTOP_UA };
  }

  async getRecommendRooms(_page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get('https://service.inke.cn/api/live/simpleall', this.headers());
    const root = asRec(JSON.parse(resp.body) as Object);
    const lives = asArr(root['lives']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < Math.min(40, lives.length); i++) {
      const r = asRec(lives[i]);
      const creator = asRec(r['creator']);
      const uid = strV(creator, 'id');
      if (!uid) {
        continue;
      }
      items.push({
        siteId: 'inke',
        roomId: uid,
        title: strV(r, 'name') || strV(creator, 'nick'),
        userName: strV(creator, 'nick'),
        userAvatar: fixHttp(strV(creator, 'portrait')),
        cover: fixHttp(strV(creator, 'portrait')),
        online: numV(r, 'online_users'),
        areaName: strV(r, 'city') || '映客',
        liveStatus: true
      });
    }
    return { hasMore: false, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    return [{ id: '0', name: '映客', children: [{ id: '0', parentId: '0', name: '热门直播', pic: '' }] }];
  }

  async getCategoryRooms(_p: string, _a: string, page: number): Promise<LivePageResult> {
    return this.getRecommendRooms(page);
  }

  async searchRooms(keyword: string, page: number): Promise<LivePageResult> {
    const all = await this.getRecommendRooms(page);
    const kw = keyword.toLowerCase();
    return {
      hasMore: false,
      items: all.items.filter((x: LiveRoomItem) =>
        x.title.toLowerCase().includes(kw) || x.userName.toLowerCase().includes(kw)
      )
    };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const resp = await HttpClient.get(
      `https://service.inke.cn/api/live/now_publish?id=${encodeURIComponent(roomId)}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const live = asRec(root['live']);
    const creator = asRec(live['creator']);
    const lines: LivePlayLine[] = [];
    const addr = strV(live, 'stream_addr');
    if (addr) {
      lines.push({
        lineName: '映客主线路',
        url: addr,
        format: addr.includes('.m3u8') ? 'hls' : 'flv',
        headers: this.headers()
      });
    }
    this.cache.set(roomId, lines);
    return {
      siteId: 'inke',
      roomId,
      realRoomId: roomId,
      title: strV(live, 'name') || `映客 ${roomId}`,
      userName: strV(creator, 'nick') || roomId,
      userAvatar: fixHttp(strV(creator, 'portrait')),
      cover: fixHttp(strV(creator, 'portrait')),
      online: numV(live, 'online_users'),
      areaName: '映客直播',
      introduction: '',
      notice: '',
      liveStatus: lines.length > 0,
      isRecord: false,
      url: `https://www.inke.cn/live.html?uid=${roomId}`,
      danmakuToken: '',
      danmakuExtra: {},
      headers: this.headers()
    };
  }

  async getPlayQualities(_d: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [{ quality: '原画', sortOrder: 100, code: '0', extra: '' }];
  }

  async getPlayUrls(detail: LiveRoomDetail, _q: LivePlayQuality): Promise<LivePlayLine[]> {
    return this.cache.get(detail.roomId) ?? [];
  }
}

// ==================== 7. 百度直播 (BaiduLive) ====================
export class BaiduLiveSite implements LiveSite {
  readonly id: SiteId = 'baidulive';
  readonly name: string = '百度直播';
  private cache: Map<string, LivePlayLine[]> = new Map<string, LivePlayLine[]>();

  async getRecommendRooms(page: number): Promise<LivePageResult> {
    const fields: Record<string, string> = {
      'channel_id': 'rec',
      'pn': String(page),
      'rn': '20'
    };
    const keys = Object.keys(fields).sort();
    const joined = keys.map((k: string) => `${k}=${fields[k]}`).join('&');
    const sign = md5Hex(`${joined}CtmXzYPtdE58nCCcvqM0ectyqW3N5rfY`);
    const form = `${joined}&sign=${sign}`;
    const resp = await HttpClient.postForm('https://tiebac.baidu.com/livefeed/feed', form, {
      'User-Agent': DEFAULT_DESKTOP_UA
    });
    const root = asRec(JSON.parse(resp.body) as Object);
    const list = asArr(asRec(root['data'])['list']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const r = asRec(list[i]);
      const rid = strV(r, 'room_id') || strV(r, 'id');
      if (!rid) {
        continue;
      }
      items.push({
        siteId: 'baidulive',
        roomId: rid,
        title: strV(r, 'title'),
        userName: strV(asRec(r['author']), 'name') || strV(r, 'author_name'),
        userAvatar: fixHttp(strV(asRec(r['author']), 'avatar')),
        cover: fixHttp(strV(r, 'cover')),
        online: numV(r, 'online_num'),
        areaName: '百度直播',
        liveStatus: true
      });
    }
    return { hasMore: items.length >= 15, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    return [{ id: '0', name: '百度直播', children: [{ id: 'rec', parentId: '0', name: '推荐', pic: '' }] }];
  }

  async getCategoryRooms(_p: string, _a: string, page: number): Promise<LivePageResult> {
    return this.getRecommendRooms(page);
  }

  async searchRooms(_kw: string, _page: number): Promise<LivePageResult> {
    return { hasMore: false, items: [] };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const dataParam = encodeURIComponent(JSON.stringify({ 'room_id': roomId }));
    const resp = await HttpClient.get(
      `https://mbd.baidu.com/searchbox?cmd=371&action=star&service=bdbox&osname=pc&data=${dataParam}`,
      { 'User-Agent': DEFAULT_DESKTOP_UA }
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const data = asRec(asRec(root['data'])['room_info']);
    const anchor = asRec(asRec(root['data'])['anchor_info']);
    const lines: LivePlayLine[] = [];
    const playInfo = asRec(asRec(root['data'])['play_info']);
    const hls = strV(playInfo, 'hls') || strV(playInfo, 'm3u8');
    const flv = strV(playInfo, 'flv');
    if (hls) {
      lines.push({ lineName: '百度 HLS', url: hls, format: 'hls', headers: { 'User-Agent': DEFAULT_DESKTOP_UA } });
    }
    if (flv) {
      lines.push({ lineName: '百度 FLV', url: flv, format: 'flv', headers: { 'User-Agent': DEFAULT_DESKTOP_UA } });
    }
    this.cache.set(roomId, lines);
    return {
      siteId: 'baidulive',
      roomId,
      realRoomId: roomId,
      title: strV(data, 'title') || `百度直播 ${roomId}`,
      userName: strV(anchor, 'name') || roomId,
      userAvatar: fixHttp(strV(anchor, 'avatar')),
      cover: fixHttp(strV(data, 'cover')),
      online: numV(data, 'online_num'),
      areaName: '百度直播',
      introduction: '',
      notice: '',
      liveStatus: lines.length > 0,
      isRecord: false,
      url: `https://live.baidu.com/m/media/pclive/pchome/live.html?room_id=${roomId}`,
      danmakuToken: '',
      danmakuExtra: {},
      headers: { 'User-Agent': DEFAULT_DESKTOP_UA }
    };
  }

  async getPlayQualities(_d: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [{ quality: '原画', sortOrder: 100, code: '0', extra: '' }];
  }

  async getPlayUrls(detail: LiveRoomDetail, _q: LivePlayQuality): Promise<LivePlayLine[]> {
    return this.cache.get(detail.roomId) ?? [];
  }
}

// ==================== 8. 猫耳 FM (Missevan 语音直播) ====================
export class MissevanSite implements LiveSite {
  readonly id: SiteId = 'missevan';
  readonly name: string = '猫耳 FM';
  private cache: Map<string, LivePlayLine[]> = new Map<string, LivePlayLine[]>();
  private headers(): Record<string, string> {
    return { 'User-Agent': DEFAULT_DESKTOP_UA, 'Referer': 'https://fm.missevan.com/' };
  }

  async getRecommendRooms(page: number): Promise<LivePageResult> {
    const resp = await HttpClient.get(
      `https://fm.missevan.com/api/v2/live/list?p=${page}&page_size=24&order=1`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const list = asArr(asRec(root['info'])['Datas']);
    const items: LiveRoomItem[] = [];
    for (let i = 0; i < list.length; i++) {
      const r = asRec(list[i]);
      const id = strV(r, 'id');
      if (!id) {
        continue;
      }
      items.push({
        siteId: 'missevan',
        roomId: id,
        title: strV(r, 'name'),
        userName: strV(r, 'creator_username'),
        userAvatar: fixHttp(strV(r, 'iconurl')),
        cover: fixHttp(strV(r, 'cover_url')),
        online: numV(r, 'accumulation'),
        areaName: '猫耳语音',
        liveStatus: true
      });
    }
    return { hasMore: items.length >= 20, items };
  }

  async getCategories(): Promise<LiveCategory[]> {
    return [{ id: '0', name: '猫耳 FM', children: [{ id: '0', parentId: '0', name: '热门语音', pic: '' }] }];
  }

  async getCategoryRooms(_p: string, _a: string, page: number): Promise<LivePageResult> {
    return this.getRecommendRooms(page);
  }

  async searchRooms(_kw: string, _page: number): Promise<LivePageResult> {
    return { hasMore: false, items: [] };
  }

  async getRoomDetail(roomId: string): Promise<LiveRoomDetail> {
    const resp = await HttpClient.get(
      `https://fm.missevan.com/api/v2/live/${encodeURIComponent(roomId)}`,
      this.headers()
    );
    const root = asRec(JSON.parse(resp.body) as Object);
    const room = asRec(asRec(root['info'])['room']);
    const channel = asRec(room['channel']);
    const lines: LivePlayLine[] = [];
    const hls = strV(channel, 'hls_pull_url');
    const flv = strV(channel, 'flv_pull_url');
    if (hls) {
      lines.push({ lineName: '猫耳 HLS', url: hls, format: 'hls', headers: this.headers() });
    }
    if (flv) {
      lines.push({ lineName: '猫耳 FLV', url: flv, format: 'flv', headers: this.headers() });
    }
    this.cache.set(roomId, lines);
    return {
      siteId: 'missevan',
      roomId,
      realRoomId: roomId,
      title: strV(room, 'name') || `猫耳 FM ${roomId}`,
      userName: strV(asRec(room['creator']), 'username') || '主播',
      userAvatar: fixHttp(strV(asRec(room['creator']), 'iconurl')),
      cover: fixHttp(strV(room, 'cover_url')),
      online: numV(asRec(room['statistics']), 'online'),
      areaName: '猫耳 FM',
      introduction: strV(room, 'announcement'),
      notice: '',
      liveStatus: numV(asRec(room['status']), 'open') === 1,
      isRecord: false,
      url: `https://fm.missevan.com/live/${roomId}`,
      danmakuToken: '',
      danmakuExtra: {},
      headers: this.headers()
    };
  }

  async getPlayQualities(_d: LiveRoomDetail): Promise<LivePlayQuality[]> {
    return [{ quality: '原音', sortOrder: 100, code: '0', extra: '' }];
  }

  async getPlayUrls(detail: LiveRoomDetail, _q: LivePlayQuality): Promise<LivePlayLine[]> {
    return this.cache.get(detail.roomId) ?? [];
  }
}
