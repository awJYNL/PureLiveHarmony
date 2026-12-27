import router from '@ohos.router';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { PureThemeTokens, ThemeManager } from '../common/Theme';
import { LiveRecordService } from '../core/record/LiveRecordService';
import { LocalStoreService } from '../core/store/LocalStoreService';
import { WebDavConfig, WebDavSyncService } from '../core/sync/WebDavSyncService';
import {
  AppSettings,
  DEFAULT_APP_SETTINGS,
  formatFileSize,
  SITE_METAS,
  SiteId,
  SiteMeta,
  ThemeMode
} from '../model/LiveModels';
import { WebLoginParams } from './WebLoginPage';

type ActiveSettingSheet =
  | ''
  | 'appearance'
  | 'navigation'
  | 'playback'
  | 'danmaku'
  | 'accounts'
  | 'platforms'
  | 'backup'
  | 'about';

interface LoginPlatformDef {
  siteId: SiteId;
  name: string;
  loginUrl: string;
  cookieUrl: string;
}

const LOGIN_PLATFORMS: LoginPlatformDef[] = [
  { siteId: 'bilibili', name: '哔哩哔哩', loginUrl: 'https://passport.bilibili.com/h5-app/passport/login', cookieUrl: 'https://live.bilibili.com' },
  { siteId: 'douyu', name: '斗鱼直播', loginUrl: 'https://passport.douyu.com/h5/loginActivity', cookieUrl: 'https://www.douyu.com' },
  { siteId: 'huya', name: '虎牙直播', loginUrl: 'https://www.huya.com/', cookieUrl: 'https://www.huya.com' },
  { siteId: 'douyin', name: '抖音直播', loginUrl: 'https://live.douyin.com/', cookieUrl: 'https://live.douyin.com' },
  { siteId: 'kuaishou', name: '快手直播', loginUrl: 'https://passport.kuaishou.com/pc/account/login/', cookieUrl: 'https://live.kuaishou.com' },
  { siteId: 'yy', name: 'YY 直播', loginUrl: 'https://aq.yy.com/', cookieUrl: 'https://www.yy.com' },
  { siteId: 'cc', name: '网易CC', loginUrl: 'https://cc.163.com/', cookieUrl: 'https://cc.163.com' },
  { siteId: 'twitch', name: 'Twitch', loginUrl: 'https://www.twitch.tv/login', cookieUrl: 'https://www.twitch.tv' },
  { siteId: 'soop', name: 'SOOP', loginUrl: 'https://login.sooplive.com/afreeca/login.php', cookieUrl: 'https://www.sooplive.com' }
];

@Entry
@Component
struct SettingsPage {
  @StorageProp('safeAreaTop') safeAreaTop: number = 38;
  @StorageProp('safeAreaBottom') safeAreaBottom: number = 16;
  @StorageProp('appThemeMode') appThemeMode: ThemeMode = 'auto';
  @StorageProp('systemColorMode') systemColorMode: number = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  @StorageProp('settingsVersion') @Watch('syncState') settingsVersion: number = 0;

  @State searchKeyword: string = '';
  @State activeSheet: ActiveSettingSheet = '';
  @State settings: AppSettings = DEFAULT_APP_SETTINGS;
  @State blockKeywordsText: string = '';
  @State highlightKeywordsText: string = '';
  @State webDavUrl: string = '';
  @State webDavUser: string = '';
  @State webDavPass: string = '';
  @State webDavPath: string = 'purelive_harmony_backup.json';
  @State backupText: string = '';
  @State toastText: string = '';
  @State iptvSourceCount: number = 0;
  @State recordSummary: string = '0 个录像';

  private getTheme(): PureThemeTokens {
    return ThemeManager.resolve(this.appThemeMode, this.systemColorMode);
  }

  aboutToAppear(): void {
    this.syncState();
  }

  onPageShow(): void {
    this.syncState();
  }

