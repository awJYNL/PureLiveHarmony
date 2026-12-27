import { relationalStore } from '@kit.ArkData';
import dataPreferences from '@ohos.data.preferences';
import { common } from '@kit.AbilityKit';
import {
  AppSettings,
  DEFAULT_APP_SETTINGS,
  FollowRecord,
  HistoryRecord,
  IptvSource,
  LiveRoomItem,
  makeRoomKey,
  SiteId,
  ThemeMode,
  WebDavProfile
} from '../../model/LiveModels';
import { ParsedBackupData, PureLiveBackupCodec } from '../sync/PureLiveBackupCodec';

export interface RestoreBackupResult {
  followsCount: number;
  historyCount: number;
  tagsCount: number;
  shieldCount: number;
  unsupportedFollowCount: number;
}

export class LocalStoreService {
  private static instance: LocalStoreService | null = null;
  private rdb: relationalStore.RdbStore | null = null;
  private prefs: dataPreferences.Preferences | null = null;
  private initPromise: Promise<void> | null = null;

  private settings: AppSettings = LocalStoreService.cloneSettings(DEFAULT_APP_SETTINGS);
  private follows: FollowRecord[] = [];
  private history: HistoryRecord[] = [];
  private iptvSources: IptvSource[] = [];
  private searchHistory: string[] = [];

  private static readonly DB_NAME: string = 'purelive_harmony.db';
  private static readonly PREFS_NAME: string = 'purelive_prefs';
  private static readonly KEY_SETTINGS: string = 'app_settings_v1';
  private static readonly KEY_SEARCH_HISTORY: string = 'search_history_v1';
  private static readonly KEY_FOLLOWS_BACKUP: string = 'follows_backup_v1';
  private static readonly KEY_HISTORY_BACKUP: string = 'history_backup_v1';
  private static readonly KEY_IPTV_SOURCES: string = 'iptv_sources_v1';

  private constructor() {}

  static getInstance(): LocalStoreService {
    if (!LocalStoreService.instance) {
      LocalStoreService.instance = new LocalStoreService();
    }
    return LocalStoreService.instance;
  }

  private static cloneSettings(src: AppSettings): AppSettings {
    const cookiesCopy: Record<string, string> = {};
    if (src.siteCookies) {
      const keys = Object.keys(src.siteCookies);
      for (let i = 0; i < keys.length; i++) {
        cookiesCopy[keys[i]] = src.siteCookies[keys[i]];
      }
    }
    return {
      themeMode: src.themeMode,
      danmakuEnabled: src.danmakuEnabled,
      danmakuFontSize: src.danmakuFontSize,
      danmakuOpacity: src.danmakuOpacity,
      danmakuArea: src.danmakuArea,
      danmakuSpeed: src.danmakuSpeed,
      danmakuBlockKeywords: src.danmakuBlockKeywords.slice(),
      danmakuHighlightKeywords: (src.danmakuHighlightKeywords ?? []).slice(),
      danmakuDedupEnabled: src.danmakuDedupEnabled ?? true,
      danmakuSimilarityEnabled: src.danmakuSimilarityEnabled ?? false,
      preferHls: src.preferHls,
      autoPlay: src.autoPlay,
      autoPipOnBackground: src.autoPipOnBackground ?? true,
      backgroundPlay: src.backgroundPlay,
      keepScreenOn: src.keepScreenOn,
      liveAlertEnabled: src.liveAlertEnabled ?? true,
      autoRefreshOnStart: src.autoRefreshOnStart ?? true,
      playerBackend: src.playerBackend,
      bilibiliCookie: src.bilibiliCookie,
      douyinCookie: src.douyinCookie,
      siteCookies: cookiesCopy,
      webDavUrl: src.webDavUrl ?? '',
      webDavUser: src.webDavUser ?? '',
      webDavPass: src.webDavPass ?? '',
      webDavPath: src.webDavPath ?? 'purelive_harmony_backup.json',
      webDavProfiles: (src.webDavProfiles ?? []).map((p: WebDavProfile): WebDavProfile => ({
        id: p.id,
        name: p.name,
        serverUrl: p.serverUrl,
        username: p.username,
        password: p.password
      })),
      currentWebDavProfileId: src.currentWebDavProfileId ?? '',
      webDavAutoBackup: src.webDavAutoBackup ?? false,
      followTags: (src.followTags ?? DEFAULT_APP_SETTINGS.followTags).slice(),
      enabledSites: (src.enabledSites ?? DEFAULT_APP_SETTINGS.enabledSites).slice()
    };
  }

