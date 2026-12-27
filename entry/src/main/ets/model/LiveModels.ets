export type SiteId =
  | 'bilibili'
  | 'douyu'
  | 'huya'
  | 'douyin'
  | 'kuaishou'
  | 'cc'
  | 'yy'
  | 'acfun'
  | 'weibo'
  | 'inke'
  | 'baidulive'
  | 'missevan'
  | 'twitch'
  | 'youtube'
  | 'chzzk'
  | 'soop'
  | 'kick'
  | 'twitcasting'
  | 'showroom'
  | 'iptv';

export type ThemeMode = 'auto' | 'light' | 'dark' | 'oled';

export type StreamFormat = 'hls' | 'flv' | 'auto';

export interface SiteMeta {
  id: SiteId;
  name: string;
  shortName: string;
  brandColor: string;
  supportsDanmaku: boolean;
  supportsSearch: boolean;
  supportsCategories: boolean;
  isOverseas?: boolean;
  isVoiceOnly?: boolean;
}

export const SITE_METAS: SiteMeta[] = [
  { id: 'bilibili', name: '哔哩哔哩', shortName: 'B站', brandColor: '#FB7299', supportsDanmaku: true, supportsSearch: true, supportsCategories: true },
  { id: 'douyu', name: '斗鱼直播', shortName: '斗鱼', brandColor: '#FF6B00', supportsDanmaku: true, supportsSearch: true, supportsCategories: true },
  { id: 'huya', name: '虎牙直播', shortName: '虎牙', brandColor: '#FFA000', supportsDanmaku: true, supportsSearch: true, supportsCategories: true },
  { id: 'douyin', name: '抖音直播', shortName: '抖音', brandColor: '#FE2C55', supportsDanmaku: true, supportsSearch: true, supportsCategories: true },
  { id: 'kuaishou', name: '快手直播', shortName: '快手', brandColor: '#FF4906', supportsDanmaku: false, supportsSearch: true, supportsCategories: true },
  { id: 'cc', name: '网易CC', shortName: 'CC', brandColor: '#E60026', supportsDanmaku: false, supportsSearch: true, supportsCategories: true },
  { id: 'yy', name: 'YY 直播', shortName: 'YY', brandColor: '#F59E0B', supportsDanmaku: false, supportsSearch: true, supportsCategories: true },
  { id: 'acfun', name: 'AcFun', shortName: 'A站', brandColor: '#FD4C5D', supportsDanmaku: false, supportsSearch: false, supportsCategories: true },
  { id: 'weibo', name: '微博直播', shortName: '微博', brandColor: '#E6162D', supportsDanmaku: false, supportsSearch: true, supportsCategories: true },
  { id: 'inke', name: '映客直播', shortName: '映客', brandColor: '#00D2B8', supportsDanmaku: false, supportsSearch: true, supportsCategories: true },
  { id: 'baidulive', name: '百度直播', shortName: '百度', brandColor: '#2932E1', supportsDanmaku: false, supportsSearch: false, supportsCategories: true },
  { id: 'missevan', name: '猫耳 FM', shortName: '猫耳', brandColor: '#C14A3F', supportsDanmaku: false, supportsSearch: false, supportsCategories: true, isVoiceOnly: true },
  { id: 'twitch', name: 'Twitch', shortName: 'Twitch', brandColor: '#9146FF', supportsDanmaku: true, supportsSearch: true, supportsCategories: true, isOverseas: true },
  { id: 'youtube', name: 'YouTube', shortName: 'YT', brandColor: '#FF0000', supportsDanmaku: false, supportsSearch: true, supportsCategories: true, isOverseas: true },
  { id: 'chzzk', name: 'CHZZK', shortName: 'CHZZK', brandColor: '#00FFA3', supportsDanmaku: false, supportsSearch: true, supportsCategories: true, isOverseas: true },
  { id: 'soop', name: 'SOOP', shortName: 'SOOP', brandColor: '#0545B1', supportsDanmaku: false, supportsSearch: true, supportsCategories: true, isOverseas: true },
  { id: 'kick', name: 'Kick', shortName: 'Kick', brandColor: '#53FC18', supportsDanmaku: true, supportsSearch: true, supportsCategories: true, isOverseas: true },
  { id: 'twitcasting', name: 'TwitCasting', shortName: 'TC', brandColor: '#0077FF', supportsDanmaku: false, supportsSearch: false, supportsCategories: true, isOverseas: true },
  { id: 'showroom', name: 'SHOWROOM', shortName: 'SR', brandColor: '#EC4899', supportsDanmaku: false, supportsSearch: false, supportsCategories: true, isOverseas: true }
];

export function getSiteMeta(siteId: SiteId): SiteMeta {
  for (let i = 0; i < SITE_METAS.length; i++) {
    if (SITE_METAS[i].id === siteId) {
      return SITE_METAS[i];
    }
  }
  return {
    id: 'iptv',
    name: '网络电视',
    shortName: 'IPTV',
    brandColor: '#0EA5E9',
    supportsDanmaku: false,
    supportsSearch: false,
    supportsCategories: false
  };
}

export interface LiveSubCategory {
  id: string;
  parentId: string;
  name: string;
  pic: string;
}

export interface LiveCategory {
  id: string;
  name: string;
  children: LiveSubCategory[];
}

export interface LiveRoomItem {
  siteId: SiteId;
  roomId: string;
  title: string;
  userName: string;
  userAvatar: string;
  cover: string;
  online: number;
  areaName: string;
  liveStatus: boolean;
  url?: string;
}

export interface LivePageResult {
  hasMore: boolean;
  items: LiveRoomItem[];
}

export interface LivePlayQuality {
  quality: string;
  sortOrder: number;
  code: string;
  extra: string;
}

