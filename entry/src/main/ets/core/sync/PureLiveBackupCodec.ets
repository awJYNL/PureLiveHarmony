import {
  AppSettings,
  FollowRecord,
  HistoryRecord,
  makeRoomKey,
  SiteId,
  WebDavProfile
} from '../../model/LiveModels';

export type BackupFormatKind = 'purelive_v4' | 'purelive_v3' | 'harmony_v1';

export interface ParsedBackupData {
  format: BackupFormatKind;
  backupVersion: number;
  followsOnly: boolean;
  follows: FollowRecord[];
  unsupportedFollowCount: number;
  history: HistoryRecord[];
  tags: string[];
  shieldKeywords: string[];
  webDavProfiles: WebDavProfile[];
  siteCookies: Record<string, string>;
}

const SUPPORTED_SITE_MAP: Record<string, SiteId> = {
  'bilibili': 'bilibili',
  'bili': 'bilibili',
  'douyu': 'douyu',
  'huya': 'huya',
  'douyin': 'douyin',
  'kuaishou': 'kuaishou',
  'cc': 'cc',
  'netease_cc': 'cc',
  'yy': 'yy',
  'acfun': 'acfun',
  'weibo': 'weibo',
  'inke': 'inke',
  'baidulive': 'baidulive',
  'baidu': 'baidulive',
  'missevan': 'missevan',
  'twitch': 'twitch',
  'youtube': 'youtube',
  'chzzk': 'chzzk',
  'soop': 'soop',
  'afreeca': 'soop',
  'afreecatv': 'soop',
  'kick': 'kick',
  'twitcasting': 'twitcasting',
  'showroom': 'showroom',
  'iptv': 'iptv'
};

export function normalizeSiteId(raw: string): SiteId | null {
  const key = raw.trim().toLowerCase();
  if (!key) {
    return null;
  }
  return SUPPORTED_SITE_MAP[key] ?? null;
}

function asRecord(val: Object | null | undefined): Record<string, Object> | null {
  if (val && typeof val === 'object' && !Array.isArray(val)) {
    return val as Record<string, Object>;
  }
  return null;
}

function readStr(obj: Record<string, Object>, key: string): string {
  const v = obj[key];
  if (v === undefined || v === null) {
    return '';
  }
  return String(v).trim();
}

function parseOnlineNumber(raw: string): number {
  const s = raw.trim();
  if (!s) {
    return 0;
  }
  const wanMatch = s.match(/^([\d.]+)\s*万$/);
  if (wanMatch) {
    const n = parseFloat(wanMatch[1]);
    return isNaN(n) ? 0 : Math.round(n * 10000);
  }
  const yiMatch = s.match(/^([\d.]+)\s*亿$/);
  if (yiMatch) {
    const n = parseFloat(yiMatch[1]);
    return isNaN(n) ? 0 : Math.round(n * 100000000);
  }
  const cleaned = s.replace(/,/g, '');
  const n = parseInt(cleaned, 10);
  return isNaN(n) || n < 0 ? 0 : n;
}

/**
 * Unwraps PureLive's 3 historical list encodings:
 * 1) JSON array of objects
 * 2) JSON array of JSON strings
 * 3) JSON string wrapping `{"list": [...]}` or `[...]`
 */
function unwrapObjectList(raw: Object | null | undefined): Record<string, Object>[] {
  if (raw === undefined || raw === null) {
    return [];
  }
  let cur: Object = raw;
  if (typeof cur === 'string') {
    const trimmed = cur.trim();
    if (!trimmed) {
      return [];
    }
    try {
      cur = JSON.parse(trimmed) as Object;
    } catch (_e) {
      return [];
    }
  }
  const wrapper = asRecord(cur);
  if (wrapper && wrapper['list'] !== undefined) {
    cur = wrapper['list'];
  }
  if (!Array.isArray(cur)) {
    return [];
  }
  const arr = cur as Object[];
  const out: Record<string, Object>[] = [];
  for (let i = 0; i < arr.length; i++) {
    let item = arr[i];
    if (typeof item === 'string') {
      try {
        item = JSON.parse(item) as Object;
      } catch (_e) {
        continue;
      }
    }
    const rec = asRecord(item);
    if (rec) {
      out.push(rec);
    }
  }
  return out;
}

function parseStringList(raw: Object | null | undefined): string[] {
  if (!Array.isArray(raw)) {
    return [];
  }
  const arr = raw as Object[];
  const out: string[] = [];
  const seen = new Set<string>();
  for (let i = 0; i < arr.length; i++) {
    const text = String(arr[i] ?? '').trim();
    const low = text.toLowerCase();
    if (text && !seen.has(low)) {
      seen.add(low);
      out.push(text);
    }
  }
  return out;
}