  async ensureInitialized(context?: common.UIAbilityContext): Promise<void> {
    if (this.prefs && this.rdb) {
      return;
    }
    if (this.initPromise) {
      await this.initPromise;
      return;
    }
    const ctx = context ?? AppStorage.get<common.UIAbilityContext>('abilityContext');
    if (!ctx) {
      return;
    }
    this.initPromise = this.doInit(ctx);
    try {
      await this.initPromise;
    } finally {
      this.initPromise = null;
    }
  }

  private async doInit(ctx: common.UIAbilityContext): Promise<void> {
    try {
      this.prefs = await dataPreferences.getPreferences(ctx, LocalStoreService.PREFS_NAME);
      await this.loadFromPrefs();
    } catch (_e) {
      // keep defaults
    }

    try {
      const config: relationalStore.StoreConfig = {
        name: LocalStoreService.DB_NAME,
        securityLevel: relationalStore.SecurityLevel.S1
      };
      this.rdb = await relationalStore.getRdbStore(ctx, config);
      await this.createTables();
      await this.hydrateFromRdb();
    } catch (_e) {
      // degrade gracefully to preferences backup
    }
  }

  private async createTables(): Promise<void> {
    if (!this.rdb) {
      return;
    }
    await this.rdb.executeSql(
      'CREATE TABLE IF NOT EXISTS follows (' +
      'room_key TEXT PRIMARY KEY, site_id TEXT NOT NULL, room_id TEXT NOT NULL, ' +
      'user_name TEXT NOT NULL, user_avatar TEXT, title TEXT, cover TEXT, area_name TEXT, ' +
      'live_status INTEGER DEFAULT 0, online INTEGER DEFAULT 0, added_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)'
    );
    await this.rdb.executeSql(
      'CREATE TABLE IF NOT EXISTS watch_history (' +
      'room_key TEXT PRIMARY KEY, site_id TEXT NOT NULL, room_id TEXT NOT NULL, ' +
      'user_name TEXT NOT NULL, user_avatar TEXT, title TEXT, cover TEXT, area_name TEXT, ' +
      'watched_at INTEGER NOT NULL, stream_url TEXT)'
    );
  }