  syncState(): void {
    const store = LocalStoreService.getInstance();
    this.settings = store.getSettings();
    this.blockKeywordsText = this.settings.danmakuBlockKeywords.join(', ');
    this.highlightKeywordsText = this.settings.danmakuHighlightKeywords.join(', ');
    this.webDavUrl = this.settings.webDavUrl;
    this.webDavUser = this.settings.webDavUser;
    this.webDavPass = this.settings.webDavPass;
    this.webDavPath = this.settings.webDavPath || 'purelive_harmony_backup.json';
    this.iptvSourceCount = store.getIptvSources().length;
    LiveRecordService.getInstance().scanLocalRecordings();
    const tasks = LiveRecordService.getInstance().getTasks();
    let totalBytes = 0;
    for (let i = 0; i < tasks.length; i++) {
      totalBytes += tasks[i].bytesWritten;
    }
    this.recordSummary = `${tasks.length} 个录像 · ${formatFileSize(totalBytes)}`;
  }

  private matchesSearch(text: string): boolean {
    const q = this.searchKeyword.trim().toLowerCase();
    if (!q) {
      return true;
    }
    return text.toLowerCase().includes(q);
  }

  private configuredAccountCount(): number {
    const store = LocalStoreService.getInstance();
    let n = 0;
    for (let i = 0; i < LOGIN_PLATFORMS.length; i++) {
      if (store.getSiteCookie(LOGIN_PLATFORMS[i].siteId).trim().length > 0) {
        n++;
      }
    }
    return n;
  }

  private async savePatch(patch: Partial<AppSettings>, hint?: string): Promise<void> {
    const cur = LocalStoreService.getInstance().getSettings();
    const next: AppSettings = {
      themeMode: patch.themeMode ?? cur.themeMode,
      danmakuEnabled: patch.danmakuEnabled ?? cur.danmakuEnabled,
      danmakuFontSize: patch.danmakuFontSize ?? cur.danmakuFontSize,
      danmakuOpacity: patch.danmakuOpacity ?? cur.danmakuOpacity,
      danmakuArea: patch.danmakuArea ?? cur.danmakuArea,
      danmakuSpeed: patch.danmakuSpeed ?? cur.danmakuSpeed,
      danmakuBlockKeywords: patch.danmakuBlockKeywords ?? cur.danmakuBlockKeywords,
      danmakuHighlightKeywords: patch.danmakuHighlightKeywords ?? cur.danmakuHighlightKeywords,
      danmakuDedupEnabled: patch.danmakuDedupEnabled ?? cur.danmakuDedupEnabled,
      danmakuSimilarityEnabled: patch.danmakuSimilarityEnabled ?? cur.danmakuSimilarityEnabled,
      preferHls: patch.preferHls ?? cur.preferHls,
      autoPlay: patch.autoPlay ?? cur.autoPlay,
      autoPipOnBackground: patch.autoPipOnBackground ?? cur.autoPipOnBackground,
      backgroundPlay: patch.backgroundPlay ?? cur.backgroundPlay,
      keepScreenOn: patch.keepScreenOn ?? cur.keepScreenOn,
      liveAlertEnabled: patch.liveAlertEnabled ?? cur.liveAlertEnabled,
      autoRefreshOnStart: patch.autoRefreshOnStart ?? cur.autoRefreshOnStart,
      playerBackend: patch.playerBackend ?? cur.playerBackend,
      bilibiliCookie: cur.bilibiliCookie,
      douyinCookie: cur.douyinCookie,
      siteCookies: cur.siteCookies,
      webDavUrl: patch.webDavUrl ?? cur.webDavUrl,
      webDavUser: patch.webDavUser ?? cur.webDavUser,
      webDavPass: patch.webDavPass ?? cur.webDavPass,
      webDavPath: patch.webDavPath ?? cur.webDavPath,
      webDavProfiles: patch.webDavProfiles ?? cur.webDavProfiles,
      currentWebDavProfileId: patch.currentWebDavProfileId ?? cur.currentWebDavProfileId,
      webDavAutoBackup: patch.webDavAutoBackup ?? cur.webDavAutoBackup,
      followTags: patch.followTags ?? cur.followTags,
      enabledSites: patch.enabledSites ?? cur.enabledSites
    };
    this.settings = next;
    await LocalStoreService.getInstance().saveSettings(next);
    ThemeManager.applySystemBars(next.themeMode, this.systemColorMode);
    if (hint) {
      this.toastText = hint;
    }
  }