function parseLiveRoomToFollow(
  obj: Record<string, Object>,
  roomTagNameMap: Record<string, string>
): FollowRecord | null {
  const rawSite = readStr(obj, 'siteId') || readStr(obj, 'platform');
  const siteId = normalizeSiteId(rawSite);
  const roomId = readStr(obj, 'roomId');
  if (!siteId || !roomId) {
    return null;
  }

  const userName = readStr(obj, 'userName') || readStr(obj, 'nick') || roomId;
  const userAvatar = readStr(obj, 'userAvatar') || readStr(obj, 'avatar');
  const title = readStr(obj, 'title');
  const cover = readStr(obj, 'cover');
  const areaName = readStr(obj, 'areaName') || readStr(obj, 'area');

  let liveStatus = false;
  let isRecord = false;
  const lsRaw = obj['liveStatus'];
  if (typeof lsRaw === 'boolean') {
    liveStatus = lsRaw;
    isRecord = obj['isRecord'] === true;
  } else if (typeof lsRaw === 'number') {
    // PureLive enum LiveStatus: 0=live, 1=offline, 2=replay, 3=unknown, 4=banned, 5=carousel
    liveStatus = lsRaw === 0;
    isRecord = lsRaw === 2;
  } else {
    isRecord = obj['isRecord'] === true;
    liveStatus = obj['status'] === true && !isRecord;
  }

  const onlineNum = typeof obj['online'] === 'number'
    ? (obj['online'] as number)
    : parseOnlineNumber(
      readStr(obj, 'onlineViewers') || readStr(obj, 'popularity') || readStr(obj, 'watching')
    );

  const key = makeRoomKey(siteId, roomId);
  const now = Date.now();
  const addedAt = typeof obj['addedAt'] === 'number' ? (obj['addedAt'] as number) : now;
  const updatedAt = typeof obj['updatedAt'] === 'number' ? (obj['updatedAt'] as number) : now;
  const tag = readStr(obj, 'tag') || roomTagNameMap[key] || roomTagNameMap[key.toLowerCase()] || roomTagNameMap[roomId] || '';
  const note = readStr(obj, 'note');
  const pinned = obj['pinned'] === true;

  return {
    key,
    siteId,
    roomId,
    userName,
    userAvatar,
    title,
    cover,
    areaName,
    liveStatus,
    isRecord,
    online: onlineNum,
    addedAt,
    updatedAt,
    tag: tag || undefined,
    note: note || undefined,
    pinned: pinned || undefined
  };
}

function parseLiveRoomToHistory(obj: Record<string, Object>): HistoryRecord | null {
  const rawSite = readStr(obj, 'siteId') || readStr(obj, 'platform');
  const siteId = normalizeSiteId(rawSite);
  const roomId = readStr(obj, 'roomId');
  if (!siteId || !roomId) {
    return null;
  }
  const userName = readStr(obj, 'userName') || readStr(obj, 'nick') || roomId;
  const userAvatar = readStr(obj, 'userAvatar') || readStr(obj, 'avatar');
  const title = readStr(obj, 'title');
  const cover = readStr(obj, 'cover');
  const areaName = readStr(obj, 'areaName') || readStr(obj, 'area');
  const watchedRaw = obj['watchedAt'] ?? obj['lastWatchedAt'];
  const watchedAt = typeof watchedRaw === 'number' && watchedRaw > 0 ? watchedRaw : Date.now();
  return {
    key: makeRoomKey(siteId, roomId),
    siteId,
    roomId,
    userName,
    userAvatar,
    title,
    cover,
    areaName,
    watchedAt,
    streamUrl: readStr(obj, 'streamUrl')
  };
}

interface TagMappingResult {
  names: string[];
  roomTagNameMap: Record<string, string>;
}

interface ExportTagJson {
  id: string;
  name: string;
  description: string;
  order: number;
}

interface ExportFavoriteRoomJson {
  platform: string;
  roomId: string;
  nick: string;
  title: string;
  avatar: string;
  cover: string;
  area: string;
  watching: string;
  liveStatus: number;
  status: boolean;
  isRecord: boolean;
  tagIds: string[];
  addedAt: number;
  updatedAt: number;
}

interface ExportHistoryRoomJson {
  platform: string;
  roomId: string;
  nick: string;
  title: string;
  avatar: string;
  cover: string;
  area: string;
  lastWatchedAt: number;
}

