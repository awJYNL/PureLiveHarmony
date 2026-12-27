import { SiteId } from '../../model/LiveModels';
import { DEFAULT_DESKTOP_UA, HttpClient } from '../net/HttpClient';

export interface ParsedRoomLink {
  siteId: SiteId;
  roomId: string;
  sourceUrl: string;
}

interface SimpleUri {
  scheme: string;
  host: string;
  path: string;
  segments: string[];
}

const HUYA_RESERVED: Set<string> = new Set<string>([
  'g', 'l', 'cache.php', 'index.html', 'myfollow', 'search', 'video', 'v', 'download'
]);

const DOUYU_RESERVED: Set<string> = new Set<string>([
  'room', 'member', 'cms', 'directory', 'search', 'topic', 'g_all'
]);

function parseSimpleUri(raw: string): SimpleUri | null {
  const m = raw.trim().match(/^(https?):\/\/([^\/?#]+)([^?#]*)/i);
  if (!m) {
    return null;
  }
  const scheme = m[1].toLowerCase();
  const hostWithPort = m[2].toLowerCase();
  if (hostWithPort.includes('@')) {
    return null;
  }
  const colonIdx = hostWithPort.indexOf(':');
  const host = colonIdx >= 0 ? hostWithPort.substring(0, colonIdx) : hostWithPort;
  const path = m[3] || '/';
  const rawSegs = path.split('/');
  const segments: string[] = [];
  for (let i = 0; i < rawSegs.length; i++) {
    const s = rawSegs[i].trim();
    if (s.length > 0) {
      segments.push(s);
    }
  }
  return { scheme, host, path, segments };
}

function hostMatches(host: string, domain: string): boolean {
  return host === domain || host.endsWith(`.${domain}`);
}

/**
 * Multi-platform live room link & share-text parser faithfully ported from PureLive links.dart.
 * Supports:
 * - Bilibili: live.bilibili.com/{id}, /h5/{id}, /blanc/{id}, www.bilibili.com/{id}, b23.tv short links
 * - Douyu: www.douyu.com/{id}, m.douyu.com/{id}, /room/share/{id}, alias pages
 * - Huya: www.huya.com/{id}, m.huya.com/{id}, letter alias pages
 * - Douyin: live.douyin.com/{web_rid}, www.douyin.com/{digits}, webcast.amemv.com/.../reflow/{id}, v.douyin.com short links
 */
export class RoomLinkParser {
  static extractCandidateUrls(text: string): string[] {
    const regex = /(?:https?:\/\/|www\.|(?:[a-z0-9-]+\.)+(?:com|cn|tv|net|org)\/)[^\s<>]*/gi;
    const matches = text.match(regex);
    if (!matches) {
      return [];
    }
    const out: string[] = [];
    const seen = new Set<string>();
    for (let i = 0; i < matches.length; i++) {
      let candidate = matches[i].trim();
      if (!/^https?:\/\//i.test(candidate)) {
        candidate = `https://${candidate}`;
      }
      // Drop glued Chinese share-copy prose after URL
      const cnIdx = candidate.search(/[，。！？、；：）》」』”’]/);
      if (cnIdx > 0) {
        candidate = candidate.substring(0, cnIdx);
      }
      candidate = candidate.replace(/[,!?;:)\]}"']+$/g, '');
      const uri = parseSimpleUri(candidate);
      if (!uri || !uri.host) {
        continue;
      }
      if (!seen.has(candidate)) {
        seen.add(candidate);
        out.push(candidate);
      }
    }
    return out;
  }

  static parseDirectUrl(url: string): ParsedRoomLink | null {
    const uri = parseSimpleUri(url);
    if (!uri) {
      return null;
    }
    const host = uri.host;
    const segs = uri.segments;

    // 1. Bilibili
    if (host === 'live.bilibili.com' && segs.length > 0) {
      let idStr = segs[0];
      if ((idStr === 'h5' || idStr === 'blanc') && segs.length >= 2) {
        idStr = segs[1];
      }
      if (/^\d{1,18}$/.test(idStr) && Number(idStr) > 0) {
        return { siteId: 'bilibili', roomId: String(Number(idStr)), sourceUrl: url };
      }
    }
    if ((host === 'www.bilibili.com' || host === 'bilibili.com') && segs.length === 1) {
      if (/^\d{1,18}$/.test(segs[0]) && Number(segs[0]) > 0) {
        return { siteId: 'bilibili', roomId: String(Number(segs[0])), sourceUrl: url };
      }
    }

    // 2. Douyu
    if (hostMatches(host, 'douyu.com') && segs.length > 0) {
      if (segs.length >= 3 && segs[0] === 'room' && segs[1] === 'share' && /^\d+$/.test(segs[2])) {
        return { siteId: 'douyu', roomId: segs[2], sourceUrl: url };
      }
      if (/^\d+$/.test(segs[0])) {
        return { siteId: 'douyu', roomId: segs[0], sourceUrl: url };
      }
    }

    // 3. Huya
    if (hostMatches(host, 'huya.com') && segs.length > 0) {
      const first = segs[0];
      if (/^\d+$/.test(first)) {
        return { siteId: 'huya', roomId: first, sourceUrl: url };
      }
    }

    // 4. Douyin
    if (host === 'live.douyin.com' && segs.length > 0) {
      const first = segs[0];
      if (first.toLowerCase() !== 'webcast' && /^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$/.test(first)) {
        return { siteId: 'douyin', roomId: first, sourceUrl: url };
      }
    }
    if (host === 'www.douyin.com' && segs.length === 1 && /^\d{1,20}$/.test(segs[0])) {
      return { siteId: 'douyin', roomId: segs[0], sourceUrl: url };
    }
    if (host === 'webcast.amemv.com') {
      const m = uri.path.match(/\/reflow\/(\d+)/);
      if (m && m[1]) {
        return { siteId: 'douyin', roomId: m[1], sourceUrl: url };
      }
    }

    // 5. Kuaishou: live.kuaishou.com/u/{id}
    if (hostMatches(host, 'kuaishou.com') && segs.length >= 2 && segs[0] === 'u') {
      return { siteId: 'kuaishou', roomId: segs[1], sourceUrl: url };
    }

    // 6. NetEase CC: cc.163.com/{id}
    if (host === 'cc.163.com' && segs.length >= 1 && /^\d+$/.test(segs[0])) {
      return { siteId: 'cc', roomId: segs[0], sourceUrl: url };
    }

    // 7. YY: www.yy.com/{id}
    if (hostMatches(host, 'yy.com') && segs.length >= 1 && /^\d+$/.test(segs[0])) {
      return { siteId: 'yy', roomId: segs[0], sourceUrl: url };
    }

    // 8. AcFun: live.acfun.cn/live/{id}
    if (host === 'live.acfun.cn' && segs.length >= 2 && segs[0] === 'live' && /^\d+$/.test(segs[1])) {
      return { siteId: 'acfun', roomId: segs[1], sourceUrl: url };
    }

    // 9. Weibo: weibo.com/l/wblive/p/show/{liveId}
    if (hostMatches(host, 'weibo.com') && uri.path.includes('/wblive/p/show/')) {
      const m = uri.path.match(/\/wblive\/p\/show\/([^\/?#]+)/);
      if (m && m[1]) {
        return { siteId: 'weibo', roomId: m[1], sourceUrl: url };
      }
    }

    // 10. Inke: inke.cn/live.html?uid={id}
    if (hostMatches(host, 'inke.cn')) {
      const m = url.match(/[?&]uid=(\d+)/);
      if (m && m[1]) {
        return { siteId: 'inke', roomId: m[1], sourceUrl: url };
      }
    }

    // 11. BaiduLive: live.baidu.com/...room_id={id}
    if (hostMatches(host, 'baidu.com')) {
      const m = url.match(/[?&]room_id=(\d+)/);
      if (m && m[1]) {
        return { siteId: 'baidulive', roomId: m[1], sourceUrl: url };
      }
    }

    // 12. Missevan: fm.missevan.com/live/{id}
    if (hostMatches(host, 'missevan.com') && segs.length >= 2 && segs[0] === 'live' && /^\d+$/.test(segs[1])) {
      return { siteId: 'missevan', roomId: segs[1], sourceUrl: url };
    }

    // 13. Twitch: twitch.tv/{login}
    if (hostMatches(host, 'twitch.tv') && segs.length === 1 && /^[A-Za-z0-9_]{2,30}$/.test(segs[0])) {
      return { siteId: 'twitch', roomId: segs[0].toLowerCase(), sourceUrl: url };
    }

    // 14. YouTube: youtube.com/watch?v={id}, youtu.be/{id}, youtube.com/live/{id}, youtube.com/@handle/live
    if (host === 'youtu.be' && segs.length >= 1 && /^[A-Za-z0-9_-]{11}$/.test(segs[0])) {
      return { siteId: 'youtube', roomId: segs[0], sourceUrl: url };
    }
    if (hostMatches(host, 'youtube.com')) {
      const vm = url.match(/[?&]v=([A-Za-z0-9_-]{11})/);
      if (vm && vm[1]) {
        return { siteId: 'youtube', roomId: vm[1], sourceUrl: url };
      }
      if (segs.length >= 2 && segs[0] === 'live' && /^[A-Za-z0-9_-]{11}$/.test(segs[1])) {
        return { siteId: 'youtube', roomId: segs[1], sourceUrl: url };
      }
      if (segs.length >= 1 && segs[0].startsWith('@')) {
        return { siteId: 'youtube', roomId: segs[0], sourceUrl: url };
      }
      if (segs.length >= 2 && segs[0] === 'channel' && segs[1].startsWith('UC')) {
        return { siteId: 'youtube', roomId: segs[1], sourceUrl: url };
      }
    }

    // 15. CHZZK: chzzk.naver.com/live/{hexId}
    if (host === 'chzzk.naver.com' && segs.length >= 2 && (segs[0] === 'live' || segs[0] === 'channels')) {
      return { siteId: 'chzzk', roomId: segs[1].toLowerCase(), sourceUrl: url };
    }

    // 16. SOOP: play.sooplive.com/{bjid} or afreecatv.com/{bjid}
    if ((hostMatches(host, 'sooplive.com') || hostMatches(host, 'sooplive.co.kr') || hostMatches(host, 'afreecatv.com')) && segs.length >= 1) {
      return { siteId: 'soop', roomId: segs[0].toLowerCase(), sourceUrl: url };
    }

    // 17. Kick: kick.com/{slug}
    if (hostMatches(host, 'kick.com') && segs.length === 1 && /^[A-Za-z0-9_-]{2,40}$/.test(segs[0])) {
      return { siteId: 'kick', roomId: segs[0].toLowerCase(), sourceUrl: url };
    }

    // 18. TwitCasting: twitcasting.tv/{id}
    if (hostMatches(host, 'twitcasting.tv') && segs.length >= 1) {
      return { siteId: 'twitcasting', roomId: segs[0].toLowerCase(), sourceUrl: url };
    }

    // 19. SHOWROOM: showroom-live.com/r/{key} or room_id={id}
    if (hostMatches(host, 'showroom-live.com')) {
      const rm = url.match(/[?&]room_id=(\d+)/);
      if (rm && rm[1]) {
        return { siteId: 'showroom', roomId: rm[1], sourceUrl: url };
      }
    }

    return null;
  }

  static needsShortLinkResolve(url: string): boolean {
    const uri = parseSimpleUri(url);
    if (!uri) {
      return false;
    }
    const host = uri.host;
    if (hostMatches(host, 'b23.tv')) {
      return true;
    }
    if (host === 'v.douyin.com' && uri.segments.length > 0) {
      return true;
    }
    if (hostMatches(host, 'douyu.com') && uri.segments.length === 1) {
      const alias = uri.segments[0].toLowerCase();
      return !/^\d+$/.test(alias) && !alias.startsWith('g_') && !DOUYU_RESERVED.has(alias);
    }
    if (hostMatches(host, 'huya.com') && uri.segments.length >= 1) {
      const alias = uri.segments[0].toLowerCase();
      return !/^\d+$/.test(alias) && /^[a-z0-9_-]+$/.test(alias) && !HUYA_RESERVED.has(alias);
    }
    return false;
  }

  private static async followOneRedirect(url: string): Promise<string> {
    try {
      const resp = await HttpClient.getNoRedirect(url, {
        'User-Agent': DEFAULT_DESKTOP_UA,
        'Accept': 'text/html,application/xhtml+xml,*/*'
      });
      const loc = resp.headers['location'] ?? '';
      if (loc) {
        if (loc.startsWith('http://') || loc.startsWith('https://')) {
          return loc;
        }
        const base = parseSimpleUri(url);
        if (base && loc.startsWith('/')) {
          return `${base.scheme}://${base.host}${loc}`;
        }
      }
    } catch (_e) {
      // fall through
    }
    return '';
  }

  private static async resolveDouyinReflow(roomId: string): Promise<string> {
    try {
      const resp = await HttpClient.get(
        `https://webcast.amemv.com/webcast/room/reflow/info/?room_id=${encodeURIComponent(roomId)}&verifyFp=&type_id=0&live_id=1&sec_user_id=&app_id=1128`,
        { 'User-Agent': DEFAULT_DESKTOP_UA }
      );
      const parsed = JSON.parse(resp.body) as Record<string, Object>;
      const data = parsed['data'] as Record<string, Object>;
      const room = data ? (data['room'] as Record<string, Object>) : undefined;
      const owner = room ? (room['owner'] as Record<string, Object>) : undefined;
      if (owner && owner['web_rid']) {
        return String(owner['web_rid']);
      }
    } catch (_e) {
      // fall back to roomId itself (DouyinSite.getRoomDetail supports 17+ digit room_id)
    }
    return roomId;
  }

  static async resolveUrl(url: string): Promise<ParsedRoomLink | null> {
    const direct = RoomLinkParser.parseDirectUrl(url);
    if (direct) {
      if (direct.siteId === 'douyin' && url.includes('webcast.amemv.com')) {
        const webRid = await RoomLinkParser.resolveDouyinReflow(direct.roomId);
        return { siteId: 'douyin', roomId: webRid, sourceUrl: url };
      }
      return direct;
    }

    const uri = parseSimpleUri(url);
    if (!uri) {
      return null;
    }

    // Huya letter alias (e.g. https://www.huya.com/lpl)
    if (hostMatches(uri.host, 'huya.com') && uri.segments.length >= 1) {
      const alias = uri.segments[0];
      try {
        const resp = await HttpClient.get(`https://www.huya.com/${encodeURIComponent(alias)}`, {
          'User-Agent': DEFAULT_DESKTOP_UA
        });
        const m = resp.body.match(/"profileRoom"\s*:\s*(\d+)/) || resp.body.match(/lp\s*:\s*(\d+)/);
        if (m && m[1]) {
          return { siteId: 'huya', roomId: m[1], sourceUrl: url };
        }
      } catch (_e) {
        // ignore
      }
      return null;
    }

    // Follow up to 4 redirects for b23.tv / v.douyin.com / douyu alias
    let current = url;
    for (let hop = 0; hop < 4; hop++) {
      const next = await RoomLinkParser.followOneRedirect(current);
      if (!next) {
        break;
      }
      const parsed = RoomLinkParser.parseDirectUrl(next);
      if (parsed) {
        if (parsed.siteId === 'douyin' && next.includes('webcast.amemv.com')) {
          const webRid = await RoomLinkParser.resolveDouyinReflow(parsed.roomId);
          return { siteId: 'douyin', roomId: webRid, sourceUrl: url };
        }
        return { siteId: parsed.siteId, roomId: parsed.roomId, sourceUrl: url };
      }
      const reflowMatch = next.match(/\/reflow\/(\d+)/);
      if (reflowMatch && reflowMatch[1]) {
        const webRid = await RoomLinkParser.resolveDouyinReflow(reflowMatch[1]);
        return { siteId: 'douyin', roomId: webRid, sourceUrl: url };
      }
      current = next;
    }

    // Fallback: fetch full page for Douyu alias or short link final HTML
    try {
      const resp = await HttpClient.get(current, { 'User-Agent': DEFAULT_DESKTOP_UA });
      const douyuMatch = resp.body.match(/window\.room_id\s*=\s*(\d+)/);
      if (douyuMatch && douyuMatch[1] && hostMatches(uri.host, 'douyu.com')) {
        return { siteId: 'douyu', roomId: douyuMatch[1], sourceUrl: url };
      }
      const dyWebRid = resp.body.match(/"web_rid"\s*:\s*"(\d+)"/);
      if (dyWebRid && dyWebRid[1] && (uri.host === 'v.douyin.com' || hostMatches(uri.host, 'douyin.com'))) {
        return { siteId: 'douyin', roomId: dyWebRid[1], sourceUrl: url };
      }
    } catch (_e) {
      // ignore
    }

    return null;
  }

  static async parseAllLinks(text: string): Promise<ParsedRoomLink[]> {
    const urls = RoomLinkParser.extractCandidateUrls(text);
    const results: ParsedRoomLink[] = [];
    const seen = new Set<string>();
    for (let i = 0; i < urls.length; i++) {
      const resolved = await RoomLinkParser.resolveUrl(urls[i]);
      if (resolved) {
        const key = `${resolved.siteId}:${resolved.roomId}`;
        if (!seen.has(key)) {
          seen.add(key);
          results.push(resolved);
        }
      }
    }
    return results;
  }
}