  private async loadFromPrefs(): Promise<void> {
    if (!this.prefs) {
      return;
    }
    try {
      const rawSettings = await this.prefs.get(LocalStoreService.KEY_SETTINGS, '');
      if (typeof rawSettings === 'string' && rawSettings.length > 0) {
        const parsed = JSON.parse(rawSettings) as Partial<AppSettings>;
        const cookies: Record<string, string> = {};
        if (parsed.siteCookies) {
          const ck = Object.keys(parsed.siteCookies);
          for (let i = 0; i < ck.length; i++) {
            cookies[ck[i]] = String(parsed.siteCookies[ck[i]]);
          }
        }
        if (parsed.bilibiliCookie && !cookies['bilibili']) {
          cookies['bilibili'] = parsed.bilibiliCookie;
        }
        if (parsed.douyinCookie && !cookies['douyin']) {
          cookies['douyin'] = parsed.douyinCookie;
        }
        const profiles: WebDavProfile[] = [];
        if (Array.isArray(parsed.webDavProfiles)) {
          for (let i = 0; i < parsed.webDavProfiles.length; i++) {
            const p = parsed.webDavProfiles[i];
            if (p && p.serverUrl) {
              profiles.push({
                id: p.id || `wd_${i}`,
                name: p.name || 'WebDAV',
                serverUrl: p.serverUrl,
                username: p.username || '',
                password: p.password || ''
              });
            }
          }
        }
        let currentProfileId = parsed.currentWebDavProfileId ?? '';
        if (profiles.length === 0 && parsed.webDavUrl && parsed.webDavUrl.trim().length > 0) {
          const migrated: WebDavProfile = {
            id: 'wd_default',
            name: '默认服务器',
            serverUrl: parsed.webDavUrl.trim(),
            username: parsed.webDavUser ?? '',
            password: parsed.webDavPass ?? ''
          };
          profiles.push(migrated);
          currentProfileId = migrated.id;
        }
        if (!currentProfileId && profiles.length > 0) {
          currentProfileId = profiles[0].id;
        }
        this.settings = {
          themeMode: (parsed.themeMode as ThemeMode) ?? DEFAULT_APP_SETTINGS.themeMode,
          danmakuEnabled: parsed.danmakuEnabled ?? DEFAULT_APP_SETTINGS.danmakuEnabled,
          danmakuFontSize: parsed.danmakuFontSize ?? DEFAULT_APP_SETTINGS.danmakuFontSize,
          danmakuOpacity: parsed.danmakuOpacity ?? DEFAULT_APP_SETTINGS.danmakuOpacity,
          danmakuArea: parsed.danmakuArea ?? DEFAULT_APP_SETTINGS.danmakuArea,
          danmakuSpeed: parsed.danmakuSpeed ?? DEFAULT_APP_SETTINGS.danmakuSpeed,
          danmakuBlockKeywords: Array.isArray(parsed.danmakuBlockKeywords)
            ? parsed.danmakuBlockKeywords.map((x: string) => String(x))
            : [],
          danmakuHighlightKeywords: Array.isArray(parsed.danmakuHighlightKeywords)
            ? parsed.danmakuHighlightKeywords.map((x: string) => String(x))
            : [],
          danmakuDedupEnabled: parsed.danmakuDedupEnabled ?? true,
          danmakuSimilarityEnabled: parsed.danmakuSimilarityEnabled ?? false,
          preferHls: parsed.preferHls ?? DEFAULT_APP_SETTINGS.preferHls,
          autoPlay: parsed.autoPlay ?? DEFAULT_APP_SETTINGS.autoPlay,
          autoPipOnBackground: parsed.autoPipOnBackground ?? true,
          backgroundPlay: parsed.backgroundPlay ?? DEFAULT_APP_SETTINGS.backgroundPlay,
          keepScreenOn: parsed.keepScreenOn ?? DEFAULT_APP_SETTINGS.keepScreenOn,
          liveAlertEnabled: parsed.liveAlertEnabled ?? true,
          autoRefreshOnStart: parsed.autoRefreshOnStart ?? true,
          playerBackend: parsed.playerBackend ?? DEFAULT_APP_SETTINGS.playerBackend,
          bilibiliCookie: cookies['bilibili'] ?? parsed.bilibiliCookie ?? '',
          douyinCookie: cookies['douyin'] ?? parsed.douyinCookie ?? '',
          siteCookies: cookies,
          webDavUrl: parsed.webDavUrl ?? '',
          webDavUser: parsed.webDavUser ?? '',
          webDavPass: parsed.webDavPass ?? '',
          webDavPath: parsed.webDavPath ?? 'purelive_harmony_backup.json',
          webDavProfiles: profiles,
          currentWebDavProfileId: currentProfileId,
          webDavAutoBackup: parsed.webDavAutoBackup ?? false,
          followTags: Array.isArray(parsed.followTags) && parsed.followTags.length > 0
            ? parsed.followTags.map((x: string) => String(x))
            : DEFAULT_APP_SETTINGS.followTags.slice(),
          enabledSites: Array.isArray(parsed.enabledSites) && parsed.enabledSites.length > 0
            ? parsed.enabledSites.map((x: string) => String(x))
            : DEFAULT_APP_SETTINGS.enabledSites.slice()
        };
      }
    } catch (_e) {
      // ignore corrupt settings
    }

    try {
      const rawSearch = await this.prefs.get(LocalStoreService.KEY_SEARCH_HISTORY, '');
      if (typeof rawSearch === 'string' && rawSearch.length > 0) {
        const arr = JSON.parse(rawSearch) as string[];
        if (Array.isArray(arr)) {
          this.searchHistory = arr.map((x: string) => String(x)).slice(0, 20);
        }
      }
    } catch (_e) {
      // ignore
    }

    try {
      const rawIptv = await this.prefs.get(LocalStoreService.KEY_IPTV_SOURCES, '');
      if (typeof rawIptv === 'string' && rawIptv.length > 0) {
        const arr = JSON.parse(rawIptv) as IptvSource[];
        if (Array.isArray(arr)) {
          this.iptvSources = arr;
        }
      }
    } catch (_e) {
      // ignore
    }

    try {
      const rawFollows = await this.prefs.get(LocalStoreService.KEY_FOLLOWS_BACKUP, '');
      if (typeof rawFollows === 'string' && rawFollows.length > 0) {
        const arr = JSON.parse(rawFollows) as FollowRecord[];
        if (Array.isArray(arr)) {
          this.follows = arr;
        }
      }
    } catch (_e) {
      // ignore
    }

    try {
      const rawHistory = await this.prefs.get(LocalStoreService.KEY_HISTORY_BACKUP, '');
      if (typeof rawHistory === 'string' && rawHistory.length > 0) {
        const arr = JSON.parse(rawHistory) as HistoryRecord[];
        if (Array.isArray(arr)) {
          this.history = arr;
        }
      }
    } catch (_e) {
      // ignore
    }
  }