  private toggleSiteEnabled(id: SiteId): void {
    const cur = this.settings.enabledSites.slice();
    const exists = cur.includes(id);
    if (exists && cur.length <= 1) {
      return;
    }
    const next = exists ? cur.filter((x: string) => x !== id) : cur.concat([id]);
    void this.savePatch({ enabledSites: next });
  }

  private openPlatformWebLogin(p: LoginPlatformDef): void {
    const params: WebLoginParams = {
      siteId: p.siteId,
      siteName: p.name,
      loginUrl: p.loginUrl,
      cookieUrl: p.cookieUrl
    };
    void router.pushUrl({ url: 'pages/WebLoginPage', params });
  }

  private async runWebDavAction(action: 'test' | 'upload' | 'download'): Promise<void> {
    await this.savePatch({
      webDavUrl: this.webDavUrl.trim(),
      webDavUser: this.webDavUser.trim(),
      webDavPass: this.webDavPass,
      webDavPath: this.webDavPath.trim() || 'purelive_harmony_backup.json'
    });
    const cfg: WebDavConfig = {
      serverUrl: this.webDavUrl.trim(),
      username: this.webDavUser.trim(),
      password: this.webDavPass,
      remotePath: this.webDavPath.trim() || 'purelive_harmony_backup.json'
    };
    try {
      if (action === 'test') {
        this.toastText = await WebDavSyncService.testConnection(cfg);
      } else if (action === 'upload') {
        const json = LocalStoreService.getInstance().exportBackupJson();
        this.toastText = await WebDavSyncService.uploadBackup(cfg, json);
      } else {
        const json = await WebDavSyncService.downloadBackup(cfg);
        const count = await LocalStoreService.getInstance().importBackupJson(json);
        this.toastText = `已从 WebDAV 恢复 ${count} 个关注房间`;
      }
    } catch (err) {
      this.toastText = err instanceof Error ? err.message : String(err);
    }
  }

