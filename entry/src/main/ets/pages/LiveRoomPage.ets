import router from '@ohos.router';
import window from '@ohos.window';
import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { DARK_THEATER_THEME, PureThemeTokens, ThemeManager } from '../common/Theme';
import { DanmakuOverlay, DanmakuOverlayController } from '../components/DanmakuOverlay';
import { DlnaCastService, DlnaDevice } from '../core/cast/DlnaCastService';
import { DanmakuClient } from '../core/danmaku/DanmakuClient';
import { AvPlayerEngine } from '../core/media/AvPlayerEngine';
import { AvSessionController } from '../core/media/AvSessionController';
import {
  LiveMediaSelector,
  LivePlayerEngine,
  PlayerPlaybackState,
  PlayerScaleMode
} from '../core/media/LivePlayerEngine';
import { PiPControllerHelper } from '../core/media/PiPControllerHelper';
import { LiveRecordService } from '../core/record/LiveRecordService';
import { SiteRegistry } from '../core/sites/LiveSite';
import { LocalStoreService } from '../core/store/LocalStoreService';
import {
  AppSettings,
  DanmakuMessage,
  DEFAULT_APP_SETTINGS,
  formatOnlineCount,
  getSiteMeta,
  LivePlayLine,
  LivePlayQuality,
  LiveRoomDetail,
  LiveRoomRouteParams,
  SiteId,
  ThemeMode
} from '../model/LiveModels';

const SLEEP_PRESETS: number[] = [0, 15, 30, 45, 60, 90, 120];

@Entry
@Component
struct LiveRoomPage {
  @StorageProp('safeAreaTop') safeAreaTop: number = 38;
  @StorageProp('safeAreaBottom') safeAreaBottom: number = 16;
  @StorageProp('windowWidthVp') windowWidthVp: number = 390;
  @StorageProp('appThemeMode') appThemeMode: ThemeMode = 'auto';
  @StorageProp('systemColorMode') systemColorMode: number = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;

  @State siteId: SiteId = 'bilibili';
  @State roomId: string = '';
  @State title: string = '正在加载直播间...';
  @State userName: string = '';
  @State userAvatar: string = '';
  @State cover: string = '';
  @State areaName: string = '';
  @State onlineCount: number = 0;
  @State liveStatus: boolean = true;
  @State introduction: string = '';
  @State notice: string = '';

  @State isFollowed: boolean = false;
  @State isFullScreen: boolean = false;
  @State showControls: boolean = true;
  @State isLocked: boolean = false;
  @State isAudioOnly: boolean = false;
  @State isMirrored: boolean = false;
  @State isRecording: boolean = false;
  @State isPipSupported: boolean = false;

  @State playerState: PlayerPlaybackState = 'loading';
  @State statusMessage: string = '正在解析直播地址...';
  @State isBuffering: boolean = false;
  @State isMuted: boolean = false;
  @State scaleMode: PlayerScaleMode = 'fit';

  // Gesture HUD (left brightness / right volume) & true video aspect-ratio state
  @State gestureHint: string = '';
  @State videoWidth: number = 16;
  @State videoHeight: number = 9;
  @State stageWidthVp: number = 390;
  @State stageHeightVp: number = 220;
  private currentBrightness: number = 0.6;
  private currentVolume: number = 0.85;
  private gestureStartY: number = 0;
  private gestureSide: 'left' | 'right' | 'none' = 'none';

  // Sleep Timer
  @State sleepMinutesLeft: number = 0;
  private sleepTimerId: number = -1;

  // DLNA Casting
  @State showCastSheet: boolean = false;
  @State castScanning: boolean = false;
  @State castDevices: DlnaDevice[] = [];
  @State activeCastDevice: DlnaDevice | null = null;
  @State castStatusMsg: string = '';

  // Tools & Sheets
  @State showStreamSheet: boolean = false;
  @State showDanmakuSheet: boolean = false;
  @State showToolsSheet: boolean = false;

  @State qualities: LivePlayQuality[] = [];
  @State currentQualityIndex: number = 0;
  @State playLines: LivePlayLine[] = [];
  @State currentLineIndex: number = 0;

  @State activePanelTab: number = 0;
  @State danmakuStatus: string = '准备连接弹幕...';
  @State chatMessages: DanmakuMessage[] = [];
  @State settings: AppSettings = DEFAULT_APP_SETTINGS;

  private readonly xComponentController: XComponentController = new XComponentController();
  private readonly playerEngine: LivePlayerEngine = new AvPlayerEngine();
  private readonly danmakuClient: DanmakuClient = new DanmakuClient();
  private readonly danmakuOverlayCtrl: DanmakuOverlayController = new DanmakuOverlayController();
  private readonly avSession: AvSessionController = new AvSessionController();
  private readonly pipHelper: PiPControllerHelper = new PiPControllerHelper();
  private readonly chatScroller: Scroller = new Scroller();

  private roomDetail: LiveRoomDetail | null = null;
  private hideControlTimer: number = -1;
  private routeParams: LiveRoomRouteParams | null = null;
  private failoverAttempted: number = 0;

  private getTheme(): PureThemeTokens {
    return ThemeManager.resolve(this.appThemeMode, this.systemColorMode);
  }

  aboutToAppear(): void {
    const store = LocalStoreService.getInstance();
    this.settings = store.getSettings();
    this.isPipSupported = PiPControllerHelper.isSupported();
    const rawParams = router.getParams() as LiveRoomRouteParams | undefined;
    if (rawParams) {
      this.routeParams = rawParams;
      this.siteId = rawParams.siteId ?? 'bilibili';
      this.roomId = rawParams.roomId ?? '';
      this.title = rawParams.title ?? `直播间 ${this.roomId}`;
      this.userName = rawParams.userName ?? '';
      this.userAvatar = rawParams.userAvatar ?? '';
      this.cover = rawParams.cover ?? '';
      this.areaName = rawParams.areaName ?? '';
    }
    this.isFollowed = store.isFollowed(this.siteId, this.roomId);
    this.isRecording = LiveRecordService.getInstance().isRoomRecording(this.siteId, this.roomId);
    this.isAudioOnly = !!getSiteMeta(this.siteId).isVoiceOnly;
    this.bindPlayerCallbacks();
    this.applyKeepScreenOn(this.settings.keepScreenOn);
    void this.initPiP();
    void this.loadRoom();
    this.scheduleAutoHideControls();
  }

  aboutToDisappear(): void {
    this.clearHideTimer();
    this.clearSleepTimer();
    this.danmakuClient.stop();
    this.danmakuOverlayCtrl.clear();
    this.pipHelper.destroy();
    void this.playerEngine.release();
    void this.avSession.destroy();
    if (this.isFullScreen) {
      this.applyFullscreenMode(false);
    }
    this.applyKeepScreenOn(false);
  }

  onBackPress(): boolean {
    if (this.showStreamSheet || this.showDanmakuSheet || this.showToolsSheet || this.showCastSheet) {
      this.showStreamSheet = false;
      this.showDanmakuSheet = false;
      this.showToolsSheet = false;
      this.showCastSheet = false;
      return true;
    }
    if (this.isLocked) {
      this.isLocked = false;
      return true;
    }
    if (this.isFullScreen) {
      this.toggleFullScreen();
      return true;
    }
    return false;
  }