export interface LivePlayLine {
  lineName: string;
  url: string;
  format: StreamFormat;
  headers: Record<string, string>;
}

export interface LiveRoomDetail {
  siteId: SiteId;
  roomId: string;
  realRoomId: string;
  title: string;
  userName: string;
  userAvatar: string;
  cover: string;
  online: number;
  areaName: string;
  introduction: string;
  notice: string;
  liveStatus: boolean;
  isRecord: boolean;
  url: string;
  danmakuToken: string;
  danmakuExtra: Record<string, string>;
  headers: Record<string, string>;
}

export type DanmakuType = 'chat' | 'gift' | 'notice' | 'online';

export interface DanmakuMessage {
  id: string;
  type: DanmakuType;
  userName: string;
  message: string;
  color: string;
  timestamp: number;
  onlineCount?: number;
}

export interface IptvChannel {
  id: string;
  name: string;
  group: string;
  logo: string;
  tvgId: string;
  tvgName: string;
  urls: string[];
  headers: Record<string, string>;
  catchup: string;
}

export interface IptvSource {
  id: string;
  name: string;
  url: string;
  updatedAt: number;
  channelCount: number;
  rawContent: string;
}

export interface IptvParseResult {
  format: 'm3u' | 'txt' | 'unknown';
  epgUrls: string[];
  channels: IptvChannel[];
}

export interface FollowRecord {
  key: string;
  siteId: SiteId;
  roomId: string;
  userName: string;
  userAvatar: string;
  title: string;
  cover: string;
  areaName: string;
  liveStatus: boolean;
  isRecord?: boolean;
  online: number;
  addedAt: number;
  updatedAt: number;
  tag?: string;
  note?: string;
  pinned?: boolean;
}

export interface HistoryRecord {
  key: string;
  siteId: SiteId;
  roomId: string;
  userName: string;
  userAvatar: string;
  title: string;
  cover: string;
  areaName: string;
  watchedAt: number;
  streamUrl?: string;
}

export interface WebDavProfile {
  id: string;
  name: string;
  serverUrl: string;
  username: string;
  password: string;
}

export interface AppSettings {
  themeMode: ThemeMode;
  danmakuEnabled: boolean;
  danmakuFontSize: number;
  danmakuOpacity: number;
  danmakuArea: number;
  danmakuSpeed: number;
  danmakuBlockKeywords: string[];
  danmakuHighlightKeywords: string[];
  danmakuDedupEnabled: boolean;
  danmakuSimilarityEnabled: boolean;
  preferHls: boolean;
  autoPlay: boolean;
  autoPipOnBackground: boolean;
  backgroundPlay: boolean;
  keepScreenOn: boolean;
  liveAlertEnabled: boolean;
  autoRefreshOnStart: boolean;
  playerBackend: 'avplayer' | 'custom_proxy';
  bilibiliCookie: string;
  douyinCookie: string;
  siteCookies: Record<string, string>;
  webDavUrl: string;
  webDavUser: string;
  webDavPass: string;
  webDavPath: string;
  webDavProfiles: WebDavProfile[];
  currentWebDavProfileId: string;
  webDavAutoBackup: boolean;
  followTags: string[];
  enabledSites: string[];
}

export const DEFAULT_APP_SETTINGS: AppSettings = {
  themeMode: 'auto',
  danmakuEnabled: true,
  danmakuFontSize: 16,
  danmakuOpacity: 0.88,
  danmakuArea: 0.45,
  danmakuSpeed: 1.0,
  danmakuBlockKeywords: [],
  danmakuHighlightKeywords: [],
  danmakuDedupEnabled: true,
  danmakuSimilarityEnabled: false,
  preferHls: true,
  autoPlay: true,
  autoPipOnBackground: true,
  backgroundPlay: true,
  keepScreenOn: true,
  liveAlertEnabled: true,
  autoRefreshOnStart: true,
  playerBackend: 'avplayer',
  bilibiliCookie: '',
  douyinCookie: '',
  siteCookies: {},
  webDavUrl: '',
  webDavUser: '',
  webDavPass: '',
  webDavPath: 'purelive_harmony_backup.json',
  webDavProfiles: [],
  currentWebDavProfileId: '',
  webDavAutoBackup: false,
  followTags: ['游戏', '娱乐', '赛事', '学习'],
  enabledSites: [
    'bilibili', 'douyu', 'huya', 'douyin', 'kuaishou', 'cc', 'yy', 'acfun',
    'weibo', 'inke', 'baidulive', 'missevan', 'twitch', 'youtube', 'chzzk',
    'soop', 'kick', 'twitcasting', 'showroom'
  ]
};

export interface LiveRoomRouteParams {
  siteId: SiteId;
  roomId: string;
  title?: string;
  userName?: string;
  cover?: string;
  userAvatar?: string;
  areaName?: string;
  directUrl?: string;
  directUrls?: string[];
  directHeaders?: Record<string, string>;
  localFilePath?: string;
}

export function formatOnlineCount(count: number): string {
  if (!count || count <= 0) {
    return '直播中';
  }
  if (count >= 100000000) {
    return `${(count / 100000000).toFixed(1)}亿`;
  }
  if (count >= 10000) {
    return `${(count / 10000).toFixed(1)}万`;
  }
  return `${count}`;
}

export function formatFileSize(bytes: number): string {
  if (bytes >= 1024 * 1024 * 1024) {
    return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
  }
  if (bytes >= 1024 * 1024) {
    return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  }
  if (bytes >= 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
  return `${bytes} B`;
}

export function makeRoomKey(siteId: SiteId, roomId: string): string {
  return `${siteId}:${roomId}`;
}