  private copyBackupToClipboard(): void {
    const json = LocalStoreService.getInstance().exportBackupJson();
    this.backupText = json;
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, json);
      void pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.toastText = '已复制备份 JSON 到剪贴板';
      });
    } catch (_e) {
      this.toastText = '已生成备份 JSON';
    }
  }

  private async importBackup(): Promise<void> {
    if (!this.backupText.trim()) {
      return;
    }
    try {
      const count = await LocalStoreService.getInstance().importBackupJson(this.backupText.trim());
      this.toastText = `成功恢复 ${count} 个关注房间`;
    } catch (_e) {
      this.toastText = 'JSON 格式无效';
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        Row({ space: 10 }) {
          Stack() {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(20)
              .fontColor([this.getTheme().textPrimary])
          }
          .width(38)
          .height(38)
          .borderRadius(19)
          .backgroundColor(this.getTheme().bgElevated)
          .onClick(() => {
            router.back();
          })

          Text('设置')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.getTheme().textPrimary)

          Blank()

          if (this.toastText) {
            Text(this.toastText)
              .fontSize(11.5)
              .fontColor(this.getTheme().brandPrimary)
              .maxLines(1)
              .constraintSize({ maxWidth: 190 })
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.safeAreaTop + 8, bottom: 10 })

        // HarmonyOS Pill Search Bar
        Column() {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(16)
              .fontColor([this.getTheme().textMuted])
            TextInput({ text: this.searchKeyword, placeholder: '搜索设置项' })
              .layoutWeight(1)
              .height(40)
              .fontSize(14)
              .fontColor(this.getTheme().textPrimary)
              .placeholderColor(this.getTheme().textMuted)
              .backgroundColor(Color.Transparent)
              .onChange((v: string) => {
                this.searchKeyword = v;
              })
          }
          .width('100%')
          .height(42)
          .padding({ left: 16, right: 14 })
          .backgroundColor(this.getTheme().bgCard)
          .borderRadius(21)
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 10 })

        // HarmonyOS Grouped Inset Cards
        Scroll() {
          Column({ space: 16 }) {
            // 1. 界面与外观
            if (this.matchesSearch('界面与外观 外观与主题 主题 纯黑 配色 导航与布局 多画面 关注')) {
              Column({ space: 8 }) {
                Text('界面与外观').fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(this.getTheme().textSecondary).padding({ left: 8 }).width('100%')
                Column() {
                  this.settingRow($r('sys.symbol.paintpalette'), '#1C0A59F7', '#0A59F7', '外观与主题', '跟随系统、鸿蒙浅色、纯黑 OLED', '', () => {
                    this.activeSheet = 'appearance';
                  })
                  Divider().color(this.getTheme().borderSubtle).margin({ left: 58, right: 16 })
                  this.settingRow($r('sys.symbol.line_3_horizontal'), '#1F6366F1', '#6366F1', '导航与布局', '首页默认「关注」、悬浮毛玻璃底栏与多画面', '', () => {
                    this.activeSheet = 'navigation';
                  })
                }
                .width('100%')
                .backgroundColor(this.getTheme().bgCard)
                .borderRadius(20)
                .shadow({ radius: 10, color: this.getTheme().pillShadow, offsetX: 0, offsetY: 2 })
              }.width('100%')
            }

            // 2. 播放与互动
            if (this.matchesSearch('播放与互动 播放与解码 小窗 PiP HLS 弹幕与屏蔽 标星 去重 录制设置')) {
              Column({ space: 8 }) {
                Text('播放与互动').fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(this.getTheme().textSecondary).padding({ left: 8 }).width('100%')
                Column() {
                  this.settingRow($r('sys.symbol.play_circle'), '#1F64BB5C', '#4CA645', '播放与小窗', 'HLS 优先、自动画中画 PiP、AVSession 后台播控', '', () => {
                    this.activeSheet = 'playback';
                  })
                  Divider().color(this.getTheme().borderSubtle).margin({ left: 58, right: 16 })
                  this.settingRow($r('sys.symbol.message'), '#1FED6F21', '#ED6F21', '弹幕与屏蔽', '样式预设、屏蔽词/正则、标星高亮与智能去重', '', () => {
                    this.activeSheet = 'danmaku';
                  })
                  Divider().color(this.getTheme().borderSubtle).margin({ left: 58, right: 16 })
                  this.settingRow($r('sys.symbol.record_circle'), '#1FE84026', '#E84026', '录制中心', 'FLV/HLS 本地录制与空间管理', this.recordSummary, () => {
                    AppStorage.setOrCreate('pendingSwitchTab', 3);
                    router.back();
                  })
                }
                .width('100%')
                .backgroundColor(this.getTheme().bgCard)
                .borderRadius(20)
                .shadow({ radius: 10, color: this.getTheme().pillShadow, offsetX: 0, offsetY: 2 })
              }.width('100%')
            }

            // 3. 平台与来源
            if (this.matchesSearch('平台与来源 平台账号 登录 Cookie B站 斗鱼 虎牙 抖音 平台与刷新 开播提醒 IPTV 直播源 EPG')) {
              Column({ space: 8 }) {
                Text('平台与来源').fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(this.getTheme().textSecondary).padding({ left: 8 }).width('100%')
                Column() {
                  this.settingRow(
                    $r('sys.symbol.person'),
                    '#1F7C3AED',
                    '#7C3AED',
                    '平台账号',
                    'B站、斗鱼、虎牙、抖音、快手、Twitch 等登录态',
                    `${this.configuredAccountCount()}/9`,
                    () => {
                      this.activeSheet = 'accounts';
                    }
                  )
                  Divider().color(this.getTheme().borderSubtle).margin({ left: 58, right: 16 })
                  this.settingRow(
                    $r('sys.symbol.square_grid_2x2'),
                    '#1C0A59F7',
                    '#0A59F7',
                    '平台与刷新',
                    '已接入 19 个直播平台 · 自动刷新与开播通知',
                    `${this.settings.enabledSites.length}/19`,
                    () => {
                      this.activeSheet = 'platforms';
                    }
                  )
                  Divider().color(this.getTheme().borderSubtle).margin({ left: 58, right: 16 })
                  this.settingRow($r('sys.symbol.TV_tv'), '#1F0284C7', '#0284C7', 'IPTV 与 EPG', 'M3U / TXT 订阅源与节目单', `${this.iptvSourceCount} 源`, () => {
                    void router.pushUrl({ url: 'pages/IptvPage' });
                  })
                }
                .width('100%')
                .backgroundColor(this.getTheme().bgCard)
                .borderRadius(20)
                .shadow({ radius: 10, color: this.getTheme().pillShadow, offsetX: 0, offsetY: 2 })
              }.width('100%')
            }

            // 4. 云同步与系统
            if (this.matchesSearch('互联 数据与系统 云同步 备份与同步 WebDAV 本地备份 投屏 DLNA 关于与更新')) {
              Column({ space: 8 }) {
                Text('云同步与系统').fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(this.getTheme().textSecondary).padding({ left: 8 }).width('100%')
                Column() {
                  this.settingRow(
                    $r('sys.symbol.cloud_and_arrow_up'),
                    '#1C0A59F7',
                    '#0A59F7',
                    'WebDAV 备份与同步',
                    '查看云端 .json.gz / .txt 历史备份与本地 JSON',
                    LocalStoreService.getInstance().getCurrentWebDavProfile()?.name ?? '',
                    () => {
                      this.backupText = LocalStoreService.getInstance().exportBackupJson();
                      this.activeSheet = 'backup';
                    }
                  )
                  Divider().color(this.getTheme().borderSubtle).margin({ left: 58, right: 16 })
                  this.settingRow($r('sys.symbol.info_circle'), '#1F64748B', '#64748B', '关于纯粹直播', 'HarmonyOS NEXT 原生版与开源许可', 'v6.0', () => {
                    this.activeSheet = 'about';
                  })
                }
                .width('100%')
                .backgroundColor(this.getTheme().bgCard)
                .borderRadius(20)
                .shadow({ radius: 10, color: this.getTheme().pillShadow, offsetX: 0, offsetY: 2 })
              }.width('100%')
            }
          }
          .padding({ left: 16, right: 16, top: 4, bottom: this.safeAreaBottom + 24 })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.getTheme().bgPage)

      if (this.activeSheet !== '') {
        this.detailSheet()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private settingRow(
    icon: Resource,
    iconBg: string,
    iconColor: string,
    title: string,
    subtitle: string,
    badge: string,
    onTap: () => void
  ) {
    Row({ space: 12 }) {
      Stack() {
        SymbolGlyph(icon)
          .fontSize(17)
          .fontColor([iconColor])
      }
      .width(34)
      .height(34)
      .borderRadius(11)
      .backgroundColor(iconBg)

      Column({ space: 2 }) {
        Text(title).fontSize(14.5).fontWeight(FontWeight.Medium).fontColor(this.getTheme().textPrimary)
        Text(subtitle).fontSize(11.5).fontColor(this.getTheme().textMuted).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)

      if (badge.length > 0) {
        Text(badge)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.getTheme().textSecondary)
          .backgroundColor(this.getTheme().bgElevated)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(10)
      }

      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(14)
        .fontColor([this.getTheme().textMuted])
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 13, bottom: 13 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      onTap();
    })
  }

  @Builder
  private detailSheet() {
    Column() {
      Row().width('100%').layoutWeight(1).backgroundColor('#6B000000').onClick(() => {
        this.activeSheet = '';
      })

      Scroll() {
        Column({ space: 14 }) {
          Row().width(40).height(4).borderRadius(2).backgroundColor(this.getTheme().borderSubtle)
          Row() {
            Text(this.sheetTitle()).fontSize(17).fontWeight(FontWeight.Bold).fontColor(this.getTheme().textPrimary)
            Blank()
            Text('完成').fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.getTheme().brandPrimary).onClick(() => {
              this.activeSheet = '';
            })
          }.width('100%')

          if (this.activeSheet === 'appearance') {
            Row({ space: 8 }) {
              this.themeChip('auto', '跟随系统')
              this.themeChip('light', '纸白浅色')
              this.themeChip('dark', '剧场深色')
              this.themeChip('oled', 'OLED纯黑')
            }.width('100%')
          } else if (this.activeSheet === 'navigation') {
            Text('首页默认展示「关注」页，底栏采用悬浮大圆角药丸（关注 / 热门 / 分区 / 录制中心），平板自动切为左侧栏。')
              .fontSize(13)
              .fontColor(this.getTheme().textSecondary)
              .width('100%')
            Button('打开多画面同看')
              .width('100%')
              .height(40)
              .fontSize(14)
              .fontColor('#FFFFFF')
              .backgroundColor(this.getTheme().brandPrimary)
              .borderRadius(20)
              .onClick(() => {
                this.activeSheet = '';
                void router.pushUrl({ url: 'pages/MultiViewPage' });
              })
          } else if (this.activeSheet === 'playback') {
            this.switchRow('优先选择 HLS (.m3u8) 线路', '原生 AVPlayer 稳定性最佳', this.settings.preferHls, (v: boolean) => {
              void this.savePatch({ preferHls: v });
            })
            this.switchRow('进房自动播放', '打开直播间自动拉流', this.settings.autoPlay, (v: boolean) => {
              void this.savePatch({ autoPlay: v });
            })
            this.switchRow('退到后台自动开启画中画小窗', '调用鸿蒙原生 PiPWindow', this.settings.autoPipOnBackground, (v: boolean) => {
              void this.savePatch({ autoPipOnBackground: v });
            })
            this.switchRow('系统播控中心 (AVSession)', '后台播控与锁屏信息', this.settings.backgroundPlay, (v: boolean) => {
              void this.savePatch({ backgroundPlay: v });
            })
            this.switchRow('观看时屏幕常亮', '防止看直播时息屏', this.settings.keepScreenOn, (v: boolean) => {
              void this.savePatch({ keepScreenOn: v });
            })
          } else if (this.activeSheet === 'danmaku') {
            this.switchRow('默认开启视频弹幕', '进入直播间默认展示弹幕', this.settings.danmakuEnabled, (v: boolean) => {
              void this.savePatch({ danmakuEnabled: v });
            })
            this.switchRow('重复刷屏弹幕去重', '4 秒内完全相同弹幕自动折叠', this.settings.danmakuDedupEnabled, (v: boolean) => {
              void this.savePatch({ danmakuDedupEnabled: v });
            })
            this.switchRow('相似弹幕智能折叠', 'Dice 相似度 ≥80% 自动去重', this.settings.danmakuSimilarityEnabled, (v: boolean) => {
              void this.savePatch({ danmakuSimilarityEnabled: v });
            })
            Text('屏蔽关键词 / 正则（英文逗号分隔，正则用 /pattern/）').fontSize(12).fontColor(this.getTheme().textSecondary).width('100%')
            TextInput({ text: this.blockKeywordsText, placeholder: '例如: 广告, 抽奖, /刷屏+/' })
              .height(40).fontSize(13).backgroundColor(this.getTheme().bgInput).borderRadius(10)
              .onChange((v: string) => {
                this.blockKeywordsText = v;
              })
            Text('★ 标星高亮关键词（命中弹幕金色星标置亮）').fontSize(12).fontColor(this.getTheme().textSecondary).width('100%')
            TextInput({ text: this.highlightKeywordsText, placeholder: '例如: 主播, 房管, 节奏' })
              .height(40).fontSize(13).backgroundColor(this.getTheme().bgInput).borderRadius(10)
              .onChange((v: string) => {
                this.highlightKeywordsText = v;
              })
            Button('保存弹幕过滤规则')
              .width('100%')
              .height(40)
              .fontSize(14)
              .fontColor('#FFFFFF')
              .backgroundColor(this.getTheme().brandPrimary)
              .borderRadius(20)
              .onClick(() => {
                const blocks = this.blockKeywordsText.split(',').map((x: string) => x.trim()).filter((x: string) => x.length > 0);
                const highs = this.highlightKeywordsText.split(',').map((x: string) => x.trim()).filter((x: string) => x.length > 0);
                void this.savePatch({ danmakuBlockKeywords: blocks, danmakuHighlightKeywords: highs }, '弹幕过滤规则已保存');
              })
          } else if (this.activeSheet === 'accounts') {
            Text('点击任意平台可使用鸿蒙内置浏览器（ArkWeb）完成官方登录并自动保存 Cookie：')
              .fontSize(12)
              .fontColor(this.getTheme().textSecondary)
              .width('100%')
            ForEach(LOGIN_PLATFORMS, (p: LoginPlatformDef) => {
              Row({ space: 10 }) {
                Column({ space: 2 }) {
                  Text(p.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.getTheme().textPrimary)
                  Text(LocalStoreService.getInstance().getSiteCookie(p.siteId) ? '已登录 (已保存 Cookie)' : '未登录')
                    .fontSize(11)
                    .fontColor(LocalStoreService.getInstance().getSiteCookie(p.siteId) ? '#10B981' : this.getTheme().textMuted)
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)

                if (LocalStoreService.getInstance().getSiteCookie(p.siteId)) {
                  Text('清除')
                    .fontSize(12)
                    .fontColor('#EF4444')
                    .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                    .onClick(() => {
                      void LocalStoreService.getInstance().setSiteCookie(p.siteId, '').then(() => {
                        this.syncState();
                        this.toastText = `已清除 ${p.name} 登录态`;
                      });
                    })
                }

                Button('网页登录')
                  .height(30)
                  .fontSize(12)
                  .fontColor('#FFFFFF')
                  .backgroundColor(this.getTheme().brandPrimary)
                  .borderRadius(15)
                  .onClick(() => {
                    this.openPlatformWebLogin(p);
                  })
              }
              .width('100%')
              .padding(10)
              .backgroundColor(this.getTheme().bgElevated)
              .borderRadius(12)
            }, (p: LoginPlatformDef) => `${p.siteId}_${this.settingsVersion}`)
          } else if (this.activeSheet === 'platforms') {
            this.switchRow('启动时自动刷新关注状态', '打开应用自动检查已关注主播开播状态', this.settings.autoRefreshOnStart, (v: boolean) => {
              void this.savePatch({ autoRefreshOnStart: v });
            })
            this.switchRow('开播系统通知提醒', '主播从未开播转为直播中时推送系统通知', this.settings.liveAlertEnabled, (v: boolean) => {
              void this.savePatch({ liveAlertEnabled: v });
            })
            Text('启用的直播平台（点击切换显示/隐藏）：').fontSize(12).fontColor(this.getTheme().textSecondary).width('100%')
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(SITE_METAS, (meta: SiteMeta) => {
                Text(meta.name)
                  .fontSize(12)
                  .fontColor(this.settings.enabledSites.includes(meta.id) ? '#FFFFFF' : this.getTheme().textSecondary)
                  .backgroundColor(this.settings.enabledSites.includes(meta.id) ? this.getTheme().brandPrimary : this.getTheme().bgElevated)
                  .padding({ left: 11, right: 11, top: 6, bottom: 6 })
                  .borderRadius(14)
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => {
                    this.toggleSiteEnabled(meta.id);
                  })
              }, (meta: SiteMeta) => `${meta.id}_${this.settings.enabledSites.includes(meta.id)}`)
            }.width('100%')
          } else if (this.activeSheet === 'backup') {
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                Column({ space: 2 }) {
                  Text('WebDAV 云同步与备份管理')
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.getTheme().textPrimary)
                  Text(
                    LocalStoreService.getInstance().getCurrentWebDavProfile()
                      ? `当前服务器：${LocalStoreService.getInstance().getCurrentWebDavProfile()!.name} · 查看云端 .json.gz / .txt 备份`
                      : '连接坚果云 / Nextcloud / Alist / CF WebDAV 查看并恢复历史备份'
                  )
                    .fontSize(11)
                    .fontColor(this.getTheme().textSecondary)
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Text('›')
                  .fontSize(20)
                  .fontColor(this.getTheme().brandPrimary)
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.getTheme().brandSoft)
              .borderRadius(14)
              .onClick(() => {
                this.activeSheet = '';
                void router.pushUrl({ url: 'pages/WebDavPage' });
              })

              Button('打开 WebDAV 文件与备份列表')
                .width('100%')
                .height(40)
                .fontSize(14)
                .fontColor('#FFFFFF')
                .backgroundColor(this.getTheme().brandPrimary)
                .borderRadius(20)
                .onClick(() => {
                  this.activeSheet = '';
                  void router.pushUrl({ url: 'pages/WebDavPage' });
                })
            }.width('100%')

            Divider().color(this.getTheme().borderSubtle)
            Text('本地 JSON 备份与恢复（兼容 PureLive v3/v4/v6）').fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.getTheme().textPrimary).width('100%')
            TextArea({ text: this.backupText, placeholder: '粘贴或复制本地 JSON 备份内容' })
              .height(92).fontSize(11).backgroundColor(this.getTheme().bgInput).borderRadius(10)
              .onChange((v: string) => {
                this.backupText = v;
              })
            Row({ space: 10 }) {
              Button('复制备份 JSON')
                .layoutWeight(1).height(36).fontSize(12).fontColor(this.getTheme().textPrimary).backgroundColor(this.getTheme().bgElevated).borderRadius(18)
                .onClick(() => {
                  this.copyBackupToClipboard();
                })
              Button('从 JSON 恢复')
                .layoutWeight(1).height(36).fontSize(12).fontColor('#FFFFFF').backgroundColor(this.getTheme().brandPrimary).borderRadius(18)
                .onClick(() => {
                  void this.importBackup();
                })
            }.width('100%')
          } else if (this.activeSheet === 'about') {
            Column({ space: 6 }) {
              Text('纯粹直播 HarmonyOS NEXT 原生版 (v6.0-hm)').fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.getTheme().textPrimary)
              Text('已复刻核心能力：19 大国内外直播平台解析与全量链接导入、6 平台实时 WebSocket 弹幕与智能过滤、原生 PiP 小窗、多画面同看、纯 ArkTS 直播录制中心、DLNA 投屏、WebDAV 云同步、ArkWeb 9 平台官方登录、IPTV + XMLTV EPG、开播通知、关注分组与定时关闭。')
                .fontSize(12)
                .fontColor(this.getTheme().textSecondary)
              Text('参考开源项目：wzgrx/PureLive (AGPL-3.0)').fontSize(11).fontColor(this.getTheme().textMuted)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 12, bottom: this.safeAreaBottom + 22 })
      }
      .constraintSize({ maxHeight: '78%' })
      .width('100%')
      .backgroundColor(this.getTheme().bgSheet)
      .borderRadius({ topLeft: 28, topRight: 28 })
    }
    .width('100%')
    .height('100%')
  }

  private sheetTitle(): string {
    switch (this.activeSheet) {
      case 'appearance': return '外观与主题';
      case 'navigation': return '导航与布局';
      case 'playback': return '播放与解码';
      case 'danmaku': return '弹幕与屏蔽';
      case 'accounts': return '平台账号 (ArkWeb 登录)';
      case 'platforms': return '平台与刷新';
      case 'backup': return '备份与同步 (WebDAV / 本地)';
      case 'about': return '关于与更新';
      default: return '';
    }
  }

  @Builder
  private themeChip(mode: ThemeMode, label: string) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.settings.themeMode === mode ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.settings.themeMode === mode ? '#FFFFFF' : this.getTheme().textPrimary)
      .backgroundColor(this.settings.themeMode === mode ? this.getTheme().brandPrimary : this.getTheme().bgElevated)
      .padding({ left: 8, right: 8, top: 9, bottom: 9 })
      .borderRadius(12)
      .layoutWeight(1)
      .textAlign(TextAlign.Center)
      .onClick(() => {
        void this.savePatch({ themeMode: mode }, `已切换为${label}`);
      })
  }

  @Builder
  private switchRow(title: string, desc: string, checked: boolean, onChange: (v: boolean) => void) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(title).fontSize(14).fontColor(this.getTheme().textPrimary)
        Text(desc).fontSize(11).fontColor(this.getTheme().textMuted)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: checked })
        .selectedColor(this.getTheme().brandPrimary)
        .onChange((isOn: boolean) => {
          onChange(isOn);
        })
    }.width('100%')
  }
}