  private async hydrateFromRdb(): Promise<void> {
    if (!this.rdb) {
      return;
    }
    try {
      const fPred = new relationalStore.RdbPredicates('follows');
      fPred.orderByDesc('live_status');
      fPred.orderByDesc('updated_at');
      const rs = await this.rdb.query(fPred);
      const list: FollowRecord[] = [];
      while (rs.goToNextRow()) {
        list.push({
          key: rs.getString(rs.getColumnIndex('room_key')),
          siteId: rs.getString(rs.getColumnIndex('site_id')) as SiteId,
          roomId: rs.getString(rs.getColumnIndex('room_id')),
          userName: rs.getString(rs.getColumnIndex('user_name')),
          userAvatar: rs.getString(rs.getColumnIndex('user_avatar')),
          title: rs.getString(rs.getColumnIndex('title')),
          cover: rs.getString(rs.getColumnIndex('cover')),
          areaName: rs.getString(rs.getColumnIndex('area_name')),
          liveStatus: rs.getLong(rs.getColumnIndex('live_status')) === 1,
          online: rs.getLong(rs.getColumnIndex('online')),
          addedAt: rs.getLong(rs.getColumnIndex('added_at')),
          updatedAt: rs.getLong(rs.getColumnIndex('updated_at'))
        });
      }
      rs.close();
      if (list.length > 0) {
        this.follows = list;
      }
    } catch (_e) {
      // keep backup
    }

    try {
      const hPred = new relationalStore.RdbPredicates('watch_history');
      hPred.orderByDesc('watched_at');
      hPred.limitAs(120);
      const rs = await this.rdb.query(hPred);
      const list: HistoryRecord[] = [];
      while (rs.goToNextRow()) {
        list.push({
          key: rs.getString(rs.getColumnIndex('room_key')),
          siteId: rs.getString(rs.getColumnIndex('site_id')) as SiteId,
          roomId: rs.getString(rs.getColumnIndex('room_id')),
          userName: rs.getString(rs.getColumnIndex('user_name')),
          userAvatar: rs.getString(rs.getColumnIndex('user_avatar')),
          title: rs.getString(rs.getColumnIndex('title')),
          cover: rs.getString(rs.getColumnIndex('cover')),
          areaName: rs.getString(rs.getColumnIndex('area_name')),
          watchedAt: rs.getLong(rs.getColumnIndex('watched_at')),
          streamUrl: rs.getString(rs.getColumnIndex('stream_url'))
        });
      }
      rs.close();
      if (list.length > 0) {
        this.history = list;
      }
    } catch (_e) {
      // keep backup
    }
  }

  getSettings(): AppSettings {
    return LocalStoreService.cloneSettings(this.settings);
  }

  getSiteCookie(siteId: SiteId): string {
    if (this.settings.siteCookies && this.settings.siteCookies[siteId]) {
      return this.settings.siteCookies[siteId];
    }
    if (siteId === 'bilibili') {
      return this.settings.bilibiliCookie;
    }
    if (siteId === 'douyin') {
      return this.settings.douyinCookie;
    }
    return '';
  }

  async setSiteCookie(siteId: SiteId, cookie: string): Promise<void> {
    const next = this.getSettings();
    next.siteCookies[siteId] = cookie;
    if (siteId === 'bilibili') {
      next.bilibiliCookie = cookie;
    } else if (siteId === 'douyin') {
      next.douyinCookie = cookie;
    }
    await this.saveSettings(next);
  }