interface ExportFavoriteSection {
  favoriteRooms: ExportFavoriteRoomJson[];
  shieldList?: string[];
}

interface ExportHistorySection {
  historyRooms: ExportHistoryRoomJson[];
}

interface ExportTagsSection {
  tags: ExportTagJson[];
  roomTagsMap: Record<string, string[]>;
}

interface ExportBackupRoot {
  backupVersion: number;
  backupScope: string;
  sensitiveDataIncluded: boolean;
  favorite: ExportFavoriteSection;
  history?: ExportHistorySection;
  tags: ExportTagsSection;
}

function buildTagMappings(
  tagsRaw: Object | null | undefined,
  roomTagsRaw: Object | null | undefined
): TagMappingResult {
  const tagObjs = unwrapObjectList(tagsRaw);
  const idToName: Record<string, string> = {};
  const names: string[] = [];
  const seen = new Set<string>();

  for (let i = 0; i < tagObjs.length; i++) {
    const id = readStr(tagObjs[i], 'id');
    const name = readStr(tagObjs[i], 'name');
    if (name) {
      if (id) {
        idToName[id] = name;
      }
      if (!seen.has(name.toLowerCase())) {
        seen.add(name.toLowerCase());
        names.push(name);
      }
    }
  }

  const roomTagNameMap: Record<string, string> = {};
  const rtRec = asRecord(roomTagsRaw);
  if (rtRec) {
    const keys = Object.keys(rtRec);
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i].trim();
      const val = rtRec[keys[i]];
      if (!k || !Array.isArray(val)) {
        continue;
      }
      const arr = val as Object[];
      for (let j = 0; j < arr.length; j++) {
        const tid = String(arr[j] ?? '').trim();
        const resolvedName = idToName[tid] || (names.includes(tid) ? tid : '');
        if (resolvedName) {
          roomTagNameMap[k] = resolvedName;
          roomTagNameMap[k.toLowerCase()] = resolvedName;
          break;
        }
      }
    }
  }
  return { names, roomTagNameMap };
}

function parseWebDavConfigs(raw: Object | null | undefined): WebDavProfile[] {
  const list = unwrapObjectList(raw);
  const out: WebDavProfile[] = [];
  const seen = new Set<string>();
  for (let i = 0; i < list.length; i++) {
    const name = readStr(list[i], 'name');
    const address = readStr(list[i], 'address') || readStr(list[i], 'serverUrl');
    const username = readStr(list[i], 'username');
    const password = readStr(list[i], 'password');
    if (!address) {
      continue;
    }
    const key = `${name.toLowerCase()}|${address.toLowerCase()}`;
    if (seen.has(key)) {
      continue;
    }
    seen.add(key);
    out.push({
      id: `wd_${i}_${Date.now()}`,
      name: name || 'WebDAV',
      serverUrl: address,
      username,
      password
    });
  }
  return out;
}

function parseCookiesSection(raw: Record<string, Object> | null): Record<string, string> {
  const out: Record<string, string> = {};
  if (!raw) {
    return out;
  }
  const keys = Object.keys(raw);
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    const v = raw[k];
    if (typeof v !== 'string' || !v.trim()) {
      continue;
    }
    const m = k.match(/^([a-z0-9]+)Cookie$/i);
    if (m) {
      const site = normalizeSiteId(m[1]);
      if (site) {
        out[site] = v.trim();
      }
    }
  }
  return out;
}