  private async initPiP(): Promise<void> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    await this.pipHelper.init(ctx, this.xComponentController, this.settings.autoPipOnBackground, {
      onPlay: () => {
        void this.playerEngine.play();
      },
      onPause: () => {
        void this.playerEngine.pause();
      }
    });
  }

  private bindPlayerCallbacks(): void {
    this.playerEngine.setCallbacks({
      onStateChange: (state: PlayerPlaybackState, message?: string) => {
        this.playerState = state;
        if (message) {
          this.statusMessage = message;
        }
        if (state === 'playing') {
          this.failoverAttempted = 0;
          this.statusMessage = '';
          void this.avSession.updatePlaybackState(true);
        } else if (state === 'paused' || state === 'stopped') {
          void this.avSession.updatePlaybackState(false);
        }
      },
      onVideoSizeChange: (w: number, h: number) => {
        if (w > 0 && h > 0) {
          this.videoWidth = w;
          this.videoHeight = h;
          this.pipHelper.updateVideoSize(w, h);
        }
      },
      onBufferingChange: (buffering: boolean) => {
        this.isBuffering = buffering;
      },
      onError: (_code: number, message: string) => {
        if (this.failoverAttempted + 1 < this.playLines.length) {
          this.failoverAttempted++;
          const nextIdx = (this.currentLineIndex + 1) % this.playLines.length;
          this.currentLineIndex = nextIdx;
          const nextLine = this.playLines[nextIdx];
          this.statusMessage = `当前线路异常，自动切换至 ${nextLine.lineName}...`;
          void this.playerEngine.open(nextLine, true);
        } else {
          this.statusMessage = `播放失败: ${message}（点击右上角刷新或切换线路）`;
        }
      }
    });
  }

  private async loadRoom(): Promise<void> {
    this.playerState = 'loading';
    this.statusMessage = '正在获取直播间信息...';
    this.failoverAttempted = 0;

    // 1. Local recorded file playback
    if (this.routeParams && this.routeParams.localFilePath) {
      const localLine: LivePlayLine = {
        lineName: '本地录像文件',
        url: `file://${this.routeParams.localFilePath}`,
        format: 'auto',
        headers: {}
      };
      this.qualities = [{ quality: '本地录像', sortOrder: 100, code: 'local', extra: '' }];
      this.playLines = [localLine];
      this.currentQualityIndex = 0;
      this.currentLineIndex = 0;
      this.danmakuStatus = '本地录像回放';
      this.liveStatus = true;
      await this.startPlaybackAt(0);
      return;
    }

    // 2. Direct IPTV channel playback
    if (this.siteId === 'iptv' && this.routeParams) {
      const urls: string[] = [];
      if (this.routeParams.directUrls && this.routeParams.directUrls.length > 0) {
        for (let i = 0; i < this.routeParams.directUrls.length; i++) {
          urls.push(this.routeParams.directUrls[i]);
        }
      } else if (this.routeParams.directUrl) {
        urls.push(this.routeParams.directUrl);
      }
      const headers = this.routeParams.directHeaders ?? {};
      const lines: LivePlayLine[] = [];
      for (let i = 0; i < urls.length; i++) {
        lines.push({
          lineName: `电视源 ${i + 1}`,
          url: urls[i],
          format: LiveMediaSelector.inferFormat(urls[i]),
          headers
        });
      }
      this.qualities = [{ quality: '原画', sortOrder: 100, code: 'default', extra: '' }];
      this.currentQualityIndex = 0;
      this.playLines = LiveMediaSelector.orderLines(lines, this.settings.preferHls);
      this.currentLineIndex = 0;
      this.danmakuStatus = 'IPTV 频道无实时弹幕';
      this.liveStatus = true;

      if (this.playLines.length > 0) {
        await this.startPlaybackAt(0);
        await this.recordHistory(this.playLines[0].url);
      } else {
        this.playerState = 'error';
        this.statusMessage = '该 IPTV 频道缺少有效播放地址';
      }
      return;
    }

    const site = SiteRegistry.getInstance().getSite(this.siteId);
    if (!site) {
      this.playerState = 'error';
      this.statusMessage = `不支持的平台: ${this.siteId}`;
      return;
    }

    try {
      const detail = await site.getRoomDetail(this.roomId);
      this.roomDetail = detail;
      this.title = detail.title || this.title;
      this.userName = detail.userName || this.userName;
      this.userAvatar = detail.userAvatar || this.userAvatar;
      this.cover = detail.cover || this.cover;
      this.areaName = detail.areaName || this.areaName;
      this.onlineCount = detail.online;
      this.liveStatus = detail.liveStatus;
      this.introduction = detail.introduction;
      this.notice = detail.notice;

      await this.recordHistory();
      this.startDanmaku(detail);

      if (!detail.liveStatus && !detail.isRecord) {
        this.playerState = 'stopped';
        this.statusMessage = '主播当前未开播';
        return;
      }

      const qs = await site.getPlayQualities(detail);
      this.qualities = qs;
      this.currentQualityIndex = 0;
      if (qs.length > 0) {
        await this.loadQualityStreams(detail, qs[0]);
      } else {
        this.playerState = 'error';
        this.statusMessage = '未获取到可用画质列表';
      }
    } catch (err) {
      this.playerState = 'error';
      const msg = err instanceof Error ? err.message : String(err);
      this.statusMessage = `解析失败: ${msg}`;
    }
  }

  private async loadQualityStreams(detail: LiveRoomDetail, quality: LivePlayQuality): Promise<void> {
    const site = SiteRegistry.getInstance().getSite(this.siteId);
    if (!site) {
      return;
    }
    this.playerState = 'loading';
    this.statusMessage = `正在获取「${quality.quality}」播放线路...`;
    try {
      const rawLines = await site.getPlayUrls(detail, quality);
      const ordered = LiveMediaSelector.orderLines(rawLines, this.settings.preferHls);
      this.playLines = ordered;
      this.currentLineIndex = 0;
      this.failoverAttempted = 0;
      if (ordered.length > 0) {
        await this.startPlaybackAt(0);
      } else {
        this.playerState = 'error';
        this.statusMessage = '当前画质无可用播放线路';
      }
    } catch (err) {
      this.playerState = 'error';
      const msg = err instanceof Error ? err.message : String(err);
      this.statusMessage = `获取线路失败: ${msg}`;
    }
  }

  private async startPlaybackAt(lineIndex: number): Promise<void> {
    if (lineIndex < 0 || lineIndex >= this.playLines.length) {
      return;
    }
    this.currentLineIndex = lineIndex;
    const line = this.playLines[lineIndex];
    await this.playerEngine.open(line, this.settings.autoPlay);

    if (this.settings.backgroundPlay) {
      const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
      void this.avSession.activate(ctx, this.title, this.userName || getSiteMeta(this.siteId).name, this.cover, {
        onPlay: () => {
          void this.playerEngine.play();
        },
        onPause: () => {
          void this.playerEngine.pause();
        },
        onStop: () => {
          void this.playerEngine.stop();
        }
      });
    }
  }

  private startDanmaku(detail: LiveRoomDetail): void {
    this.danmakuClient.configureFilter({
      blockKeywords: this.settings.danmakuBlockKeywords,
      highlightKeywords: this.settings.danmakuHighlightKeywords,
      dedupEnabled: this.settings.danmakuDedupEnabled,
      dedupWindowMs: 4000,
      similarityEnabled: this.settings.danmakuSimilarityEnabled,
      similarityThreshold: 0.8
    });
    this.danmakuClient.start(detail, {
      onMessage: (msg: DanmakuMessage) => {
        this.danmakuOverlayCtrl.push(msg);
        const next = this.chatMessages.length >= 160
          ? this.chatMessages.slice(this.chatMessages.length - 120)
          : this.chatMessages.slice();
        next.push(msg);
        this.chatMessages = next;
        try {
          this.chatScroller.scrollEdge(Edge.Bottom);
        } catch (_e) {
          // ignore
        }
      },
      onOnlineChange: (count: number) => {
        if (count > 0) {
          this.onlineCount = count;
        }
      },
      onStatusChange: (status: string) => {
        this.danmakuStatus = status;
      }
    });
  }

  private async recordHistory(streamUrl?: string): Promise<void> {
    await LocalStoreService.getInstance().recordHistory(
      {
        siteId: this.siteId,
        roomId: this.roomId,
        title: this.title,
        userName: this.userName || getSiteMeta(this.siteId).name,
        userAvatar: this.userAvatar,
        cover: this.cover,
        online: this.onlineCount,
        areaName: this.areaName,
        liveStatus: this.liveStatus
      },
      streamUrl
    );
  }

  private async toggleFollow(): Promise<void> {
    const followed = await LocalStoreService.getInstance().toggleFollow({
      siteId: this.siteId,
      roomId: this.roomId,
      title: this.title,
      userName: this.userName || getSiteMeta(this.siteId).name,
      userAvatar: this.userAvatar,
      cover: this.cover,
      online: this.onlineCount,
      areaName: this.areaName,
      liveStatus: this.liveStatus
    });
    this.isFollowed = followed;
  }

  private toggleRecording(): void {
    const recService = LiveRecordService.getInstance();
    if (this.isRecording) {
      recService.stopRoomRecording(this.siteId, this.roomId);
      this.isRecording = false;
      this.gestureHint = '已停止录制，可在「录制中心」查看';
      setTimeout(() => {
        this.gestureHint = '';
      }, 2000);
      return;
    }
    if (this.playLines.length <= this.currentLineIndex) {
      this.gestureHint = '尚无可用直播流，无法录制';
      return;
    }
    const line = this.playLines[this.currentLineIndex];
    if (line.url.startsWith('file://')) {
      return;
    }
    try {
      recService.startRecording(this.siteId, this.roomId, this.title, this.userName || this.roomId, line);
      this.isRecording = true;
      this.gestureHint = '已开始录制到「录制中心」';
      setTimeout(() => {
        this.gestureHint = '';
      }, 2000);
    } catch (err) {
      this.gestureHint = `录制启动失败: ${err instanceof Error ? err.message : String(err)}`;
    }
  }

  private async enterPiP(): Promise<void> {
    const ok = await this.pipHelper.start();
    if (!ok) {
      this.gestureHint = '当前设备/窗口暂不支持画中画小窗';
      setTimeout(() => {
        this.gestureHint = '';
      }, 2000);
    }
  }

  private async openCastSheet(): Promise<void> {
    this.showToolsSheet = false;
    this.showCastSheet = true;
    this.castScanning = true;
    this.castStatusMsg = '正在扫描局域网 DLNA 电视与投屏设备...';
    try {
      const devs = await DlnaCastService.discoverDevices(3500);
      this.castDevices = devs;
      this.castStatusMsg = devs.length > 0 ? `发现 ${devs.length} 台投屏设备` : '未发现 DLNA 设备，请确认处于同一 Wi-Fi';
    } catch (_e) {
      this.castStatusMsg = '扫描失败，请确认网络权限';
    } finally {
      this.castScanning = false;
    }
  }

  private async castToDevice(dev: DlnaDevice): Promise<void> {
    if (this.playLines.length <= this.currentLineIndex) {
      this.castStatusMsg = '尚无可用直播流地址';
      return;
    }
    const line = this.playLines[this.currentLineIndex];
    this.castStatusMsg = `正在投送到 ${dev.name}...`;
    try {
      await DlnaCastService.castStream(dev, line.url, this.title);
      this.activeCastDevice = dev;
      this.castStatusMsg = `已投屏至 ${dev.name}`;
    } catch (err) {
      this.castStatusMsg = `投屏失败: ${err instanceof Error ? err.message : String(err)}`;
    }
  }

  private setSleepTimer(minutes: number): void {
    this.clearSleepTimer();
    this.sleepMinutesLeft = minutes;
    if (minutes <= 0) {
      return;
    }
    this.sleepTimerId = setInterval(() => {
      if (this.sleepMinutesLeft <= 1) {
        this.clearSleepTimer();
        this.sleepMinutesLeft = 0;
        void this.playerEngine.pause();
        this.statusMessage = '定时关闭已触发，已暂停播放';
      } else {
        this.sleepMinutesLeft--;
      }
    }, 60000);
  }

  private clearSleepTimer(): void {
    if (this.sleepTimerId !== -1) {
      clearInterval(this.sleepTimerId);
      this.sleepTimerId = -1;
    }
  }

  private applyBrightnessDelta(delta: number): void {
    this.currentBrightness = Math.max(0.05, Math.min(1.0, this.currentBrightness + delta));
    const stage = AppStorage.get<window.WindowStage>('mainWindowStage');
    if (stage) {
      try {
        void stage.getMainWindowSync().setWindowBrightness(this.currentBrightness);
      } catch (_e) {
        // ignore
      }
    }
    this.gestureHint = `亮度 ${Math.round(this.currentBrightness * 100)}%`;
  }

  private applyVolumeDelta(delta: number): void {
    this.currentVolume = Math.max(0.0, Math.min(1.0, this.currentVolume + delta));
    this.isMuted = this.currentVolume <= 0.01;
    this.playerEngine.setMuted(this.isMuted);
    this.playerEngine.setVolume(this.currentVolume);
    this.gestureHint = `音量 ${Math.round(this.currentVolume * 100)}%`;
  }

  private togglePlayPause(): void {
    if (this.playerState === 'playing') {
      void this.playerEngine.pause();
    } else if (this.playerState === 'paused') {
      void this.playerEngine.play();
    } else if (this.playLines.length > 0) {
      void this.startPlaybackAt(this.currentLineIndex);
    } else {
      void this.loadRoom();
    }
    this.scheduleAutoHideControls();
  }

  private toggleFullScreen(): void {
    const next = !this.isFullScreen;
    this.isFullScreen = next;
    this.applyFullscreenMode(next);
    this.scheduleAutoHideControls();
  }

  private applyFullscreenMode(full: boolean): void {
    const stage = AppStorage.get<window.WindowStage>('mainWindowStage');
    if (!stage) {
      return;
    }
    try {
      const mainWin = stage.getMainWindowSync();
      void mainWin.setPreferredOrientation(full ? window.Orientation.LANDSCAPE : window.Orientation.PORTRAIT);
      void mainWin.setWindowSystemBarEnable(full ? [] : ['status', 'navigation']);
    } catch (_e) {
      // ignore
    }
  }

  private applyKeepScreenOn(keep: boolean): void {
    const stage = AppStorage.get<window.WindowStage>('mainWindowStage');
    if (!stage) {
      return;
    }
    try {
      void stage.getMainWindowSync().setWindowKeepScreenOn(keep);
    } catch (_e) {
      // ignore
    }
  }

  private clearHideTimer(): void {
    if (this.hideControlTimer !== -1) {
      clearTimeout(this.hideControlTimer);
      this.hideControlTimer = -1;
    }
  }

  private scheduleAutoHideControls(): void {
    this.clearHideTimer();
    this.showControls = true;
    this.hideControlTimer = setTimeout(() => {
      if (this.playerState === 'playing' && !this.showStreamSheet && !this.showDanmakuSheet && !this.showToolsSheet && !this.showCastSheet) {
        this.showControls = false;
      }
    }, 4500);
  }

  private currentQualityLineLabel(): string {
    const q = this.qualities.length > this.currentQualityIndex
      ? this.qualities[this.currentQualityIndex].quality
      : '画质';
    const l = this.playLines.length > this.currentLineIndex
      ? this.playLines[this.currentLineIndex].lineName
      : '线路';
    return `${q} · ${l}`;
  }

  private applyDanmakuPreset(preset: 'comfort' | 'minimal' | 'dense'): void {
    if (preset === 'comfort') {
      this.updateDanmakuSettings({ danmakuFontSize: 16, danmakuOpacity: 0.88, danmakuArea: 0.45, danmakuSpeed: 1.0 });
    } else if (preset === 'minimal') {
      this.updateDanmakuSettings({ danmakuFontSize: 14, danmakuOpacity: 0.72, danmakuArea: 0.25, danmakuSpeed: 0.9 });
    } else {
      this.updateDanmakuSettings({ danmakuFontSize: 18, danmakuOpacity: 0.95, danmakuArea: 0.85, danmakuSpeed: 1.2 });
    }
  }

  private updateDanmakuSettings(patch: Partial<AppSettings>): void {
    const cur = LocalStoreService.getInstance().getSettings();
    const next: AppSettings = {
      themeMode: cur.themeMode,
      danmakuEnabled: patch.danmakuEnabled ?? cur.danmakuEnabled,
      danmakuFontSize: patch.danmakuFontSize ?? cur.danmakuFontSize,
      danmakuOpacity: patch.danmakuOpacity ?? cur.danmakuOpacity,
      danmakuArea: patch.danmakuArea ?? cur.danmakuArea,
      danmakuSpeed: patch.danmakuSpeed ?? cur.danmakuSpeed,
      danmakuBlockKeywords: cur.danmakuBlockKeywords,
      danmakuHighlightKeywords: cur.danmakuHighlightKeywords,
      danmakuDedupEnabled: patch.danmakuDedupEnabled ?? cur.danmakuDedupEnabled,
      danmakuSimilarityEnabled: patch.danmakuSimilarityEnabled ?? cur.danmakuSimilarityEnabled,
      preferHls: cur.preferHls,
      autoPlay: cur.autoPlay,
      autoPipOnBackground: cur.autoPipOnBackground,
      backgroundPlay: cur.backgroundPlay,
      keepScreenOn: cur.keepScreenOn,
      liveAlertEnabled: cur.liveAlertEnabled,
      autoRefreshOnStart: cur.autoRefreshOnStart,
      playerBackend: cur.playerBackend,
      bilibiliCookie: cur.bilibiliCookie,
      douyinCookie: cur.douyinCookie,
      siteCookies: cur.siteCookies,
      webDavUrl: cur.webDavUrl,
      webDavUser: cur.webDavUser,
      webDavPass: cur.webDavPass,
      webDavPath: cur.webDavPath,
      webDavProfiles: cur.webDavProfiles,
      currentWebDavProfileId: cur.currentWebDavProfileId,
      webDavAutoBackup: cur.webDavAutoBackup,
      followTags: cur.followTags,
      enabledSites: cur.enabledSites
    };
    this.settings = next;
    this.danmakuClient.configureFilter({
      blockKeywords: next.danmakuBlockKeywords,
      highlightKeywords: next.danmakuHighlightKeywords,
      dedupEnabled: next.danmakuDedupEnabled,
      dedupWindowMs: 4000,
      similarityEnabled: next.danmakuSimilarityEnabled,
      similarityThreshold: 0.8
    });
    void LocalStoreService.getInstance().saveSettings(next);
  }

  private fittedSurfaceWidth(): number {
    const sw = this.stageWidthVp > 0 ? this.stageWidthVp : 390;
    const sh = this.stageHeightVp > 0 ? this.stageHeightVp : 220;
    if (this.scaleMode === 'fill' || this.videoWidth <= 0 || this.videoHeight <= 0) {
      return sw;
    }
    const videoRatio = this.videoWidth / this.videoHeight;
    const stageRatio = sw / sh;
    return videoRatio >= stageRatio ? sw : sh * videoRatio;
  }

  private fittedSurfaceHeight(): number {
    const sw = this.stageWidthVp > 0 ? this.stageWidthVp : 390;
    const sh = this.stageHeightVp > 0 ? this.stageHeightVp : 220;
    if (this.scaleMode === 'fill' || this.videoWidth <= 0 || this.videoHeight <= 0) {
      return sh;
    }
    const videoRatio = this.videoWidth / this.videoHeight;
    const stageRatio = sw / sh;
    return videoRatio >= stageRatio ? sw / videoRatio : sh;
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        // Portrait Top Bar ABOVE video (prevents status bar overlap & matches reference layout)
        if (!this.isFullScreen) {
          Row({ space: 10 }) {
            Stack() {
              SymbolGlyph($r('sys.symbol.chevron_left'))
                .fontSize(20)
                .fontColor([this.getTheme().textPrimary])
            }
            .width(36)
            .height(36)
            .borderRadius(18)
            .backgroundColor(this.getTheme().bgElevated)
            .onClick(() => {
              router.back();
            })

            if (this.userAvatar) {
              Image(this.userAvatar)
                .width(36)
                .height(36)
                .borderRadius(18)
                .objectFit(ImageFit.Cover)
                .backgroundColor(this.getTheme().bgElevated)
            } else {
              Column() {
                Text(getSiteMeta(this.siteId).shortName)
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#FFFFFF')
              }
              .width(36)
              .height(36)
              .borderRadius(18)
              .justifyContent(FlexAlign.Center)
              .backgroundColor(getSiteMeta(this.siteId).brandColor)
            }

            Column({ space: 2 }) {
              Text(this.title || this.userName)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.getTheme().textPrimary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Row({ space: 5 }) {
                Text(this.userName || getSiteMeta(this.siteId).name)
                  .fontSize(11.5)
                  .fontColor(this.getTheme().textSecondary)
                  .maxLines(1)
                  .constraintSize({ maxWidth: 110 })
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (this.onlineCount > 0) {
                  Text(`· ${formatOnlineCount(this.onlineCount)}`)
                    .fontSize(11.5)
                    .fontColor(this.getTheme().textMuted)
                }
              }
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            if (this.siteId !== 'iptv') {
              Button(this.isFollowed ? '已关注' : '+ 关注')
                .height(32)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.isFollowed ? this.getTheme().brandPrimary : '#FFFFFF')
                .backgroundColor(this.isFollowed ? this.getTheme().brandSoft : this.getTheme().brandPrimary)
                .borderRadius(16)
                .padding({ left: 11, right: 11 })
                .onClick(() => {
                  void this.toggleFollow();
                })
            }

            Stack() {
              SymbolGlyph($r('sys.symbol.square_grid_2x2'))
                .fontSize(17)
                .fontColor([this.getTheme().textPrimary])
            }
            .width(36)
            .height(36)
            .borderRadius(18)
            .backgroundColor(this.getTheme().bgElevated)
            .onClick(() => {
              this.showToolsSheet = true;
            })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: this.safeAreaTop + 6, bottom: 10 })
          .backgroundColor(this.getTheme().bgCard)
        }

        // Video Stage (pure black theater; XComponent sized to true video aspect ratio)
        Stack({ alignContent: Alignment.Center }) {
          XComponent({
            id: 'purelive_video_surface',
            type: XComponentType.SURFACE,
            controller: this.xComponentController
          })
            .onLoad(() => {
              const sid = this.xComponentController.getXComponentSurfaceId();
              this.playerEngine.attachSurface(sid);
            })
            .scale({ x: this.isMirrored ? -1 : 1, y: 1 })
            .opacity(this.isAudioOnly ? 0.01 : 1)
            .width(this.fittedSurfaceWidth())
            .height(this.fittedSurfaceHeight())

          // Audio-Only Cover Overlay (also for voice-live platforms like Missevan)
          if (this.isAudioOnly) {
            Column({ space: 10 }) {
              if (this.userAvatar || this.cover) {
                Image(this.userAvatar || this.cover)
                  .width(74)
                  .height(74)
                  .borderRadius(37)
                  .objectFit(ImageFit.Cover)
              }
              Text('仅听声音模式 · 正在后台播放音频')
                .fontSize(12)
                .fontColor('#93C5FD')
              Button('恢复画面')
                .height(30)
                .fontSize(11)
                .fontColor('#FFFFFF')
                .backgroundColor('#2563EB')
                .borderRadius(15)
                .onClick(() => {
                  this.isAudioOnly = false;
                })
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
            .backgroundColor('#E60B0E14')
          }

          // Danmaku Canvas Layer
          DanmakuOverlay({
            controller: this.danmakuOverlayCtrl,
            danmakuEnabled: this.settings.danmakuEnabled && !this.isAudioOnly,
            paused: this.playerState === 'paused',
            fontSize: this.settings.danmakuFontSize,
            opacityLevel: this.settings.danmakuOpacity,
            displayArea: this.settings.danmakuArea,
            speedMultiplier: this.settings.danmakuSpeed
          })

          // Gesture Brightness / Volume HUD
          if (this.gestureHint.length > 0) {
            Text(this.gestureHint)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .padding({ left: 16, right: 16, top: 8, bottom: 8 })
              .backgroundColor('#CC0B0E14')
              .borderRadius(18)
          }

          // Center Loading / Error Indicator
          if (this.playerState === 'loading' || this.isBuffering || this.playerState === 'error' || this.playerState === 'stopped') {
            Column({ space: 8 }) {
              if (this.playerState === 'loading' || this.isBuffering) {
                LoadingProgress().width(36).height(36).color('#3B82F6')
              }
              if (this.statusMessage.length > 0) {
                Text(this.statusMessage)
                  .fontSize(12)
                  .fontColor('#F8FAFC')
                  .textAlign(TextAlign.Center)
                  .padding({ left: 14, right: 14, top: 6, bottom: 6 })
                  .backgroundColor('#B30B0E14')
                  .borderRadius(14)
              }
              if (this.playerState === 'error') {
                Button('重试播放')
                  .height(32)
                  .fontSize(12)
                  .fontColor('#FFFFFF')
                  .backgroundColor('#2563EB')
                  .borderRadius(16)
                  .onClick(() => {
                    void this.loadRoom();
                  })
              }
            }
            .padding(16)
          }

          // Lock Screen Floating Unlock Button
          if (this.isLocked) {
            Row() {
              Text('🔒 已锁定 · 点此解锁')
                .fontSize(12)
                .fontColor('#FFFFFF')
                .backgroundColor('#B30B0E14')
                .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                .borderRadius(18)
                .onClick(() => {
                  this.isLocked = false;
                  this.scheduleAutoHideControls();
                })
            }
            .position({ x: 16, y: '45%' })
          }

          // HUD Controls Overlay
          if (this.showControls && !this.isLocked) {
            Column() {
              // Top HUD Bar (full details in fullscreen, sleek action pills in portrait)
              Row({ space: 7 }) {
                if (this.isFullScreen) {
                  Stack() {
                    SymbolGlyph($r('sys.symbol.chevron_left'))
                      .fontSize(19)
                      .fontColor(['#FFFFFF'])
                  }
                  .width(34)
                  .height(34)
                  .backgroundColor('#59000000')
                  .borderRadius(17)
                  .onClick(() => {
                    this.toggleFullScreen();
                  })

                  Column({ space: 2 }) {
                    Text(this.title)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#FFFFFF')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Row({ space: 6 }) {
                      Text(getSiteMeta(this.siteId).shortName)
                        .fontSize(10)
                        .fontColor('#FFFFFF')
                        .backgroundColor(getSiteMeta(this.siteId).brandColor)
                        .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                        .borderRadius(4)
                      if (this.userName) {
                        Text(this.userName).fontSize(11).fontColor('#D1D5DB').maxLines(1)
                      }
                      if (this.onlineCount > 0) {
                        Text(formatOnlineCount(this.onlineCount)).fontSize(11).fontColor('#93C5FD')
                      }
                      if (this.sleepMinutesLeft > 0) {
                        Text(`⏱${this.sleepMinutesLeft}m`).fontSize(10).fontColor('#FACC15')
                      }
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                } else {
                  Blank()
                }

                if (this.isPipSupported) {
                  Text('小窗')
                    .fontSize(11)
                    .fontColor('#FFFFFF')
                    .backgroundColor('#66000000')
                    .padding({ left: 9, right: 9, top: 6, bottom: 6 })
                    .borderRadius(14)
                    .onClick(() => {
                      void this.enterPiP();
                    })
                }

                Text(this.isRecording ? '● 录中' : '录制')
                  .fontSize(11)
                  .fontColor(this.isRecording ? '#FCA5A5' : '#FFFFFF')
                  .backgroundColor(this.isRecording ? '#B37F1D1D' : '#66000000')
                  .padding({ left: 9, right: 9, top: 6, bottom: 6 })
                  .borderRadius(14)
                  .onClick(() => {
                    this.toggleRecording();
                  })

                Text('投屏')
                  .fontSize(11)
                  .fontColor(this.activeCastDevice ? '#38BDF8' : '#FFFFFF')
                  .backgroundColor('#66000000')
                  .padding({ left: 9, right: 9, top: 6, bottom: 6 })
                  .borderRadius(14)
                  .onClick(() => {
                    void this.openCastSheet();
                  })

                if (this.isFullScreen) {
                  Text(this.scaleMode === 'fit' ? '原比例' : '铺满')
                    .fontSize(11)
                    .fontColor('#FFFFFF')
                    .backgroundColor('#66000000')
                    .padding({ left: 9, right: 9, top: 6, bottom: 6 })
                    .borderRadius(14)
                    .onClick(() => {
                      this.scaleMode = this.scaleMode === 'fit' ? 'fill' : 'fit';
                      this.playerEngine.setScaleMode(this.scaleMode);
                    })

                  Text('更多')
                    .fontSize(11)
                    .fontColor('#FFFFFF')
                    .backgroundColor('#66000000')
                    .padding({ left: 9, right: 9, top: 6, bottom: 6 })
                    .borderRadius(14)
                    .onClick(() => {
                      this.showToolsSheet = true;
                    })
                }
              }
              .width('100%')
              .padding({
                left: 12,
                right: 12,
                top: this.isFullScreen ? 12 : 10,
                bottom: 10
              })
              .linearGradient({
                direction: GradientDirection.Top,
                colors: [['#00000000', 0.0], ['#99000000', 1.0]]
              })

              Blank()

              // Bottom HUD Bar
              Row({ space: 7 }) {
                Text(this.playerState === 'playing' ? '暂停' : '播放')
                  .fontSize(12)
                  .fontColor('#FFFFFF')
                  .backgroundColor('#73000000')
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(14)
                  .onClick(() => {
                    this.togglePlayPause();
                  })

                Stack() {
                  SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                    .fontSize(15)
                    .fontColor(['#FFFFFF'])
                }
                .width(32)
                .height(30)
                .backgroundColor('#66000000')
                .borderRadius(15)
                .onClick(() => {
                  void this.loadRoom();
                })

                if (this.siteId !== 'iptv') {
                  Text(this.settings.danmakuEnabled ? '弹幕开' : '弹幕关')
                    .fontSize(11)
                    .fontColor(this.settings.danmakuEnabled ? '#60A5FA' : '#94A3B8')
                    .backgroundColor('#73000000')
                    .padding({ left: 9, right: 9, top: 6, bottom: 6 })
                    .borderRadius(14)
                    .onClick(() => {
                      this.updateDanmakuSettings({ danmakuEnabled: !this.settings.danmakuEnabled });
                    })
                }

                Blank()

                Text(this.currentQualityLineLabel())
                  .fontSize(11)
                  .fontColor('#F8FAFC')
                  .backgroundColor('#801E293B')
                  .border({ width: 0.6, color: '#4DFFFFFF' })
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(14)
                  .maxLines(1)
                  .constraintSize({ maxWidth: 145 })
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .onClick(() => {
                    this.showStreamSheet = true;
                  })

                Text(this.isFullScreen ? '退出' : '全屏')
                  .fontSize(12)
                  .fontColor('#FFFFFF')
                  .backgroundColor('#73000000')
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(14)
                  .onClick(() => {
                    this.toggleFullScreen();
                  })
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 14, bottom: this.isFullScreen ? 14 : 10 })
              .linearGradient({
                direction: GradientDirection.Bottom,
                colors: [['#00000000', 0.0], ['#CC000000', 1.0]]
              })
            }
            .width('100%')
            .height('100%')
          }
        }
        .width('100%')
        .height(this.isFullScreen ? '100%' : undefined)
        .aspectRatio(this.isFullScreen ? undefined : 16 / 9)
        .backgroundColor('#000000')
        .clip(true)
        .onAreaChange((_oldVal: Area, newVal: Area) => {
          const w = Number(newVal.width);
          const h = Number(newVal.height);
          if (w > 0) {
            this.stageWidthVp = w;
          }
          if (h > 0) {
            this.stageHeightVp = h;
          }
        })
        .onClick(() => {
          if (this.isLocked) {
            return;
          }
          if (this.showControls) {
            this.showControls = false;
            this.clearHideTimer();
          } else {
            this.scheduleAutoHideControls();
          }
        })
        .gesture(
          PanGesture({ direction: PanDirection.Vertical, distance: 12 })
            .onActionStart((event: GestureEvent) => {
              if (this.isLocked) {
                return;
              }
              this.gestureStartY = event.offsetY;
              const touchX = event.fingerList.length > 0 ? event.fingerList[0].localX : this.stageWidthVp / 2;
              this.gestureSide = touchX < this.stageWidthVp / 2 ? 'left' : 'right';
            })
            .onActionUpdate((event: GestureEvent) => {
              if (this.isLocked || this.gestureSide === 'none') {
                return;
              }
              const dy = this.gestureStartY - event.offsetY;
              this.gestureStartY = event.offsetY;
              const delta = dy / 180;
              if (this.gestureSide === 'left') {
                this.applyBrightnessDelta(delta);
              } else {
                this.applyVolumeDelta(delta);
              }
            })
            .onActionEnd(() => {
              this.gestureSide = 'none';
              setTimeout(() => {
                this.gestureHint = '';
              }, 900);
            })
        )

        // Portrait HarmonyOS Segmented Switch + Danmaku/Info Card (proper 16vp padded wrapper)
        if (!this.isFullScreen) {
          Column() {
            Row({ space: 4 }) {
              this.panelTabButton(0, '实时弹幕')
              this.panelTabButton(1, '房间信息')
              if (this.siteId !== 'iptv') {
                Row() {
                  Text('弹幕设置')
                    .fontSize(12.5)
                    .fontColor(this.getTheme().textSecondary)
                }
                .layoutWeight(1)
                .height(34)
                .justifyContent(FlexAlign.Center)
                .borderRadius(17)
                .onClick(() => {
                  this.showDanmakuSheet = true;
                })
              }
            }
            .width('100%')
            .padding(4)
            .backgroundColor(this.getTheme().bgElevated)
            .borderRadius(20)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 12, bottom: 10 })

          if (this.activePanelTab === 0) {
            Column() {
              Column() {
                Row() {
                  Text(this.danmakuStatus)
                    .fontSize(11.5)
                    .fontColor(this.getTheme().textMuted)
                  Blank()
                  Text('左亮度 · 右音量')
                    .fontSize(11)
                    .fontColor(this.getTheme().textMuted)
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 11, bottom: 9 })
                .border({ width: { bottom: 0.6 }, color: this.getTheme().borderSubtle })

                if (this.chatMessages.length === 0) {
                  Column({ space: 6 }) {
                    Text('等待实时弹幕流入...').fontSize(13).fontColor(this.getTheme().textSecondary)
                    Text('点击上方「弹幕设置」可调节字号、透明度与屏蔽词').fontSize(11.5).fontColor(this.getTheme().textMuted)
                  }
                  .width('100%')
                  .layoutWeight(1)
                  .justifyContent(FlexAlign.Center)
                } else {
                  List({ scroller: this.chatScroller, space: 6 }) {
                    ForEach(this.chatMessages, (msg: DanmakuMessage) => {
                      ListItem() {
                        Row({ space: 6 }) {
                          Text(`${msg.userName}:`)
                            .fontSize(12.5)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(msg.color === '#FACC15' ? '#EAB308' : this.getTheme().brandPrimary)
                          Text(msg.message)
                            .fontSize(13)
                            .fontColor(msg.color === '#FACC15' ? '#EAB308' : this.getTheme().textPrimary)
                            .layoutWeight(1)
                        }
                        .width('100%')
                        .alignItems(VerticalAlign.Top)
                        .padding({ left: 14, right: 14, top: 3, bottom: 3 })
                      }
                    }, (msg: DanmakuMessage) => msg.id)
                  }
                  .width('100%')
                  .layoutWeight(1)
                  .padding({ top: 8, bottom: 10 })
                }
              }
              .width('100%')
              .layoutWeight(1)
              .backgroundColor(this.getTheme().bgCard)
              .borderRadius(20)
              .shadow({ radius: 10, color: this.getTheme().pillShadow, offsetX: 0, offsetY: 2 })
            }
            .width('100%')
            .layoutWeight(1)
            .padding({ left: 16, right: 16, bottom: this.safeAreaBottom + 14 })
          } else {
            Scroll() {
              Column({ space: 10 }) {
                this.infoRow('直播标题', this.title)
                this.infoRow('所属平台', getSiteMeta(this.siteId).name)
                this.infoRow('房间号', this.roomId)
                this.infoRow('当前线路', this.currentQualityLineLabel())
                if (this.notice) {
                  this.infoRow('主播公告', this.notice)
                }
                if (this.introduction) {
                  this.infoRow('房间简介', this.introduction)
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 2, bottom: this.safeAreaBottom + 20 })
            }
            .width('100%')
            .layoutWeight(1)
          }
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.isFullScreen ? '#000000' : this.getTheme().bgPage)

      if (this.showStreamSheet) {
        this.streamSelectorSheet()
      }
      if (this.showDanmakuSheet) {
        this.danmakuSettingsSheet()
      }
      if (this.showToolsSheet) {
        this.roomToolsSheet()
      }
      if (this.showCastSheet) {
        this.dlnaCastSheet()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private panelTabButton(index: number, label: string) {
    Row() {
      Text(label)
        .fontSize(12.5)
        .fontWeight(this.activePanelTab === index ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.activePanelTab === index ? this.getTheme().textPrimary : this.getTheme().textSecondary)
    }
    .layoutWeight(1)
    .height(34)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.activePanelTab === index ? this.getTheme().bgCard : Color.Transparent)
    .borderRadius(17)
    .shadow(this.activePanelTab === index ? {
      radius: 6,
      color: this.getTheme().pillShadow,
      offsetX: 0,
      offsetY: 2
    } : { radius: 0, color: Color.Transparent, offsetX: 0, offsetY: 0 })
    .onClick(() => {
      this.activePanelTab = index;
    })
  }

  @Builder
  private infoRow(label: string, value: string) {
    Column({ space: 4 }) {
      Text(label).fontSize(11.5).fontColor(this.getTheme().textMuted)
      Text(value).fontSize(13.5).fontColor(this.getTheme().textPrimary)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .backgroundColor(this.getTheme().bgCard)
    .borderRadius(18)
  }

  @Builder
  private streamSelectorSheet() {
    Column() {
      Row().width('100%').layoutWeight(1).backgroundColor('#80000000').onClick(() => {
        this.showStreamSheet = false;
      })
      Column({ space: 14 }) {
        Row() {
          Text('清晰度与线路').fontSize(15).fontWeight(FontWeight.Medium).fontColor(DARK_THEATER_THEME.textPrimary)
          Blank()
          Text('关闭').fontSize(13).fontColor(DARK_THEATER_THEME.brandPrimary).onClick(() => {
            this.showStreamSheet = false;
          })
        }.width('100%')

        if (this.qualities.length > 0) {
          Text('清晰度').fontSize(12).fontColor(DARK_THEATER_THEME.textSecondary).width('100%')
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.qualities, (q: LivePlayQuality, idx: number) => {
              Text(q.quality)
                .fontSize(12)
                .fontColor(this.currentQualityIndex === idx ? '#FFFFFF' : '#F1F5F9')
                .backgroundColor(this.currentQualityIndex === idx ? '#2563EB' : '#232B3A')
                .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                .borderRadius(16)
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  this.currentQualityIndex = idx;
                  this.showStreamSheet = false;
                  if (this.roomDetail) {
                    void this.loadQualityStreams(this.roomDetail, q);
                  }
                })
            }, (q: LivePlayQuality) => `${q.code}_${q.quality}`)
          }.width('100%')
        }

        if (this.playLines.length > 0) {
          Text('播放线路（异常自动容灾切换）').fontSize(12).fontColor(DARK_THEATER_THEME.textSecondary).width('100%')
          Scroll() {
            Column({ space: 8 }) {
              ForEach(this.playLines, (line: LivePlayLine, idx: number) => {
                Row() {
                  Text(line.lineName)
                    .fontSize(13)
                    .fontColor(this.currentLineIndex === idx ? '#60A5FA' : '#F1F5F9')
                    .layoutWeight(1)
                  Text(line.format.toUpperCase())
                    .fontSize(10)
                    .fontColor('#94A3B8')
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .backgroundColor('#1F2633')
                    .borderRadius(8)
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .backgroundColor(this.currentLineIndex === idx ? '#243B82F6' : '#1F2633')
                .borderRadius(10)
                .onClick(() => {
                  this.showStreamSheet = false;
                  void this.startPlaybackAt(idx);
                })
              }, (line: LivePlayLine, idx: number) => `${idx}_${line.lineName}`)
            }.width('100%')
          }.constraintSize({ maxHeight: 200 })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: this.safeAreaBottom + 18 })
      .backgroundColor(DARK_THEATER_THEME.bgCard)
      .borderRadius({ topLeft: 18, topRight: 18 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private roomToolsSheet() {
    Column() {
      Row().width('100%').layoutWeight(1).backgroundColor('#80000000').onClick(() => {
        this.showToolsSheet = false;
      })
      Column({ space: 14 }) {
        Row() {
          Text('直播间工具').fontSize(15).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
          Blank()
          Text('关闭').fontSize(13).fontColor('#60A5FA').onClick(() => {
            this.showToolsSheet = false;
          })
        }.width('100%')

        // Quick Action Tiles
        Row({ space: 8 }) {
          this.toolPill(this.scaleMode === 'fit' ? '画面: 适应' : '画面: 铺满', false, () => {
            this.scaleMode = this.scaleMode === 'fit' ? 'fill' : 'fit';
            this.playerEngine.setScaleMode(this.scaleMode);
          })
          this.toolPill(this.isMirrored ? '镜像: 开' : '画面镜像', this.isMirrored, () => {
            this.isMirrored = !this.isMirrored;
          })
          this.toolPill(this.isAudioOnly ? '仅听声: 开' : '仅听声音', this.isAudioOnly, () => {
            this.isAudioOnly = !this.isAudioOnly;
            this.showToolsSheet = false;
          })
          this.toolPill('锁屏防误触', false, () => {
            this.showToolsSheet = false;
            this.isLocked = true;
          })
        }.width('100%')

        Row({ space: 8 }) {
          this.toolPill(this.isMuted ? '静音: 开' : '静音切换', this.isMuted, () => {
            this.isMuted = !this.isMuted;
            this.playerEngine.setMuted(this.isMuted);
          })
          this.toolPill('多画面同看', false, () => {
            this.showToolsSheet = false;
            void router.pushUrl({ url: 'pages/MultiViewPage' });
          })
        }.width('100%')

        // Sleep Timer Presets
        Text(this.sleepMinutesLeft > 0 ? `定时关闭（剩余 ${this.sleepMinutesLeft} 分钟）` : '定时关闭')
          .fontSize(12)
          .fontColor('#94A3B8')
          .width('100%')

        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(SLEEP_PRESETS, (min: number) => {
            Text(min === 0 ? '关闭' : `${min}分钟`)
              .fontSize(12)
              .fontColor(this.sleepMinutesLeft === min ? '#FFFFFF' : '#CBD5E1')
              .backgroundColor(this.sleepMinutesLeft === min ? '#2563EB' : '#232B3A')
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .borderRadius(14)
              .margin({ right: 8, bottom: 8 })
              .onClick(() => {
                this.setSleepTimer(min);
              })
          }, (min: number) => String(min))
        }.width('100%')
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: this.safeAreaBottom + 18 })
      .backgroundColor(DARK_THEATER_THEME.bgCard)
      .borderRadius({ topLeft: 18, topRight: 18 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private toolPill(label: string, active: boolean, onTap: () => void) {
    Text(label)
      .fontSize(12)
      .fontColor('#FFFFFF')
      .backgroundColor(active ? '#2563EB' : '#232B3A')
      .padding({ left: 10, right: 10, top: 9, bottom: 9 })
      .borderRadius(12)
      .layoutWeight(1)
      .textAlign(TextAlign.Center)
      .onClick(() => {
        onTap();
      })
  }

  @Builder
  private dlnaCastSheet() {
    Column() {
      Row().width('100%').layoutWeight(1).backgroundColor('#80000000').onClick(() => {
        this.showCastSheet = false;
      })
      Column({ space: 12 }) {
        Row() {
          Text('DLNA 局域网投屏').fontSize(15).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
          Blank()
          Text(this.castScanning ? '扫描中...' : '重新扫描')
            .fontSize(12)
            .fontColor('#60A5FA')
            .onClick(() => {
              void this.openCastSheet();
            })
        }.width('100%')

        Text(this.castStatusMsg).fontSize(12).fontColor('#94A3B8').width('100%')

        if (this.activeCastDevice) {
          Button(`停止投屏 (${this.activeCastDevice.name})`)
            .width('100%')
            .height(36)
            .fontSize(13)
            .fontColor('#FFFFFF')
            .backgroundColor('#EF4444')
            .borderRadius(18)
            .onClick(() => {
              const dev = this.activeCastDevice;
              if (dev) {
                void DlnaCastService.stopCast(dev).then(() => {
                  this.activeCastDevice = null;
                  this.castStatusMsg = '已停止投屏';
                });
              }
            })
        }

        ForEach(this.castDevices, (dev: DlnaDevice) => {
          Row({ space: 10 }) {
            Text('📺').fontSize(18)
            Column({ space: 2 }) {
              Text(dev.name).fontSize(14).fontColor('#FFFFFF')
              Text(dev.manufacturer || dev.location).fontSize(11).fontColor('#94A3B8').maxLines(1)
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Text('投送')
              .fontSize(12)
              .fontColor('#FFFFFF')
              .backgroundColor('#2563EB')
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(14)
              .onClick(() => {
                void this.castToDevice(dev);
              })
          }
          .width('100%')
          .padding(12)
          .backgroundColor('#1F2633')
          .borderRadius(12)
        }, (dev: DlnaDevice) => dev.id)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: this.safeAreaBottom + 18 })
      .backgroundColor(DARK_THEATER_THEME.bgCard)
      .borderRadius({ topLeft: 18, topRight: 18 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private danmakuSettingsSheet() {
    Column() {
      Row().width('100%').layoutWeight(1).backgroundColor('#80000000').onClick(() => {
        this.showDanmakuSheet = false;
      })
      Column({ space: 12 }) {
        Row() {
          Text('弹幕外观与智能过滤').fontSize(15).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
          Blank()
          Text('完成').fontSize(13).fontColor('#60A5FA').onClick(() => {
            this.showDanmakuSheet = false;
          })
        }.width('100%')

        // 3 Presets (PureLive v6)
        Row({ space: 8 }) {
          this.toolPill('精简预设', false, () => this.applyDanmakuPreset('minimal'))
          this.toolPill('舒适预设', false, () => this.applyDanmakuPreset('comfort'))
          this.toolPill('密集预设', false, () => this.applyDanmakuPreset('dense'))
        }.width('100%')

        Row() {
          Text('开启视频弹幕').fontSize(13).fontColor('#F1F5F9')
          Blank()
          Toggle({ type: ToggleType.Switch, isOn: this.settings.danmakuEnabled })
            .onChange((isOn: boolean) => {
              this.updateDanmakuSettings({ danmakuEnabled: isOn });
            })
        }.width('100%')

        Row() {
          Text('重复弹幕去重').fontSize(13).fontColor('#F1F5F9')
          Blank()
          Toggle({ type: ToggleType.Switch, isOn: this.settings.danmakuDedupEnabled })
            .onChange((isOn: boolean) => {
              this.updateDanmakuSettings({ danmakuDedupEnabled: isOn });
            })
        }.width('100%')

        this.sliderRow('字号', `${Math.round(this.settings.danmakuFontSize)}vp`, this.settings.danmakuFontSize, 12, 24, 1, (v: number) => {
          this.updateDanmakuSettings({ danmakuFontSize: Math.round(v) });
        })
        this.sliderRow('不透明度', `${Math.round(this.settings.danmakuOpacity * 100)}%`, this.settings.danmakuOpacity * 100, 30, 100, 5, (v: number) => {
          this.updateDanmakuSettings({ danmakuOpacity: Math.round(v) / 100 });
        })
        this.sliderRow('显示区域', `${Math.round(this.settings.danmakuArea * 100)}%`, this.settings.danmakuArea * 100, 25, 100, 5, (v: number) => {
          this.updateDanmakuSettings({ danmakuArea: Math.round(v) / 100 });
        })
        this.sliderRow('弹幕速度', `${this.settings.danmakuSpeed.toFixed(1)}x`, this.settings.danmakuSpeed * 10, 6, 18, 1, (v: number) => {
          this.updateDanmakuSettings({ danmakuSpeed: Math.round(v) / 10 });
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: this.safeAreaBottom + 18 })
      .backgroundColor(DARK_THEATER_THEME.bgCard)
      .borderRadius({ topLeft: 18, topRight: 18 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private sliderRow(
    label: string,
    valText: string,
    value: number,
    min: number,
    max: number,
    step: number,
    onChange: (v: number) => void
  ) {
    Column({ space: 4 }) {
      Row() {
        Text(label).fontSize(12).fontColor('#CBD5E1')
        Blank()
        Text(valText).fontSize(12).fontColor('#60A5FA')
      }.width('100%')
      Slider({ value: value, min: min, max: max, step: step })
        .selectedColor('#2563EB')
        .trackColor('#334155')
        .onChange((val: number) => {
          onChange(val);
        })
    }.width('100%')
  }
}