  async setFollowMeta(key: string, tag?: string, note?: string, pinned?: boolean): Promise<void> {
    for (let i = 0; i < this.follows.length; i++) {
      if (this.follows[i].key === key) {
        const cur = this.follows[i];
        const updated: FollowRecord = {
          key: cur.key,
          siteId: cur.siteId,
          roomId: cur.roomId,
          userName: cur.userName,
          userAvatar: cur.userAvatar,
          title: cur.title,
          cover: cur.cover,
          areaName: cur.areaName,
          liveStatus: cur.liveStatus,
          isRecord: cur.isRecord,
          online: cur.online,
          addedAt: cur.addedAt,
          updatedAt: Date.now(),
          tag: tag !== undefined ? tag : cur.tag,
          note: note !== undefined ? note : cur.note,
          pinned: pinned !== undefined ? pinned : cur.pinned
        };
        this.follows[i] = updated;
        await this.flushFollowBackup();
        this.bumpFollowVersion();
        return;
      }
    }
  }

  async saveSettings(next: AppSettings): Promise<void> {
    this.settings = LocalStoreService.cloneSettings(next);
    AppStorage.setOrCreate<ThemeMode>('appThemeMode', this.settings.themeMode);
    const v = AppStorage.get<number>('settingsVersion') ?? 0;
    AppStorage.setOrCreate('settingsVersion', v + 1);
    if (this.prefs) {
      try {
        await this.prefs.put(LocalStoreService.KEY_SETTINGS, JSON.stringify(this.settings));
        await this.prefs.flush();
      } catch (_e) {
        // ignore
      }
    }
  }

  getFollows(): FollowRecord[] {
    return this.follows.slice();
  }

  isFollowed(siteId: SiteId, roomId: string): boolean {
    const key = makeRoomKey(siteId, roomId);
    for (let i = 0; i < this.follows.length; i++) {
      if (this.follows[i].key === key) {
        return true;
      }
    }
    return false;
  }

  async toggleFollow(room: LiveRoomItem): Promise<boolean> {
    const key = makeRoomKey(room.siteId, room.roomId);
    const exists = this.isFollowed(room.siteId, room.roomId);
    if (exists) {
      await this.removeFollow(room.siteId, room.roomId);
      return false;
    }
    const now = Date.now();
    const rec: FollowRecord = {
      key,
      siteId: room.siteId,
      roomId: room.roomId,
      userName: room.userName,
      userAvatar: room.userAvatar,
      title: room.title,
      cover: room.cover,
      areaName: room.areaName,
      liveStatus: room.liveStatus,
      online: room.online,
      addedAt: now,
      updatedAt: now
    };
    this.follows = [rec, ...this.follows.filter((x: FollowRecord) => x.key !== key)];
    await this.persistFollowRecord(rec);
    this.bumpFollowVersion();
    return true;
  }

  async updateFollowStatus(record: FollowRecord): Promise<void> {
    const nextList: FollowRecord[] = [];
    for (let i = 0; i < this.follows.length; i++) {
      if (this.follows[i].key === record.key) {
        nextList.push(record);
      } else {
        nextList.push(this.follows[i]);
      }
    }
    nextList.sort((a: FollowRecord, b: FollowRecord) => {
      if (a.liveStatus !== b.liveStatus) {
        return a.liveStatus ? -1 : 1;
      }
      return b.online - a.online;
    });
    this.follows = nextList;
    await this.persistFollowRecord(record);
    this.bumpFollowVersion();
  }

  async addOrUpdateFollow(rec: FollowRecord): Promise<void> {
    const nextList = [rec, ...this.follows.filter((x: FollowRecord) => x.key !== rec.key)];
    nextList.sort((a: FollowRecord, b: FollowRecord) => {
      if (a.liveStatus !== b.liveStatus) {
        return a.liveStatus ? -1 : 1;
      }
      return b.online - a.online;
    });
    this.follows = nextList;
    await this.persistFollowRecord(rec);
    this.bumpFollowVersion();
  }

  async removeFollowsBatch(keys: string[]): Promise<void> {
    if (keys.length === 0) {
      return;
    }
    const keySet = new Set<string>(keys);
    this.follows = this.follows.filter((x: FollowRecord) => !keySet.has(x.key));
    if (this.rdb) {
      for (let i = 0; i < keys.length; i++) {
        try {
          const pred = new relationalStore.RdbPredicates('follows');
          pred.equalTo('room_key', keys[i]);
          await this.rdb.delete(pred);
        } catch (_e) {
          // ignore
        }
      }
    }
    await this.flushFollowBackup();
    this.bumpFollowVersion();
  }

  exportBackupJson(): string {
    return PureLiveBackupCodec.buildPureLiveV4BackupJson(this.follows, this.history, this.settings, 'full');
  }