export class PureLiveBackupCodec {
  static parseBackupDocument(rawText: string): ParsedBackupData {
    const cleaned = rawText.replace(/^\uFEFF/, '').trim();
    if (!cleaned) {
      throw new Error('备份文件内容为空');
    }
    let rootObj: Object;
    try {
      rootObj = JSON.parse(cleaned) as Object;
    } catch (_e) {
      throw new Error('备份文件不是有效的 JSON 格式');
    }
    const root = asRecord(rootObj);
    if (!root) {
      throw new Error('备份文件根节点格式无效');
    }

    // 1. PureLiveHarmony v1 format (`{ version: 1, follows: [...], settings: {...} }`)
    if (Array.isArray(root['follows']) && root['backupVersion'] === undefined) {
      const followsRaw = unwrapObjectList(root['follows']);
      const follows: FollowRecord[] = [];
      let unsupported = 0;
      const seen = new Set<string>();
      for (let i = 0; i < followsRaw.length; i++) {
        const rec = parseLiveRoomToFollow(followsRaw[i], {});
        if (rec) {
          if (!seen.has(rec.key)) {
            seen.add(rec.key);
            follows.push(rec);
          }
        } else {
          unsupported++;
        }
      }
      const settingsObj = asRecord(root['settings']);
      const tags = settingsObj ? parseStringList(settingsObj['followTags']) : [];
      const shieldKeywords = settingsObj ? parseStringList(settingsObj['danmakuBlockKeywords']) : [];
      const webDavProfiles = settingsObj ? parseWebDavConfigs(settingsObj['webDavProfiles']) : [];
      return {
        format: 'harmony_v1',
        backupVersion: typeof root['version'] === 'number' ? (root['version'] as number) : 1,
        followsOnly: false,
        follows,
        unsupportedFollowCount: unsupported,
        history: [],
        tags,
        shieldKeywords,
        webDavProfiles,
        siteCookies: {}
      };
    }

    // 2. PureLive v2..v4+ sectioned format (`backupVersion >= 1`)
    const versionRaw = root['backupVersion'];
    if (typeof versionRaw === 'number' && versionRaw >= 1) {
      const favorite = asRecord(root['favorite']);
      const historySec = asRecord(root['history']);
      const tagsSec = asRecord(root['tags']);
      const webdavSec = asRecord(root['webdav']);
      const cookieSec = asRecord(root['cookie']);

      const tagInfo = buildTagMappings(
        tagsSec ? tagsSec['tags'] : null,
        tagsSec ? tagsSec['roomTagsMap'] : null
      );

      const followsRaw = unwrapObjectList(favorite ? favorite['favoriteRooms'] : null);
      const follows: FollowRecord[] = [];
      let unsupported = 0;
      const seenFollow = new Set<string>();
      for (let i = 0; i < followsRaw.length; i++) {
        const rec = parseLiveRoomToFollow(followsRaw[i], tagInfo.roomTagNameMap);
        if (rec) {
          if (!seenFollow.has(rec.key)) {
            seenFollow.add(rec.key);
            follows.push(rec);
          }
        } else {
          unsupported++;
        }
      }

      const historyRaw = unwrapObjectList(historySec ? historySec['historyRooms'] : null);
      const history: HistoryRecord[] = [];
      const seenHistory = new Set<string>();
      for (let i = 0; i < historyRaw.length; i++) {
        const rec = parseLiveRoomToHistory(historyRaw[i]);
        if (rec && !seenHistory.has(rec.key)) {
          seenHistory.add(rec.key);
          history.push(rec);
        }
      }

      const shieldKeywords = parseStringList(favorite ? favorite['shieldList'] : null);
      const webDavProfiles = parseWebDavConfigs(webdavSec ? webdavSec['webDavConfigs'] : null);
      const siteCookies = parseCookiesSection(cookieSec);
      const followsOnly = readStr(root, 'backupScope') === 'favorites';

      return {
        format: 'purelive_v4',
        backupVersion: versionRaw,
        followsOnly,
        follows,
        unsupportedFollowCount: unsupported,
        history,
        tags: tagInfo.names,
        shieldKeywords,
        webDavProfiles,
        siteCookies
      };
    }

    // 3. PureLive 3.x flat `.txt` format (no `backupVersion`: top-level `favoriteRooms`, `historyRooms`, `custom_tags_data`, `shieldList`, `webDavConfigs`)
    const hasFlatKeys =
      root['favoriteRooms'] !== undefined ||
      root['historyRooms'] !== undefined ||
      root['shieldList'] !== undefined ||
      root['custom_tags_data'] !== undefined ||
      root['webDavConfigs'] !== undefined;

    if (!hasFlatKeys) {
      throw new Error('未识别的 PureLive 备份文件结构');
    }

    const customTags = asRecord(root['custom_tags_data']);
    const tagInfo = buildTagMappings(
      customTags ? customTags['tags'] : root['user_custom_tags_v5'],
      customTags ? customTags['roomTagsMap'] : root['room_to_tags_mapping_v1']
    );

    const followsRaw = unwrapObjectList(root['favoriteRooms']);
    const follows: FollowRecord[] = [];
    let unsupported = 0;
    const seenFollow = new Set<string>();
    for (let i = 0; i < followsRaw.length; i++) {
      const rec = parseLiveRoomToFollow(followsRaw[i], tagInfo.roomTagNameMap);
      if (rec) {
        if (!seenFollow.has(rec.key)) {
          seenFollow.add(rec.key);
          follows.push(rec);
        }
      } else {
        unsupported++;
      }
    }

    const historyRaw = unwrapObjectList(root['historyRooms']);
    const history: HistoryRecord[] = [];
    const seenHistory = new Set<string>();
    for (let i = 0; i < historyRaw.length; i++) {
      const rec = parseLiveRoomToHistory(historyRaw[i]);
      if (rec && !seenHistory.has(rec.key)) {
        seenHistory.add(rec.key);
        history.push(rec);
      }
    }

    const shieldKeywords = parseStringList(root['shieldList']);
    const webDavProfiles = parseWebDavConfigs(root['webDavConfigs']);
    const siteCookies = parseCookiesSection(root);

    return {
      format: 'purelive_v3',
      backupVersion: 1,
      followsOnly: false,
      follows,
      unsupportedFollowCount: unsupported,
      history,
      tags: tagInfo.names,
      shieldKeywords,
      webDavProfiles,
      siteCookies
    };
  }