  exportPureLiveBackupJson(scope: 'full' | 'follows' = 'full'): string {
    return PureLiveBackupCodec.buildPureLiveV4BackupJson(this.follows, this.history, this.settings, scope);
  }

  async importBackupJson(raw: string): Promise<number> {
    const parsed = PureLiveBackupCodec.parseBackupDocument(raw);
    const res = await this.restoreBackupData(parsed, 'merge', false);
    return res.followsCount;
  }

  async restoreBackupData(
    parsed: ParsedBackupData,
    mode: 'merge' | 'replace',
    followsOnly: boolean
  ): Promise<RestoreBackupResult> {
    if (mode === 'replace') {
      this.follows = [];
      if (this.rdb) {
        try {
          await this.rdb.executeSql('DELETE FROM follows');
        } catch (_e) {
          // ignore
        }
      }
    }

    const byKey = new Map<string, FollowRecord>();
    for (let i = 0; i < this.follows.length; i++) {
      byKey.set(this.follows[i].key, this.follows[i]);
    }
    let importedFollows = 0;
    for (let i = 0; i < parsed.follows.length; i++) {
      const f = parsed.follows[i];
      byKey.set(f.key, f);
      importedFollows++;
    }
    const mergedFollows: FollowRecord[] = [];
    byKey.forEach((v: FollowRecord) => {
      mergedFollows.push(v);
    });
    mergedFollows.sort((a: FollowRecord, b: FollowRecord) => {
      if (a.liveStatus !== b.liveStatus) {
        return a.liveStatus ? -1 : 1;
      }
      return b.online - a.online;
    });
    this.follows = mergedFollows;
    for (let i = 0; i < mergedFollows.length; i++) {
      await this.persistFollowRecord(mergedFollows[i]);
    }
    this.bumpFollowVersion();

    let importedHistory = 0;
    if (!followsOnly && parsed.history.length > 0) {
      if (mode === 'replace') {
        await this.clearHistory();
      }
      const hMap = new Map<string, HistoryRecord>();
      for (let i = 0; i < this.history.length; i++) {
        hMap.set(this.history[i].key, this.history[i]);
      }
      for (let i = 0; i < parsed.history.length; i++) {
        const h = parsed.history[i];
        hMap.set(h.key, h);
        importedHistory++;
      }
      const nextHistory: HistoryRecord[] = [];
      hMap.forEach((v: HistoryRecord) => {
        nextHistory.push(v);
      });
      nextHistory.sort((a: HistoryRecord, b: HistoryRecord) => b.watchedAt - a.watchedAt);
      this.history = nextHistory.slice(0, 120);
      if (this.prefs) {
        try {
          await this.prefs.put(LocalStoreService.KEY_HISTORY_BACKUP, JSON.stringify(this.history));
          await this.prefs.flush();
        } catch (_e) {
          // ignore
        }
      }
      const hv = AppStorage.get<number>('historyVersion') ?? 0;
      AppStorage.setOrCreate('historyVersion', hv + 1);
    }

    const nextSettings = this.getSettings();
    let addedTags = 0;
    if (parsed.tags.length > 0) {
      const tagSet = new Set<string>(nextSettings.followTags.map((x: string) => x.toLowerCase()));
      for (let i = 0; i < parsed.tags.length; i++) {
        if (!tagSet.has(parsed.tags[i].toLowerCase())) {
          tagSet.add(parsed.tags[i].toLowerCase());
          nextSettings.followTags.push(parsed.tags[i]);
          addedTags++;
        }
      }
    }

    let addedShield = 0;
    if (!followsOnly && parsed.shieldKeywords.length > 0) {
      const kwSet = new Set<string>(nextSettings.danmakuBlockKeywords.map((x: string) => x.toLowerCase()));
      for (let i = 0; i < parsed.shieldKeywords.length; i++) {
        if (!kwSet.has(parsed.shieldKeywords[i].toLowerCase())) {
          kwSet.add(parsed.shieldKeywords[i].toLowerCase());
          nextSettings.danmakuBlockKeywords.push(parsed.shieldKeywords[i]);
          addedShield++;
        }
      }
    }

    if (!followsOnly && parsed.webDavProfiles.length > 0) {
      for (let i = 0; i < parsed.webDavProfiles.length; i++) {
        const p = parsed.webDavProfiles[i];
        const exists = nextSettings.webDavProfiles.some(
          (x: WebDavProfile) => x.name === p.name || x.serverUrl === p.serverUrl
        );
        if (!exists) {
          nextSettings.webDavProfiles.push(p);
        }
      }
    }

    await this.saveSettings(nextSettings);
    return {
      followsCount: importedFollows,
      historyCount: importedHistory,
      tagsCount: addedTags,
      shieldCount: addedShield,
      unsupportedFollowCount: parsed.unsupportedFollowCount
    };
  }