  /**
   * Exports PureLive v4/v5/v6-compatible JSON so backups created on HarmonyOS can be restored
   * seamlessly on Android / Windows / Linux PureLive as well as HarmonyOS.
   */
  static buildPureLiveV4BackupJson(
    follows: FollowRecord[],
    history: HistoryRecord[],
    settings: AppSettings,
    scope: 'full' | 'follows' = 'full'
  ): string {
    const tagList: ExportTagJson[] = [];
    const tagNameToId: Record<string, string> = {};
    const allTagNames: string[] = [];
    const seenTags = new Set<string>();

    for (let i = 0; i < settings.followTags.length; i++) {
      const n = settings.followTags[i].trim();
      if (n && !seenTags.has(n.toLowerCase())) {
        seenTags.add(n.toLowerCase());
        allTagNames.push(n);
      }
    }
    for (let i = 0; i < follows.length; i++) {
      const t = (follows[i].tag ?? '').trim();
      if (t && !seenTags.has(t.toLowerCase())) {
        seenTags.add(t.toLowerCase());
        allTagNames.push(t);
      }
    }
    for (let i = 0; i < allTagNames.length; i++) {
      const id = `tag_${i + 1}`;
      tagNameToId[allTagNames[i]] = id;
      const tagItem: ExportTagJson = {
        id,
        name: allTagNames[i],
        description: '',
        order: i
      };
      tagList.push(tagItem);
    }

    const roomTagsMap: Record<string, string[]> = {};
    const favoriteRooms: ExportFavoriteRoomJson[] = [];
    for (let i = 0; i < follows.length; i++) {
      const f = follows[i];
      const tagIds: string[] = [];
      if (f.tag && tagNameToId[f.tag]) {
        tagIds.push(tagNameToId[f.tag]);
        roomTagsMap[f.key] = [tagNameToId[f.tag]];
      }
      const roomItem: ExportFavoriteRoomJson = {
        platform: f.siteId,
        roomId: f.roomId,
        nick: f.userName,
        title: f.title,
        avatar: f.userAvatar,
        cover: f.cover,
        area: f.areaName,
        watching: String(f.online || 0),
        liveStatus: f.isRecord ? 2 : (f.liveStatus ? 0 : 1),
        status: f.liveStatus,
        isRecord: !!f.isRecord,
        tagIds,
        addedAt: f.addedAt,
        updatedAt: f.updatedAt
      };
      favoriteRooms.push(roomItem);
    }

    const tagsSection: ExportTagsSection = {
      tags: tagList,
      roomTagsMap
    };

    if (scope === 'follows') {
      const favRoot: ExportBackupRoot = {
        backupVersion: 4,
        backupScope: 'favorites',
        sensitiveDataIncluded: false,
        favorite: {
          favoriteRooms
        },
        tags: tagsSection
      };
      return JSON.stringify(favRoot);
    }

    const historyRooms: ExportHistoryRoomJson[] = [];
    for (let i = 0; i < history.length; i++) {
      const h = history[i];
      const hItem: ExportHistoryRoomJson = {
        platform: h.siteId,
        roomId: h.roomId,
        nick: h.userName,
        title: h.title,
        avatar: h.userAvatar,
        cover: h.cover,
        area: h.areaName,
        lastWatchedAt: h.watchedAt
      };
      historyRooms.push(hItem);
    }

    const fullRoot: ExportBackupRoot = {
      backupVersion: 4,
      backupScope: 'full',
      sensitiveDataIncluded: false,
      favorite: {
        favoriteRooms,
        shieldList: settings.danmakuBlockKeywords.slice()
      },
      history: {
        historyRooms
      },
      tags: tagsSection
    };
    return JSON.stringify(fullRoot);
  }
}