  getWebDavProfiles(): WebDavProfile[] {
    return this.settings.webDavProfiles.map((p: WebDavProfile): WebDavProfile => ({
      id: p.id,
      name: p.name,
      serverUrl: p.serverUrl,
      username: p.username,
      password: p.password
    }));
  }

  getCurrentWebDavProfile(): WebDavProfile | null {
    const list = this.settings.webDavProfiles;
    if (list.length === 0) {
      return null;
    }
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === this.settings.currentWebDavProfileId) {
        return {
          id: list[i].id,
          name: list[i].name,
          serverUrl: list[i].serverUrl,
          username: list[i].username,
          password: list[i].password
        };
      }
    }
    return {
      id: list[0].id,
      name: list[0].name,
      serverUrl: list[0].serverUrl,
      username: list[0].username,
      password: list[0].password
    };
  }

  async saveWebDavProfile(profile: WebDavProfile, makeCurrent: boolean = true): Promise<void> {
    const next = this.getSettings();
    const idx = next.webDavProfiles.findIndex((p: WebDavProfile) => p.id === profile.id);
    if (idx >= 0) {
      next.webDavProfiles[idx] = profile;
    } else {
      next.webDavProfiles.push(profile);
    }
    if (makeCurrent || !next.currentWebDavProfileId) {
      next.currentWebDavProfileId = profile.id;
      next.webDavUrl = profile.serverUrl;
      next.webDavUser = profile.username;
      next.webDavPass = profile.password;
    }
    await this.saveSettings(next);
  }

  async selectWebDavProfile(profileId: string): Promise<void> {
    const next = this.getSettings();
    const target = next.webDavProfiles.find((p: WebDavProfile) => p.id === profileId);
    if (!target) {
      return;
    }
    next.currentWebDavProfileId = target.id;
    next.webDavUrl = target.serverUrl;
    next.webDavUser = target.username;
    next.webDavPass = target.password;
    await this.saveSettings(next);
  }

  async removeWebDavProfile(profileId: string): Promise<void> {
    const next = this.getSettings();
    next.webDavProfiles = next.webDavProfiles.filter((p: WebDavProfile) => p.id !== profileId);
    if (next.currentWebDavProfileId === profileId) {
      next.currentWebDavProfileId = next.webDavProfiles.length > 0 ? next.webDavProfiles[0].id : '';
    }
    await this.saveSettings(next);
  }

  async removeFollow(siteId: SiteId, roomId: string): Promise<void> {
    const key = makeRoomKey(siteId, roomId);
    this.follows = this.follows.filter((x: FollowRecord) => x.key !== key);
    if (this.rdb) {
      try {
        const pred = new relationalStore.RdbPredicates('follows');
        pred.equalTo('room_key', key);
        await this.rdb.delete(pred);
      } catch (_e) {
        // ignore
      }
    }
    await this.flushFollowBackup();
    this.bumpFollowVersion();
  }

  private async persistFollowRecord(rec: FollowRecord): Promise<void> {
    if (this.rdb) {
      try {
        const values: relationalStore.ValuesBucket = {
          'room_key': rec.key,
          'site_id': rec.siteId,
          'room_id': rec.roomId,
          'user_name': rec.userName,
          'user_avatar': rec.userAvatar,
          'title': rec.title,
          'cover': rec.cover,
          'area_name': rec.areaName,
          'live_status': rec.liveStatus ? 1 : 0,
          'online': rec.online,
          'added_at': rec.addedAt,
          'updated_at': rec.updatedAt
        };
        await this.rdb.insert('follows', values, relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
      } catch (_e) {
        // ignore
      }
    }
    await this.flushFollowBackup();
  }

  private async flushFollowBackup(): Promise<void> {
    if (this.prefs) {
      try {
        await this.prefs.put(LocalStoreService.KEY_FOLLOWS_BACKUP, JSON.stringify(this.follows));
        await this.prefs.flush();
      } catch (_e) {
        // ignore
      }
    }
  }

  private bumpFollowVersion(): void {
    const v = AppStorage.get<number>('followVersion') ?? 0;
    AppStorage.setOrCreate('followVersion', v + 1);
  }

  getHistory(): HistoryRecord[] {
    return this.history.slice();
  }

  async recordHistory(room: LiveRoomItem, streamUrl?: string): Promise<void> {
    const key = makeRoomKey(room.siteId, room.roomId);
    const rec: HistoryRecord = {
      key,
      siteId: room.siteId,
      roomId: room.roomId,
      userName: room.userName,
      userAvatar: room.userAvatar,
      title: room.title,
      cover: room.cover,
      areaName: room.areaName,
      watchedAt: Date.now(),
      streamUrl: streamUrl ?? ''
    };
    this.history = [rec, ...this.history.filter((x: HistoryRecord) => x.key !== key)].slice(0, 120);
    if (this.rdb) {
      try {
        const values: relationalStore.ValuesBucket = {
          'room_key': rec.key,
          'site_id': rec.siteId,
          'room_id': rec.roomId,
          'user_name': rec.userName,
          'user_avatar': rec.userAvatar,
          'title': rec.title,
          'cover': rec.cover,
          'area_name': rec.areaName,
          'watched_at': rec.watchedAt,
          'stream_url': rec.streamUrl ?? ''
        };
        await this.rdb.insert('watch_history', values, relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
      } catch (_e) {
        // ignore
      }
    }
    if (this.prefs) {
      try {
        await this.prefs.put(LocalStoreService.KEY_HISTORY_BACKUP, JSON.stringify(this.history));
        await this.prefs.flush();
      } catch (_e) {
        // ignore
      }
    }
    const v = AppStorage.get<number>('historyVersion') ?? 0;
    AppStorage.setOrCreate('historyVersion', v + 1);
  }

  async clearHistory(): Promise<void> {
    this.history = [];
    if (this.rdb) {
      try {
        await this.rdb.executeSql('DELETE FROM watch_history');
      } catch (_e) {
        // ignore
      }
    }
    if (this.prefs) {
      try {
        await this.prefs.put(LocalStoreService.KEY_HISTORY_BACKUP, '[]');
        await this.prefs.flush();
      } catch (_e) {
        // ignore
      }
    }
    const v = AppStorage.get<number>('historyVersion') ?? 0;
    AppStorage.setOrCreate('historyVersion', v + 1);
  }

  getSearchHistory(): string[] {
    return this.searchHistory.slice();
  }

  async addSearchKeyword(keyword: string): Promise<void> {
    const trimmed = keyword.trim();
    if (trimmed.length === 0) {
      return;
    }
    this.searchHistory = [trimmed, ...this.searchHistory.filter((x: string) => x !== trimmed)].slice(0, 20);
    if (this.prefs) {
      try {
        await this.prefs.put(LocalStoreService.KEY_SEARCH_HISTORY, JSON.stringify(this.searchHistory));
        await this.prefs.flush();
      } catch (_e) {
        // ignore
      }
    }
  }

  async clearSearchHistory(): Promise<void> {
    this.searchHistory = [];
    if (this.prefs) {
      try {
        await this.prefs.put(LocalStoreService.KEY_SEARCH_HISTORY, '[]');
        await this.prefs.flush();
      } catch (_e) {
        // ignore
      }
    }
  }

  getIptvSources(): IptvSource[] {
    return this.iptvSources.slice();
  }

  async saveIptvSource(source: IptvSource): Promise<void> {
    this.iptvSources = [source, ...this.iptvSources.filter((x: IptvSource) => x.id !== source.id)];
    await this.flushIptvSources();
  }

  async removeIptvSource(sourceId: string): Promise<void> {
    this.iptvSources = this.iptvSources.filter((x: IptvSource) => x.id !== sourceId);
    await this.flushIptvSources();
  }

  private async flushIptvSources(): Promise<void> {
    if (this.prefs) {
      try {
        await this.prefs.put(LocalStoreService.KEY_IPTV_SOURCES, JSON.stringify(this.iptvSources));
        await this.prefs.flush();
      } catch (_e) {
        // ignore
      }
    }
    const v = AppStorage.get<number>('iptvVersion') ?? 0;
    AppStorage.setOrCreate('iptvVersion', v + 1);
  }
}
