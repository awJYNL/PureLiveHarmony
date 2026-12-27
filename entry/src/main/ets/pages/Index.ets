import router from '@ohos.router';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { PureThemeTokens, ThemeManager } from '../common/Theme';
import { RoomCard } from '../components/RoomCard';
import { ParsedRoomLink, RoomLinkParser } from '../core/links/RoomLinkParser';
import { LiveAlertService } from '../core/notify/LiveAlertService';
import { LiveRecordService, RecordTaskItem } from '../core/record/LiveRecordService';
import { SiteRegistry } from '../core/sites/LiveSite';
import { LocalStoreService } from '../core/store/LocalStoreService';
import {
  FollowRecord,
  formatFileSize,
  getSiteMeta,
  LiveCategory,
  LiveRoomDetail,
  LiveRoomItem,
  LiveRoomRouteParams,
  LiveSubCategory,
  makeRoomKey,
  SITE_METAS,
  SiteId,
  SiteMeta,
  ThemeMode
} from '../model/LiveModels';

interface NavTabItem {
  index: number;
  label: string;
  icon: Resource;
  activeIcon: Resource;
}

const NAV_TABS: NavTabItem[] = [
  { index: 0, label: '关注', icon: $r('sys.symbol.heart'), activeIcon: $r('sys.symbol.heart_fill') },
  { index: 1, label: '热门', icon: $r('sys.symbol.flame'), activeIcon: $r('sys.symbol.flame_fill') },
  { index: 2, label: '分区', icon: $r('sys.symbol.square_grid_2x2'), activeIcon: $r('sys.symbol.square_grid_2x2') },
  { index: 3, label: '录制', icon: $r('sys.symbol.record_circle'), activeIcon: $r('sys.symbol.record_circle') }
];

interface ResolvedImportPreview {
  link: ParsedRoomLink;
  detail: LiveRoomDetail | null;
  error: string;
}

@Entry
@Component
struct Index {
  @StorageProp('safeAreaTop') safeAreaTop: number = 38;
  @StorageProp('safeAreaBottom') safeAreaBottom: number = 16;
  @StorageProp('windowWidthVp') windowWidthVp: number = 390;
  @StorageProp('appThemeMode') appThemeMode: ThemeMode = 'auto';
  @StorageProp('systemColorMode') systemColorMode: number = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  @StorageProp('followVersion') @Watch('onStoreChanged') followVersion: number = 0;
  @StorageProp('settingsVersion') @Watch('onStoreChanged') settingsVersion: number = 0;
  @StorageProp('recordVersion') @Watch('onRecordChanged') recordVersion: number = 0;
  @StorageLink('pendingSwitchTab') @Watch('onPendingTabSwitch') pendingSwitchTab: number = -1;

  // Tab 0 = 关注, 1 = 热门, 2 = 分区, 3 = 录制中心 (1:1 matching PureLive v6 Screenshot 1)
  @State currentTab: number = 0;
  @State showDrawerMenu: boolean = false;

  // Follow Home State
  @State followStatusTab: number = 0; // 0 = 已开播, 1 = 录播, 2 = 未开播
  @State followSiteFilter: string = 'all';
  @State followTagFilter: string = '全部';
  @State followTags: string[] = ['游戏', '娱乐', '赛事', '学习'];
  @State followSortByOnline: boolean = true;
  @State follows: FollowRecord[] = [];
  @State refreshingFollows: boolean = false;
  @State multiSelectMode: boolean = false;
  @State selectedFollowKeys: string[] = [];
  @State showTagDialog: boolean = false;
  @State newTagInput: string = '';

  // Enabled platforms
  @State enabledSites: SiteMeta[] = SITE_METAS;

  // Link Import Modal
  @State showLinkImportSheet: boolean = false;
  @State linkInputText: string = '';
  @State linkResolving: boolean = false;
  @State linkStatusMsg: string = '';
  @State resolvedPreviews: ResolvedImportPreview[] = [];

  // Hot State
  @State hotSite: SiteId = 'bilibili';
  @State hotRooms: LiveRoomItem[] = [];
  @State hotPage: number = 1;
  @State hotHasMore: boolean = true;
  @State hotLoading: boolean = false;
  @State hotError: string = '';

  // Category State
  @State catSite: SiteId = 'bilibili';
  @State categories: LiveCategory[] = [];
  @State selectedParentIdx: number = 0;
  @State selectedSubCat: LiveSubCategory | null = null;
  @State catRooms: LiveRoomItem[] = [];
  @State catPage: number = 1;
  @State catHasMore: boolean = true;
  @State catLoading: boolean = false;

  // Recording Center State
  @State recordTasks: RecordTaskItem[] = [];

  private getTheme(): PureThemeTokens {
    return ThemeManager.resolve(this.appThemeMode, this.systemColorMode);
  }

  aboutToAppear(): void {
    void LocalStoreService.getInstance().ensureInitialized().then(() => {
      this.syncFromStore();
      LiveRecordService.getInstance().scanLocalRecordings();
      this.recordTasks = LiveRecordService.getInstance().getTasks();
      const s = LocalStoreService.getInstance().getSettings();
      if (this.follows.length > 0 && s.autoRefreshOnStart) {
        void this.refreshFollowLiveStatus();
      }
    });
  }

  onPendingTabSwitch(): void {
    if (this.pendingSwitchTab >= 0 && this.pendingSwitchTab <= 3) {
      this.switchTab(this.pendingSwitchTab);
      this.pendingSwitchTab = -1;
    }
  }

  onStoreChanged(): void {
    this.syncFromStore();
  }

  onRecordChanged(): void {
    this.recordTasks = LiveRecordService.getInstance().getTasks();
  }

  onBackPress(): boolean {
    if (this.showLinkImportSheet || this.showDrawerMenu || this.showTagDialog) {
      this.showLinkImportSheet = false;
      this.showDrawerMenu = false;
      this.showTagDialog = false;
      return true;
    }
    if (this.multiSelectMode) {
      this.multiSelectMode = false;
      this.selectedFollowKeys = [];
      return true;
    }
    return false;
  }

  private syncFromStore(): void {
    const store = LocalStoreService.getInstance();
    this.follows = store.getFollows();
    const s = store.getSettings();
    this.followTags = s.followTags;
    const enabledSet = new Set<string>(s.enabledSites);
    const filtered = SITE_METAS.filter((m: SiteMeta) => enabledSet.has(m.id));
    this.enabledSites = filtered.length > 0 ? filtered : SITE_METAS;
  }

  private filteredFollowsBase(): FollowRecord[] {
    return this.follows.filter((x: FollowRecord) => {
      if (this.followSiteFilter !== 'all' && x.siteId !== this.followSiteFilter) {
        return false;
      }
      if (this.followTagFilter === '未分组') {
        return !x.tag || x.tag.length === 0;
      }
      if (this.followTagFilter !== '全部') {
        return x.tag === this.followTagFilter;
      }
      return true;
    });
  }

  private countLiveFollows(): number {
    return this.filteredFollowsBase().filter((x: FollowRecord) => x.liveStatus && !x.isRecord).length;
  }

  private countRecordFollows(): number {
    return this.filteredFollowsBase().filter((x: FollowRecord) => !!x.isRecord).length;
  }

  private countOfflineFollows(): number {
    return this.filteredFollowsBase().filter((x: FollowRecord) => !x.liveStatus && !x.isRecord).length;
  }

  private currentTabFollows(): FollowRecord[] {
    const base = this.filteredFollowsBase().filter((x: FollowRecord) => {
      if (this.followStatusTab === 0) {
        return x.liveStatus && !x.isRecord;
      }
      if (this.followStatusTab === 1) {
        return !!x.isRecord;
      }
      return !x.liveStatus && !x.isRecord;
    });
    const copy = base.slice();
    copy.sort((a: FollowRecord, b: FollowRecord) => {
      if (!!a.pinned !== !!b.pinned) {
        return a.pinned ? -1 : 1;
      }
      if (this.followSortByOnline) {
        return b.online - a.online;
      }
      return b.addedAt - a.addedAt;
    });
    return copy;
  }

  private followToRoomItem(rec: FollowRecord): LiveRoomItem {
    const prefix = rec.pinned ? '📌 ' : '';
    const suffix = rec.tag ? ` [${rec.tag}]` : '';
    return {
      siteId: rec.siteId,
      roomId: rec.roomId,
      title: `${prefix}${rec.title || `房间 ${rec.roomId}`}`,
      userName: `${rec.userName}${suffix}`,
      userAvatar: rec.userAvatar,
      cover: rec.cover,
      online: rec.online,
      areaName: rec.areaName,
      liveStatus: rec.liveStatus
    };
  }

  private cycleSiteFilter(): void {
    const order: string[] = ['all', 'bilibili', 'douyu', 'huya', 'douyin', 'kuaishou', 'cc', 'yy', 'twitch', 'youtube', 'chzzk', 'soop', 'kick'];
    const idx = order.indexOf(this.followSiteFilter);
    this.followSiteFilter = order[(idx + 1) % order.length];
  }

  private siteFilterLabel(): string {
    if (this.followSiteFilter === 'all') {
      return '全部平台';
    }
    return getSiteMeta(this.followSiteFilter as SiteId).shortName;
  }

  private toggleFollowSelection(key: string): void {
    if (this.selectedFollowKeys.includes(key)) {
      this.selectedFollowKeys = this.selectedFollowKeys.filter((k: string) => k !== key);
    } else {
      this.selectedFollowKeys = this.selectedFollowKeys.concat([key]);
    }
  }

  private async deleteSelectedFollows(): Promise<void> {
    if (this.selectedFollowKeys.length === 0) {
      return;
    }
    await LocalStoreService.getInstance().removeFollowsBatch(this.selectedFollowKeys);
    this.selectedFollowKeys = [];
    this.multiSelectMode = false;
  }

  private async assignTagToSelected(tag: string): Promise<void> {
    const store = LocalStoreService.getInstance();
    for (let i = 0; i < this.selectedFollowKeys.length; i++) {
      await store.setFollowMeta(this.selectedFollowKeys[i], tag);
    }
    this.showTagDialog = false;
    this.selectedFollowKeys = [];
    this.multiSelectMode = false;
  }

  private async pinSelectedFollows(): Promise<void> {
    const store = LocalStoreService.getInstance();
    for (let i = 0; i < this.selectedFollowKeys.length; i++) {
      const k = this.selectedFollowKeys[i];
      const existing = this.follows.find((f: FollowRecord) => f.key === k);
      await store.setFollowMeta(k, undefined, undefined, !(existing?.pinned));
    }
    this.selectedFollowKeys = [];
    this.multiSelectMode = false;
  }

  private async addNewFollowTag(): Promise<void> {
    const t = this.newTagInput.trim();
    if (!t) {
      return;
    }
    const store = LocalStoreService.getInstance();
    const s = store.getSettings();
    if (!s.followTags.includes(t)) {
      s.followTags = s.followTags.concat([t]);
      await store.saveSettings(s);
    }
    this.newTagInput = '';
  }

  private async refreshFollowLiveStatus(): Promise<void> {
    if (this.refreshingFollows || this.follows.length === 0) {
      return;
    }
    this.refreshingFollows = true;
    const registry = SiteRegistry.getInstance();
    const store = LocalStoreService.getInstance();
    const alertEnabled = store.getSettings().liveAlertEnabled;
    const copy = this.follows.slice();

    const tasks: Promise<void>[] = [];
    for (let i = 0; i < copy.length; i++) {
      const rec = copy[i];
      const site = registry.getSite(rec.siteId);
      if (!site) {
        continue;
      }
      tasks.push(
        site.getRoomDetail(rec.roomId).then(async (detail: LiveRoomDetail) => {
          const updated: FollowRecord = {
            key: rec.key,
            siteId: rec.siteId,
            roomId: rec.roomId,
            userName: detail.userName || rec.userName,
            userAvatar: detail.userAvatar || rec.userAvatar,
            title: detail.title || rec.title,
            cover: detail.cover || rec.cover,
            areaName: detail.areaName || rec.areaName,
            liveStatus: detail.liveStatus,
            isRecord: detail.isRecord,
            online: detail.online,
            addedAt: rec.addedAt,
            updatedAt: Date.now(),
            tag: rec.tag,
            note: rec.note,
            pinned: rec.pinned
          };
          await store.updateFollowStatus(updated);
          if (alertEnabled && !rec.liveStatus && detail.liveStatus) {
            void LiveAlertService.notifyLiveStarted(updated);
          }
        }).catch(() => {
          // ignore individual room failure
        })
      );
    }
    await Promise.all(tasks);
    this.follows = store.getFollows();
    this.refreshingFollows = false;
  }

  // --- Link Import ---
  private openLinkImportModal(): void {
    this.showDrawerMenu = false;
    this.showLinkImportSheet = true;
    this.linkStatusMsg = '';
    this.resolvedPreviews = [];
  }

  private async readClipboardAndResolve(): Promise<void> {
    try {
      const data = await pasteboard.getSystemPasteboard().getData();
      const text = data.getPrimaryText();
      if (text && text.trim().length > 0) {
        this.linkInputText = text.trim();
        await this.resolveLinksFromInput(false);
      } else {
        this.linkStatusMsg = '剪贴板为空，请先复制直播间链接或分享口令';
      }
    } catch (_e) {
      this.linkStatusMsg = '未能读取剪贴板，请直接粘贴到下方输入框';
    }
  }

  private async resolveLinksFromInput(autoFollow: boolean): Promise<void> {
    const raw = this.linkInputText.trim();
    if (!raw || this.linkResolving) {
      return;
    }
    this.linkResolving = true;
    this.linkStatusMsg = '正在解析链接并获取直播间信息...';
    this.resolvedPreviews = [];

    try {
      const parsedLinks = await RoomLinkParser.parseAllLinks(raw);
      if (parsedLinks.length === 0) {
        this.linkStatusMsg = '未识别到支持的直播间链接（支持 19 大平台直链、短链与分享口令）';
        this.linkResolving = false;
        return;
      }

      const registry = SiteRegistry.getInstance();
      const store = LocalStoreService.getInstance();
      const previews: ResolvedImportPreview[] = [];
      let importedCount = 0;

      for (let i = 0; i < parsedLinks.length; i++) {
        const link = parsedLinks[i];
        const site = registry.getSite(link.siteId);
        if (!site) {
          continue;
        }
        try {
          const detail = await site.getRoomDetail(link.roomId);
          previews.push({ link, detail, error: '' });
          if (autoFollow) {
            await store.addOrUpdateFollow({
              key: makeRoomKey(link.siteId, detail.roomId || link.roomId),
              siteId: link.siteId,
              roomId: detail.roomId || link.roomId,
              userName: detail.userName || `主播 ${link.roomId}`,
              userAvatar: detail.userAvatar,
              title: detail.title,
              cover: detail.cover,
              areaName: detail.areaName,
              liveStatus: detail.liveStatus,
              isRecord: detail.isRecord,
              online: detail.online,
              addedAt: Date.now(),
              updatedAt: Date.now()
            });
            importedCount++;
          }
        } catch (_e) {
          previews.push({ link, detail: null, error: '详情获取受限，可直接加入关注或进房重试' });
          if (autoFollow) {
            await store.addOrUpdateFollow({
              key: makeRoomKey(link.siteId, link.roomId),
              siteId: link.siteId,
              roomId: link.roomId,
              userName: `${getSiteMeta(link.siteId).shortName} ${link.roomId}`,
              userAvatar: '',
              title: `房间 ${link.roomId}`,
              cover: '',
              areaName: getSiteMeta(link.siteId).name,
              liveStatus: false,
              isRecord: false,
              online: 0,
              addedAt: Date.now(),
              updatedAt: Date.now()
            });
            importedCount++;
          }
        }
      }

      this.resolvedPreviews = previews;
      if (autoFollow) {
        this.syncFromStore();
        this.linkStatusMsg = `已成功导入 ${importedCount} 个直播间到「我的关注」`;
        if (this.countLiveFollows() > 0) {
          this.followStatusTab = 0;
        } else if (this.countOfflineFollows() > 0) {
          this.followStatusTab = 2;
        }
      } else {
        this.linkStatusMsg = `已识别 ${previews.length} 个直播间，可点击「关注」或「进入」`;
      }
    } catch (err) {
      this.linkStatusMsg = `解析出错: ${err instanceof Error ? err.message : String(err)}`;
    } finally {
      this.linkResolving = false;
    }
  }

  private async importSinglePreview(item: ResolvedImportPreview): Promise<void> {
    const store = LocalStoreService.getInstance();
    const d = item.detail;
    await store.addOrUpdateFollow({
      key: makeRoomKey(item.link.siteId, d?.roomId || item.link.roomId),
      siteId: item.link.siteId,
      roomId: d?.roomId || item.link.roomId,
      userName: d?.userName || `${getSiteMeta(item.link.siteId).shortName} ${item.link.roomId}`,
      userAvatar: d?.userAvatar || '',
      title: d?.title || `房间 ${item.link.roomId}`,
      cover: d?.cover || '',
      areaName: d?.areaName || getSiteMeta(item.link.siteId).name,
      liveStatus: d?.liveStatus ?? false,
      isRecord: d?.isRecord ?? false,
      online: d?.online ?? 0,
      addedAt: Date.now(),
      updatedAt: Date.now()
    });
    this.syncFromStore();
    this.linkStatusMsg = `已关注 ${d?.userName || item.link.roomId}`;
  }

  private async importAllPreviews(): Promise<void> {
    for (let i = 0; i < this.resolvedPreviews.length; i++) {
      await this.importSinglePreview(this.resolvedPreviews[i]);
    }
    this.showLinkImportSheet = false;
  }

  // --- Hot & Categories ---
  private async loadHotRooms(reset: boolean): Promise<void> {
    if (this.hotLoading) {
      return;
    }
    const targetPage = reset ? 1 : this.hotPage + 1;
    const site = SiteRegistry.getInstance().getSite(this.hotSite);
    if (!site) {
      return;
    }
    this.hotLoading = true;
    this.hotError = '';
    try {
      const res = await site.getRecommendRooms(targetPage);
      if (reset) {
        this.hotRooms = res.items;
      } else {
        const existing = new Set<string>(this.hotRooms.map((x: LiveRoomItem) => x.roomId));
        const merged = this.hotRooms.slice();
        for (let i = 0; i < res.items.length; i++) {
          if (!existing.has(res.items[i].roomId)) {
            merged.push(res.items[i]);
          }
        }
        this.hotRooms = merged;
      }
      this.hotPage = targetPage;
      this.hotHasMore = res.hasMore;
      if (this.hotRooms.length === 0) {
        this.hotError = '当前平台暂未返回热门直播，可切换平台或重试';
      }
    } catch (err) {
      this.hotError = `加载失败: ${err instanceof Error ? err.message : String(err)}`;
    } finally {
      this.hotLoading = false;
    }
  }

  private async loadCategories(): Promise<void> {
    const site = SiteRegistry.getInstance().getSite(this.catSite);
    if (!site) {
      return;
    }
    this.catLoading = true;
    try {
      const cats = await site.getCategories();
      this.categories = cats;
      this.selectedParentIdx = 0;
      if (cats.length > 0 && cats[0].children.length > 0) {
        this.selectedSubCat = cats[0].children[0];
        this.catLoading = false;
        await this.loadCategoryRooms(true);
      } else {
        this.selectedSubCat = null;
        this.catRooms = [];
        this.catLoading = false;
      }
    } catch (_e) {
      this.catLoading = false;
    }
  }

  private async loadCategoryRooms(reset: boolean): Promise<void> {
    if (this.catLoading || !this.selectedSubCat) {
      return;
    }
    const site = SiteRegistry.getInstance().getSite(this.catSite);
    if (!site) {
      return;
    }
    const page = reset ? 1 : this.catPage + 1;
    this.catLoading = true;
    try {
      const res = await site.getCategoryRooms(this.selectedSubCat.parentId, this.selectedSubCat.id, page);
      this.catRooms = reset ? res.items : this.catRooms.concat(res.items);
      this.catPage = page;
      this.catHasMore = res.hasMore;
    } catch (_e) {
      // ignore
    } finally {
      this.catLoading = false;
    }
  }

  private openRoom(room: LiveRoomItem): void {
    const params: LiveRoomRouteParams = {
      siteId: room.siteId,
      roomId: room.roomId,
      title: room.title,
      userName: room.userName,
      cover: room.cover,
      userAvatar: room.userAvatar,
      areaName: room.areaName
    };
    void router.pushUrl({ url: 'pages/LiveRoomPage', params });
  }

  private playLocalRecording(task: RecordTaskItem): void {
    const params: LiveRoomRouteParams = {
      siteId: task.siteId,
      roomId: task.roomId,
      title: task.title,
      userName: task.userName,
      localFilePath: task.filePath
    };
    void router.pushUrl({ url: 'pages/LiveRoomPage', params });
  }

  private gridColumns(): string {
    if (this.windowWidthVp >= 960) {
      return '1fr 1fr 1fr 1fr';
    }
    if (this.windowWidthVp >= 640) {
      return '1fr 1fr 1fr';
    }
    return '1fr 1fr';
  }

  private switchTab(idx: number): void {
    this.currentTab = idx;
    this.showDrawerMenu = false;
    if (idx === 1 && this.hotRooms.length === 0) {
      void this.loadHotRooms(true);
    } else if (idx === 2 && this.categories.length === 0) {
      void this.loadCategories();
    } else if (idx === 3) {
      LiveRecordService.getInstance().scanLocalRecordings();
      this.recordTasks = LiveRecordService.getInstance().getTasks();
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.windowWidthVp >= 720) {
        Row() {
          Column({ space: 12 }) {
            Stack() {
              SymbolGlyph($r('sys.symbol.line_3_horizontal'))
                .fontSize(20)
                .fontColor([this.getTheme().textPrimary])
            }
            .width(40)
            .height(40)
            .borderRadius(20)
            .backgroundColor(this.getTheme().bgElevated)
            .margin({ top: this.safeAreaTop + 10 })
            .onClick(() => {
              this.showDrawerMenu = !this.showDrawerMenu;
            })

            ForEach(NAV_TABS, (tab: NavTabItem) => {
              Column({ space: 4 }) {
                Stack() {
                  SymbolGlyph(this.currentTab === tab.index ? tab.activeIcon : tab.icon)
                    .fontSize(20)
                    .fontColor([this.currentTab === tab.index ? this.getTheme().brandPrimary : this.getTheme().textSecondary])
                }
                .width(48)
                .height(34)
                .backgroundColor(this.currentTab === tab.index ? this.getTheme().brandSoft : Color.Transparent)
                .borderRadius(17)
                Text(tab.label)
                  .fontSize(11)
                  .fontWeight(this.currentTab === tab.index ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.currentTab === tab.index ? this.getTheme().brandPrimary : this.getTheme().textSecondary)
              }
              .padding({ top: 4, bottom: 4 })
              .width('100%')
              .onClick(() => {
                this.switchTab(tab.index);
              })
            }, (tab: NavTabItem) => `${tab.index}_${this.currentTab === tab.index}`)
          }
          .width(80)
          .height('100%')
          .backgroundColor(this.getTheme().bgCard)

          Column() {
            this.activeTabBody()
          }
          .layoutWeight(1)
          .height('100%')
        }
        .width('100%')
        .height('100%')
        .backgroundColor(this.getTheme().bgPage)
      } else {
        Stack({ alignContent: Alignment.Bottom }) {
          Column() {
            this.activeTabBody()
          }
          .width('100%')
          .height('100%')
          .backgroundColor(this.getTheme().bgPage)

          // HarmonyOS NEXT Frosted Glass Floating Pill Bottom Dock
          Row({ space: 4 }) {
            ForEach(NAV_TABS, (tab: NavTabItem) => {
              Column({ space: 3 }) {
                SymbolGlyph(this.currentTab === tab.index ? tab.activeIcon : tab.icon)
                  .fontSize(20)
                  .fontColor([this.currentTab === tab.index ? this.getTheme().brandPrimary : this.getTheme().textSecondary])
                Text(tab.label)
                  .fontSize(10.5)
                  .fontWeight(this.currentTab === tab.index ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.currentTab === tab.index ? this.getTheme().brandPrimary : this.getTheme().textSecondary)
              }
              .layoutWeight(1)
              .height(52)
              .justifyContent(FlexAlign.Center)
              .backgroundColor(this.currentTab === tab.index ? this.getTheme().brandSoft : Color.Transparent)
              .borderRadius(26)
              .onClick(() => {
                this.switchTab(tab.index);
              })
            }, (tab: NavTabItem) => `${tab.index}_${this.currentTab === tab.index}`)
          }
          .width('92%')
          .height(62)
          .padding(5)
          .margin({ bottom: Math.max(14, this.safeAreaBottom + 6) })
          .backgroundColor(this.getTheme().tabBarBg)
          .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
          .borderRadius(31)
          .shadow({
            radius: 22,
            color: this.getTheme().pillShadow,
            offsetX: 0,
            offsetY: 8
          })
        }
        .width('100%')
        .height('100%')
      }

      if (this.showDrawerMenu) {
        this.anchoredPopoverMenu()
      }
      if (this.showLinkImportSheet) {
        this.linkImportModal()
      }
      if (this.showTagDialog) {
        this.tagAssignSheet()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private activeTabBody() {
    if (this.currentTab === 0) {
      this.followHomeView()
    } else if (this.currentTab === 1) {
      this.hotTabView()
    } else if (this.currentTab === 2) {
      this.categoriesTabView()
    } else {
      this.recordCenterTabView()
    }
  }

  // ==================== TAB 0: 关注（鸿蒙简洁大标题主页） ====================
  @Builder
  private followHomeView() {
    Column() {
      // Row 1: HarmonyOS Large Title Bar
      Row({ space: 10 }) {
        Stack() {
          SymbolGlyph($r('sys.symbol.line_3_horizontal'))
            .fontSize(19)
            .fontColor([this.getTheme().textPrimary])
        }
        .width(38)
        .height(38)
        .borderRadius(19)
        .backgroundColor(this.getTheme().bgElevated)
        .onClick(() => {
          this.showDrawerMenu = !this.showDrawerMenu;
        })

        Text('关注')
          .fontSize(25)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.getTheme().textPrimary)

        Blank()

        // Prominent Tonal Link Import Capsule
        Row({ space: 5 }) {
          SymbolGlyph($r('sys.symbol.link'))
            .fontSize(15)
            .fontColor([this.getTheme().brandPrimary])
          Text('导入')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.getTheme().brandPrimary)
        }
        .height(36)
        .padding({ left: 12, right: 14 })
        .backgroundColor(this.getTheme().brandSoft)
        .borderRadius(18)
        .onClick(() => {
          this.openLinkImportModal();
        })

        Stack() {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(18)
            .fontColor([this.getTheme().textPrimary])
        }
        .width(38)
        .height(38)
        .borderRadius(19)
        .backgroundColor(this.getTheme().bgElevated)
        .onClick(() => {
          void router.pushUrl({ url: 'pages/SearchPage' });
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.safeAreaTop + 8, bottom: 10 })

      // Row 2: HarmonyOS Segmented Capsule (wrapped in padded Column so 16vp inset never overflows)
      Column() {
        Row({ space: 3 }) {
          this.followStatusTabItem(0, '已开播', this.countLiveFollows())
          this.followStatusTabItem(1, '录播', this.countRecordFollows())
          this.followStatusTabItem(2, '未开播', this.countOfflineFollows())
        }
        .width('100%')
        .padding(4)
        .backgroundColor(this.getTheme().bgElevated)
        .borderRadius(20)
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 10 })

      // Row 3: Airy Tag & Filter Capsule Strip + Compact Utility Controls
      Row({ space: 8 }) {
        Scroll() {
          Row({ space: 7 }) {
            // Platform filter pill
            Row({ space: 4 }) {
              Text(this.siteFilterLabel())
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.followSiteFilter === 'all' ? this.getTheme().textSecondary : this.getTheme().brandPrimary)
              Text('▾').fontSize(11).fontColor(this.getTheme().textMuted)
            }
            .height(30)
            .padding({ left: 12, right: 12 })
            .backgroundColor(this.followSiteFilter === 'all' ? this.getTheme().bgCard : this.getTheme().brandSoft)
            .borderRadius(15)
            .onClick(() => {
              this.cycleSiteFilter();
            })

            if (this.follows.length > 0) {
              this.followTagChip('全部')
              this.followTagChip('未分组')
              ForEach(this.followTags, (t: string) => {
                this.followTagChip(t)
              }, (t: string) => t)
            }
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .layoutWeight(1)

        // Compact Refresh circle
        Stack() {
          if (this.refreshingFollows) {
            LoadingProgress().width(16).height(16).color(this.getTheme().brandPrimary)
          } else {
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(15)
              .fontColor([this.getTheme().textSecondary])
          }
        }
        .width(30)
        .height(30)
        .borderRadius(15)
        .backgroundColor(this.getTheme().bgCard)
        .onClick(() => {
          void this.refreshFollowLiveStatus();
        })

        Text(this.multiSelectMode ? '完成' : '管理')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.multiSelectMode ? this.getTheme().liveBadgeBg : this.getTheme().textSecondary)
          .height(30)
          .padding({ left: 10, right: 10 })
          .backgroundColor(this.getTheme().bgCard)
          .borderRadius(15)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.multiSelectMode = !this.multiSelectMode;
            this.selectedFollowKeys = [];
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 10 })

      // Multi-select batch operations card
      if (this.multiSelectMode) {
        Column() {
          Row({ space: 8 }) {
            Text(`已选 ${this.selectedFollowKeys.length}`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.getTheme().textPrimary)
            Text(this.followSortByOnline ? '按热度' : '按时间')
              .fontSize(11)
              .fontColor(this.getTheme().brandPrimary)
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .backgroundColor(this.getTheme().brandSoft)
              .borderRadius(12)
              .onClick(() => {
                this.followSortByOnline = !this.followSortByOnline;
              })
            Blank()
            Button('置顶')
              .height(30)
              .fontSize(11)
              .fontColor(this.getTheme().textPrimary)
              .backgroundColor(this.getTheme().bgElevated)
              .borderRadius(15)
              .onClick(() => {
                void this.pinSelectedFollows();
              })
            Button('设分组')
              .height(30)
              .fontSize(11)
              .fontColor(this.getTheme().brandPrimary)
              .backgroundColor(this.getTheme().brandSoft)
              .borderRadius(15)
              .onClick(() => {
                if (this.selectedFollowKeys.length > 0) {
                  this.showTagDialog = true;
                }
              })
            Button('取关')
              .height(30)
              .fontSize(11)
              .fontColor('#FFFFFF')
              .backgroundColor(this.selectedFollowKeys.length > 0 ? this.getTheme().liveBadgeBg : this.getTheme().offlineBadgeBg)
              .borderRadius(15)
              .onClick(() => {
                void this.deleteSelectedFollows();
              })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .backgroundColor(this.getTheme().bgCard)
          .borderRadius(18)
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 10 })
      }

      if (this.follows.length === 0) {
        Column() {
          Column({ space: 14 }) {
            Stack() {
              SymbolGlyph($r('sys.symbol.heart_fill'))
                .fontSize(28)
                .fontColor([this.getTheme().brandPrimary])
            }
            .width(58)
            .height(58)
            .borderRadius(29)
            .backgroundColor(this.getTheme().brandSoft)

            Text('还没有关注的主播')
              .fontSize(17)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.getTheme().textPrimary)
            Text('支持 19 大直播平台链接一键导入，或连接 WebDAV 直接恢复 PureLive 历史备份')
              .fontSize(12.5)
              .fontColor(this.getTheme().textSecondary)
              .textAlign(TextAlign.Center)

            Row({ space: 10 }) {
              Button('粘贴链接导入')
                .height(40)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
                .backgroundColor(this.getTheme().brandPrimary)
                .borderRadius(20)
                .padding({ left: 20, right: 20 })
                .onClick(() => {
                  this.openLinkImportModal();
                })
              Button('WebDAV 恢复')
                .height(40)
                .fontSize(14)
                .fontColor(this.getTheme().brandPrimary)
                .backgroundColor(this.getTheme().brandSoft)
                .borderRadius(20)
                .padding({ left: 18, right: 18 })
                .onClick(() => {
                  void router.pushUrl({ url: 'pages/WebDavPage' });
                })
            }.margin({ top: 4 })
          }
          .width('100%')
          .padding({ left: 24, right: 24, top: 30, bottom: 30 })
          .backgroundColor(this.getTheme().bgCard)
          .borderRadius(24)
          .shadow({ radius: 14, color: this.getTheme().pillShadow, offsetX: 0, offsetY: 4 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding({ left: 16, right: 16, bottom: 96 })
      } else if (this.currentTabFollows().length === 0) {
        Column() {
          Column({ space: 12 }) {
            Text(
              this.followStatusTab === 0
                ? '当前分组没有已开播的主播'
                : (this.followStatusTab === 1 ? '当前没有正在录播的主播' : '当前分组没有未开播的主播')
            )
              .fontSize(14.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.getTheme().textPrimary)
            Text('下拉刷新状态，或粘贴新直播间链接快速添加')
              .fontSize(12)
              .fontColor(this.getTheme().textSecondary)
            Row({ space: 10 }) {
              Button('刷新状态')
                .height(36)
                .fontSize(13)
                .fontColor(this.getTheme().brandPrimary)
                .backgroundColor(this.getTheme().brandSoft)
                .borderRadius(18)
                .padding({ left: 16, right: 16 })
                .onClick(() => {
                  void this.refreshFollowLiveStatus();
                })
              Button('导入链接')
                .height(36)
                .fontSize(13)
                .fontColor('#FFFFFF')
                .backgroundColor(this.getTheme().brandPrimary)
                .borderRadius(18)
                .padding({ left: 16, right: 16 })
                .onClick(() => {
                  this.openLinkImportModal();
                })
            }.margin({ top: 2 })
          }
          .width('100%')
          .padding({ left: 20, right: 20, top: 26, bottom: 26 })
          .backgroundColor(this.getTheme().bgCard)
          .borderRadius(22)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding({ left: 16, right: 16, bottom: 96 })
      } else {
        Refresh({ refreshing: $$this.refreshingFollows }) {
          Grid() {
            ForEach(this.currentTabFollows(), (rec: FollowRecord) => {
              GridItem() {
                RoomCard({
                  item: this.followToRoomItem(rec),
                  theme: this.getTheme(),
                  showSiteBadge: true,
                  selectable: this.multiSelectMode,
                  selected: this.selectedFollowKeys.includes(rec.key),
                  onSelect: (room: LiveRoomItem) => {
                    if (this.multiSelectMode) {
                      this.toggleFollowSelection(rec.key);
                    } else {
                      this.openRoom(room);
                    }
                  }
                })
              }
            }, (rec: FollowRecord) => `${rec.key}_${rec.updatedAt}_${rec.tag ?? ''}_${rec.pinned ? '1' : '0'}_${this.selectedFollowKeys.includes(rec.key)}`)
          }
          .columnsTemplate(this.gridColumns())
          .columnsGap(12)
          .rowsGap(12)
          .padding({ left: 16, right: 16, top: 2, bottom: this.windowWidthVp >= 720 ? 24 : 100 })
          .width('100%')
          .height('100%')
        }
        .onRefreshing(() => {
          void this.refreshFollowLiveStatus();
        })
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private followTagChip(label: string) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.followTagFilter === label ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.followTagFilter === label ? '#FFFFFF' : this.getTheme().textSecondary)
      .backgroundColor(this.followTagFilter === label ? this.getTheme().brandPrimary : this.getTheme().bgCard)
      .height(30)
      .padding({ left: 12, right: 12 })
      .borderRadius(15)
      .textAlign(TextAlign.Center)
      .onClick(() => {
        this.followTagFilter = label;
      })
  }

  @Builder
  private followStatusTabItem(idx: number, label: string, count: number) {
    Row({ space: 4 }) {
      Text(label)
        .fontSize(13)
        .fontWeight(this.followStatusTab === idx ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.followStatusTab === idx ? this.getTheme().textPrimary : this.getTheme().textSecondary)
      Text(`${count}`)
        .fontSize(12)
        .fontWeight(this.followStatusTab === idx ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.followStatusTab === idx ? this.getTheme().brandPrimary : this.getTheme().textMuted)
    }
    .layoutWeight(1)
    .height(34)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.followStatusTab === idx ? this.getTheme().bgCard : Color.Transparent)
    .borderRadius(17)
    .shadow(this.followStatusTab === idx ? {
      radius: 6,
      color: this.getTheme().pillShadow,
      offsetX: 0,
      offsetY: 2
    } : { radius: 0, color: Color.Transparent, offsetX: 0, offsetY: 0 })
    .onClick(() => {
      this.followStatusTab = idx;
    })
  }

  // ==================== 鸿蒙 28vp 底部功能导航半模态 ====================
  @Builder
  private anchoredPopoverMenu() {
    Stack({ alignContent: Alignment.Bottom }) {
      Row().width('100%').height('100%').backgroundColor('#6B000000').onClick(() => {
        this.showDrawerMenu = false;
      })

      Column({ space: 14 }) {
        Row()
          .width(40)
          .height(4)
          .borderRadius(2)
          .backgroundColor(this.getTheme().borderSubtle)

        Row() {
          Text('功能导航')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.getTheme().textPrimary)
          Blank()
          Text('关闭')
            .fontSize(13)
            .fontColor(this.getTheme().textSecondary)
            .onClick(() => {
              this.showDrawerMenu = false;
            })
        }.width('100%')

        Column() {
          this.menuItemRow($r('sys.symbol.link'), '#1C0A59F7', '#0A59F7', '链接解析导入', '粘贴直播间链接直接加入关注', () => {
            this.openLinkImportModal();
          })
          Divider().color(this.getTheme().borderSubtle).margin({ left: 56, right: 16 })
          this.menuItemRow($r('sys.symbol.clock'), '#1F64BB5C', '#4CA645', '观看记录', '回看最近浏览过的直播间', () => {
            this.showDrawerMenu = false;
            void router.pushUrl({ url: 'pages/HistoryPage' });
          })
          Divider().color(this.getTheme().borderSubtle).margin({ left: 56, right: 16 })
          this.menuItemRow($r('sys.symbol.square_grid_2x2'), '#1FED6F21', '#ED6F21', '多画面同看', '同时观看多个直播间', () => {
            this.showDrawerMenu = false;
            void router.pushUrl({ url: 'pages/MultiViewPage' });
          })
          Divider().color(this.getTheme().borderSubtle).margin({ left: 56, right: 16 })
          this.menuItemRow($r('sys.symbol.TV_tv'), '#1F0284C7', '#0284C7', 'IPTV 电视', 'M3U / TXT 频道与 EPG 节目单', () => {
            this.showDrawerMenu = false;
            void router.pushUrl({ url: 'pages/IptvPage' });
          })
          Divider().color(this.getTheme().borderSubtle).margin({ left: 56, right: 16 })
          this.menuItemRow($r('sys.symbol.cloud_and_arrow_up'), '#1C0A59F7', '#0A59F7', 'WebDAV 云同步', '查看并恢复云端 .json.gz / .txt 备份', () => {
            this.showDrawerMenu = false;
            void router.pushUrl({ url: 'pages/WebDavPage' });
          })
          Divider().color(this.getTheme().borderSubtle).margin({ left: 56, right: 16 })
          this.menuItemRow($r('sys.symbol.gearshape'), '#1F64748B', '#64748B', '应用设置', '外观主题、弹幕屏蔽、平台账号与录制', () => {
            this.showDrawerMenu = false;
            void router.pushUrl({ url: 'pages/SettingsPage' });
          })
        }
        .width('100%')
        .backgroundColor(this.getTheme().bgCard)
        .borderRadius(20)
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 12, bottom: this.safeAreaBottom + 22 })
      .backgroundColor(this.getTheme().bgSheet)
      .borderRadius({ topLeft: 28, topRight: 28 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private menuItemRow(
    icon: Resource,
    iconBg: string,
    iconColor: string,
    label: string,
    desc: string,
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
        Text(label).fontSize(14.5).fontWeight(FontWeight.Medium).fontColor(this.getTheme().textPrimary)
        Text(desc).fontSize(11.5).fontColor(this.getTheme().textMuted).maxLines(1)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)

      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(14)
        .fontColor([this.getTheme().textMuted])
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .onClick(() => {
      onTap();
    })
  }

  @Builder
  private tagAssignSheet() {
    Column() {
      Row().width('100%').layoutWeight(1).backgroundColor('#6B000000').onClick(() => {
        this.showTagDialog = false;
      })
      Column({ space: 14 }) {
        Row().width(40).height(4).borderRadius(2).backgroundColor(this.getTheme().borderSubtle)
        Row() {
          Text('设置关注分组').fontSize(17).fontWeight(FontWeight.Bold).fontColor(this.getTheme().textPrimary)
          Blank()
          Text('关闭').fontSize(13).fontColor(this.getTheme().brandPrimary).onClick(() => {
            this.showTagDialog = false;
          })
        }.width('100%')

        Flex({ wrap: FlexWrap.Wrap }) {
          Text('取消分组')
            .fontSize(12.5)
            .fontColor(this.getTheme().textSecondary)
            .backgroundColor(this.getTheme().bgCard)
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .borderRadius(16)
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              void this.assignTagToSelected('');
            })
          ForEach(this.followTags, (t: string) => {
            Text(t)
              .fontSize(12.5)
              .fontColor(this.getTheme().brandPrimary)
              .backgroundColor(this.getTheme().brandSoft)
              .padding({ left: 14, right: 14, top: 8, bottom: 8 })
              .borderRadius(16)
              .margin({ right: 8, bottom: 8 })
              .onClick(() => {
                void this.assignTagToSelected(t);
              })
          }, (t: string) => t)
        }.width('100%')

        Row({ space: 8 }) {
          TextInput({ text: this.newTagInput, placeholder: '新建分组名称...' })
            .layoutWeight(1)
            .height(42)
            .fontSize(13)
            .backgroundColor(this.getTheme().bgCard)
            .borderRadius(16)
            .onChange((v: string) => {
              this.newTagInput = v;
            })
          Button('新建')
            .height(40)
            .fontSize(13)
            .fontColor('#FFFFFF')
            .backgroundColor(this.getTheme().brandPrimary)
            .borderRadius(20)
            .onClick(() => {
              void this.addNewFollowTag();
            })
        }.width('100%')
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 12, bottom: this.safeAreaBottom + 20 })
      .backgroundColor(this.getTheme().bgSheet)
      .borderRadius({ topLeft: 28, topRight: 28 })
    }
    .width('100%')
    .height('100%')
  }

  // ==================== 链接解析 / 复制链接导入半模态 ====================
  @Builder
  private linkImportModal() {
    Column() {
      Row().width('100%').layoutWeight(1).backgroundColor('#6B000000').onClick(() => {
        this.showLinkImportSheet = false;
      })
      Column({ space: 12 }) {
        Row().width(40).height(4).borderRadius(2).backgroundColor(this.getTheme().borderSubtle)
        Row() {
          Column({ space: 3 }) {
            Text('粘贴直播间链接导入')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.getTheme().textPrimary)
            Text('自动识别 19 平台直链、短链及分享口令，支持一次粘贴多条')
              .fontSize(11.5)
              .fontColor(this.getTheme().textSecondary)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Text('关闭')
            .fontSize(13)
            .fontColor(this.getTheme().textSecondary)
            .onClick(() => {
              this.showLinkImportSheet = false;
            })
        }.width('100%')

        Row({ space: 10 }) {
          PasteButton({
            icon: PasteIconStyle.LINES,
            text: PasteDescription.PASTE,
            buttonType: ButtonType.Capsule
          })
            .height(38)
            .fontColor('#FFFFFF')
            .iconColor('#FFFFFF')
            .backgroundColor(this.getTheme().brandPrimary)
            .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
              if (result === PasteButtonOnClickResult.SUCCESS) {
                void this.readClipboardAndResolve();
              } else {
                this.linkStatusMsg = '剪贴板授权未通过，请直接在下方粘贴';
              }
            })
          Text('一键读取剪贴板并自动识别')
            .fontSize(12)
            .fontColor(this.getTheme().textSecondary)
            .layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Center)

        TextArea({
          text: this.linkInputText,
          placeholder: '粘贴任意直播间链接或分享文本，如：\nhttps://live.bilibili.com/6\nhttps://v.douyin.com/xxxx/'
        })
          .height(94)
          .fontSize(12.5)
          .fontColor(this.getTheme().textPrimary)
          .placeholderColor(this.getTheme().textMuted)
          .backgroundColor(this.getTheme().bgCard)
          .borderRadius(16)
          .onChange((v: string) => {
            this.linkInputText = v;
          })

        Row({ space: 10 }) {
          Button(this.linkResolving ? '正在解析...' : '解析并预览')
            .layoutWeight(1)
            .height(42)
            .fontSize(13.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.getTheme().brandPrimary)
            .backgroundColor(this.getTheme().brandSoft)
            .borderRadius(21)
            .onClick(() => {
              void this.resolveLinksFromInput(false);
            })
          Button(this.linkResolving ? '正在导入...' : '一键导入到关注')
            .layoutWeight(1)
            .height(42)
            .fontSize(13.5)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .backgroundColor(this.getTheme().brandPrimary)
            .borderRadius(21)
            .onClick(() => {
              void this.resolveLinksFromInput(true);
            })
        }.width('100%')

        if (this.linkStatusMsg) {
          Text(this.linkStatusMsg).fontSize(12).fontColor(this.getTheme().brandPrimary).width('100%')
        }

        if (this.resolvedPreviews.length > 0) {
          Scroll() {
            Column({ space: 8 }) {
              ForEach(this.resolvedPreviews, (item: ResolvedImportPreview) => {
                Row({ space: 10 }) {
                  Column() {
                    Text(getSiteMeta(item.link.siteId).shortName)
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#FFFFFF')
                  }
                  .width(36)
                  .height(36)
                  .borderRadius(18)
                  .justifyContent(FlexAlign.Center)
                  .backgroundColor(getSiteMeta(item.link.siteId).brandColor)

                  Column({ space: 2 }) {
                    Text(item.detail?.title || `房间 ${item.link.roomId}`)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.getTheme().textPrimary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(
                      item.detail
                        ? `${item.detail.userName} · ${item.detail.liveStatus ? '已开播' : '未开播'}`
                        : item.error
                    )
                      .fontSize(11)
                      .fontColor(this.getTheme().textSecondary)
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)

                  Text('关注')
                    .fontSize(11.5)
                    .fontColor(this.getTheme().brandPrimary)
                    .backgroundColor(this.getTheme().brandSoft)
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .borderRadius(14)
                    .onClick(() => {
                      void this.importSinglePreview(item);
                    })

                  Text('进入')
                    .fontSize(11.5)
                    .fontColor('#FFFFFF')
                    .backgroundColor(this.getTheme().brandPrimary)
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .borderRadius(14)
                    .onClick(() => {
                      this.showLinkImportSheet = false;
                      this.openRoom({
                        siteId: item.link.siteId,
                        roomId: item.detail?.roomId || item.link.roomId,
                        title: item.detail?.title || `房间 ${item.link.roomId}`,
                        userName: item.detail?.userName || '',
                        userAvatar: item.detail?.userAvatar || '',
                        cover: item.detail?.cover || '',
                        online: item.detail?.online ?? 0,
                        areaName: item.detail?.areaName || '',
                        liveStatus: item.detail?.liveStatus ?? true
                      });
                    })
                }
                .width('100%')
                .padding(12)
                .backgroundColor(this.getTheme().bgCard)
                .borderRadius(16)
              }, (item: ResolvedImportPreview) => `${item.link.siteId}_${item.link.roomId}`)

              if (this.resolvedPreviews.length > 1) {
                Button(`全部加入关注 (${this.resolvedPreviews.length})`)
                  .width('100%')
                  .height(40)
                  .fontSize(13.5)
                  .fontColor('#FFFFFF')
                  .backgroundColor(this.getTheme().brandPrimary)
                  .borderRadius(20)
                  .onClick(() => {
                    void this.importAllPreviews();
                  })
              }
            }.width('100%')
          }.constraintSize({ maxHeight: 210 })
        }
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 12, bottom: this.safeAreaBottom + 22 })
      .backgroundColor(this.getTheme().bgSheet)
      .borderRadius({ topLeft: 28, topRight: 28 })
    }
    .width('100%')
    .height('100%')
  }

  // ==================== TAB 1: 热门 ====================
  @Builder
  private hotTabView() {
    Column() {
      Row({ space: 10 }) {
        Stack() {
          SymbolGlyph($r('sys.symbol.line_3_horizontal'))
            .fontSize(19)
            .fontColor([this.getTheme().textPrimary])
        }
        .width(38)
        .height(38)
        .borderRadius(19)
        .backgroundColor(this.getTheme().bgElevated)
        .onClick(() => {
          this.showDrawerMenu = !this.showDrawerMenu;
        })

        Text('热门').fontSize(25).fontWeight(FontWeight.Bold).fontColor(this.getTheme().textPrimary)
        Blank()

        Row({ space: 5 }) {
          SymbolGlyph($r('sys.symbol.cloud_and_arrow_up'))
            .fontSize(15)
            .fontColor([this.getTheme().textPrimary])
          Text('云同步').fontSize(12.5).fontWeight(FontWeight.Medium).fontColor(this.getTheme().textPrimary)
        }
        .height(36)
        .padding({ left: 12, right: 13 })
        .backgroundColor(this.getTheme().bgCard)
        .borderRadius(18)
        .onClick(() => {
          void router.pushUrl({ url: 'pages/WebDavPage' });
        })

        Stack() {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(18)
            .fontColor([this.getTheme().textPrimary])
        }
        .width(38)
        .height(38)
        .borderRadius(19)
        .backgroundColor(this.getTheme().bgElevated)
        .onClick(() => {
          void router.pushUrl({ url: 'pages/SearchPage' });
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.safeAreaTop + 8, bottom: 10 })

      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.enabledSites, (meta: SiteMeta) => {
            Text(meta.name)
              .fontSize(13)
              .fontWeight(this.hotSite === meta.id ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.hotSite === meta.id ? '#FFFFFF' : this.getTheme().textSecondary)
              .backgroundColor(this.hotSite === meta.id ? this.getTheme().brandPrimary : this.getTheme().bgCard)
              .padding({ left: 14, right: 14, top: 7, bottom: 7 })
              .borderRadius(17)
              .onClick(() => {
                if (this.hotSite !== meta.id) {
                  this.hotSite = meta.id;
                  this.hotRooms = [];
                  void this.loadHotRooms(true);
                }
              })
          }, (meta: SiteMeta) => meta.id)
        }
        .padding({ left: 16, right: 16, bottom: 12 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')

      if (this.hotLoading && this.hotRooms.length === 0) {
        Column({ space: 10 }) {
          LoadingProgress().width(36).height(36).color(this.getTheme().brandPrimary)
          Text(`正在加载${getSiteMeta(this.hotSite).name}热门直播...`).fontSize(13).fontColor(this.getTheme().textSecondary)
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else if (this.hotError && this.hotRooms.length === 0) {
        Column({ space: 12 }) {
          Text(this.hotError).fontSize(13).fontColor(this.getTheme().textSecondary).textAlign(TextAlign.Center)
          Button('重新加载')
            .height(38)
            .fontSize(13)
            .fontColor('#FFFFFF')
            .backgroundColor(this.getTheme().brandPrimary)
            .borderRadius(19)
            .padding({ left: 20, right: 20 })
            .onClick(() => {
              void this.loadHotRooms(true);
            })
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(24)
      } else {
        Refresh({ refreshing: $$this.hotLoading }) {
          Grid() {
            ForEach(this.hotRooms, (item: LiveRoomItem) => {
              GridItem() {
                RoomCard({
                  item: item,
                  theme: this.getTheme(),
                  showSiteBadge: true,
                  onSelect: (room: LiveRoomItem) => {
                    this.openRoom(room);
                  }
                })
              }
            }, (item: LiveRoomItem) => `${item.siteId}_${item.roomId}`)

            if (this.hotHasMore) {
              GridItem() {
                Row() {
                  Button(this.hotLoading ? '加载中...' : '加载更多')
                    .height(36)
                    .fontSize(12.5)
                    .fontColor(this.getTheme().textSecondary)
                    .backgroundColor(this.getTheme().bgCard)
                    .borderRadius(18)
                    .padding({ left: 20, right: 20 })
                    .onClick(() => {
                      void this.loadHotRooms(false);
                    })
                }.width('100%').justifyContent(FlexAlign.Center).padding({ top: 6, bottom: 10 })
              }.columnStart(0).columnEnd(1)
            }
          }
          .columnsTemplate(this.gridColumns())
          .columnsGap(12)
          .rowsGap(12)
          .padding({ left: 16, right: 16, top: 2, bottom: this.windowWidthVp >= 720 ? 24 : 100 })
          .width('100%')
          .height('100%')
        }
        .onRefreshing(() => {
          void this.loadHotRooms(true);
        })
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
  }

  // ==================== TAB 2: 分区 ====================
  @Builder
  private categoriesTabView() {
    Column() {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          Stack() {
            SymbolGlyph($r('sys.symbol.line_3_horizontal'))
              .fontSize(19)
              .fontColor([this.getTheme().textPrimary])
          }
          .width(38)
          .height(38)
          .borderRadius(19)
          .backgroundColor(this.getTheme().bgElevated)
          .onClick(() => {
            this.showDrawerMenu = !this.showDrawerMenu;
          })
          Text('分区').fontSize(25).fontWeight(FontWeight.Bold).fontColor(this.getTheme().textPrimary)
          Blank()
          Stack() {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(18)
              .fontColor([this.getTheme().textPrimary])
          }
          .width(38)
          .height(38)
          .borderRadius(19)
          .backgroundColor(this.getTheme().bgElevated)
          .onClick(() => {
            void router.pushUrl({ url: 'pages/SearchPage' });
          })
        }.width('100%')

        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.enabledSites, (meta: SiteMeta) => {
              Text(meta.shortName)
                .fontSize(12.5)
                .fontWeight(this.catSite === meta.id ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.catSite === meta.id ? '#FFFFFF' : this.getTheme().textSecondary)
                .backgroundColor(this.catSite === meta.id ? this.getTheme().brandPrimary : this.getTheme().bgCard)
                .padding({ left: 14, right: 14, top: 6, bottom: 6 })
                .borderRadius(16)
                .onClick(() => {
                  if (this.catSite !== meta.id) {
                    this.catSite = meta.id;
                    this.categories = [];
                    this.catRooms = [];
                    void this.loadCategories();
                  }
                })
            }, (meta: SiteMeta) => meta.id)
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')

        if (this.categories.length > 0) {
          Scroll() {
            Row({ space: 12 }) {
              ForEach(this.categories, (cat: LiveCategory, idx: number) => {
                Text(cat.name)
                  .fontSize(13.5)
                  .fontWeight(this.selectedParentIdx === idx ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(this.selectedParentIdx === idx ? this.getTheme().brandPrimary : this.getTheme().textSecondary)
                  .padding({ left: 4, right: 4, top: 3, bottom: 3 })
                  .onClick(() => {
                    this.selectedParentIdx = idx;
                    if (cat.children.length > 0) {
                      this.selectedSubCat = cat.children[0];
                      void this.loadCategoryRooms(true);
                    }
                  })
              }, (cat: LiveCategory) => cat.id)
            }
          }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
        }

        if (this.categories.length > this.selectedParentIdx) {
          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.categories[this.selectedParentIdx].children.slice(0, 30), (sub: LiveSubCategory) => {
                Text(sub.name)
                  .fontSize(12)
                  .fontColor(this.selectedSubCat?.id === sub.id ? '#FFFFFF' : this.getTheme().textPrimary)
                  .backgroundColor(this.selectedSubCat?.id === sub.id ? this.getTheme().brandPrimary : this.getTheme().bgCard)
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  .borderRadius(15)
                  .onClick(() => {
                    this.selectedSubCat = sub;
                    void this.loadCategoryRooms(true);
                  })
              }, (sub: LiveSubCategory) => `${sub.parentId}_${sub.id}`)
            }
          }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
        }
      }.width('100%').padding({ left: 16, right: 16, top: this.safeAreaTop + 8, bottom: 10 })

      if (this.catLoading && this.catRooms.length === 0) {
        Column() {
          LoadingProgress().width(36).height(36).color(this.getTheme().brandPrimary)
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Grid() {
          ForEach(this.catRooms, (item: LiveRoomItem) => {
            GridItem() {
              RoomCard({
                item: item,
                theme: this.getTheme(),
                showSiteBadge: true,
                onSelect: (room: LiveRoomItem) => {
                  this.openRoom(room);
                }
              })
            }
          }, (item: LiveRoomItem) => `${item.siteId}_${item.roomId}`)
        }
        .columnsTemplate(this.gridColumns())
        .columnsGap(12)
        .rowsGap(12)
        .padding({ left: 16, right: 16, top: 4, bottom: this.windowWidthVp >= 720 ? 24 : 100 })
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
  }

  // ==================== TAB 3: 录制中心 ====================
  @Builder
  private recordCenterTabView() {
    Column() {
      Row({ space: 10 }) {
        Stack() {
          SymbolGlyph($r('sys.symbol.line_3_horizontal'))
            .fontSize(19)
            .fontColor([this.getTheme().textPrimary])
        }
        .width(38)
        .height(38)
        .borderRadius(19)
        .backgroundColor(this.getTheme().bgElevated)
        .onClick(() => {
          this.showDrawerMenu = !this.showDrawerMenu;
        })

        Text('录制').fontSize(25).fontWeight(FontWeight.Bold).fontColor(this.getTheme().textPrimary)
        Blank()
        Stack() {
          SymbolGlyph($r('sys.symbol.arrow_clockwise'))
            .fontSize(17)
            .fontColor([this.getTheme().textPrimary])
        }
        .width(38)
        .height(38)
        .borderRadius(19)
        .backgroundColor(this.getTheme().bgElevated)
        .onClick(() => {
          LiveRecordService.getInstance().scanLocalRecordings();
          this.recordTasks = LiveRecordService.getInstance().getTasks();
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.safeAreaTop + 8, bottom: 12 })

      if (this.recordTasks.length === 0) {
        Column() {
          Column({ space: 12 }) {
            Stack() {
              SymbolGlyph($r('sys.symbol.record_circle'))
                .fontSize(28)
                .fontColor([this.getTheme().brandPrimary])
            }
            .width(56)
            .height(56)
            .borderRadius(28)
            .backgroundColor(this.getTheme().brandSoft)

            Text('暂无录制任务与本地录像')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.getTheme().textPrimary)
            Text('进入任意直播间点击「录制」即可将直播流保存为本地 .ts / .flv 文件，并在此直接回放')
              .fontSize(12.5)
              .fontColor(this.getTheme().textSecondary)
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .padding({ left: 24, right: 24, top: 30, bottom: 30 })
          .backgroundColor(this.getTheme().bgCard)
          .borderRadius(24)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding({ left: 16, right: 16, bottom: 96 })
      } else {
        List({ space: 12 }) {
          ForEach(this.recordTasks, (task: RecordTaskItem) => {
            ListItem() {
              Column({ space: 10 }) {
                Row({ space: 8 }) {
                  Text(task.status === 'recording' ? '录制中' : (task.status === 'error' ? '异常' : '已完成'))
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#FFFFFF')
                    .backgroundColor(
                      task.status === 'recording'
                        ? this.getTheme().liveBadgeBg
                        : (task.status === 'error' ? this.getTheme().warning : this.getTheme().success)
                    )
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(10)
                  Text(task.title)
                    .fontSize(14.5)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.getTheme().textPrimary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }.width('100%')

                Row() {
                  Text(`${task.userName} · ${task.format.toUpperCase()} · ${formatFileSize(task.bytesWritten)}`)
                    .fontSize(12)
                    .fontColor(this.getTheme().textSecondary)
                  Blank()
                  if (task.errorMessage) {
                    Text(task.errorMessage).fontSize(11).fontColor(this.getTheme().liveBadgeBg)
                  }
                }.width('100%')

                Row({ space: 10 }) {
                  if (task.status === 'recording') {
                    Button('停止录制')
                      .height(34)
                      .fontSize(12.5)
                      .fontColor('#FFFFFF')
                      .backgroundColor(this.getTheme().liveBadgeBg)
                      .borderRadius(17)
                      .onClick(() => {
                        LiveRecordService.getInstance().stopRecording(task.id);
                      })
                  } else {
                    Button('本地回放')
                      .height(34)
                      .fontSize(12.5)
                      .fontColor('#FFFFFF')
                      .backgroundColor(this.getTheme().brandPrimary)
                      .borderRadius(17)
                      .onClick(() => {
                        this.playLocalRecording(task);
                      })
                  }
                  Button('删除文件')
                    .height(34)
                    .fontSize(12.5)
                    .fontColor(this.getTheme().liveBadgeBg)
                    .backgroundColor(this.getTheme().bgElevated)
                    .borderRadius(17)
                    .onClick(() => {
                      LiveRecordService.getInstance().deleteRecording(task.id);
                    })
                }.width('100%')
              }
              .width('100%')
              .padding(16)
              .backgroundColor(this.getTheme().bgCard)
              .borderRadius(20)
              .shadow({ radius: 10, color: this.getTheme().pillShadow, offsetX: 0, offsetY: 3 })
            }
          }, (task: RecordTaskItem) => `${task.id}_${task.status}_${task.bytesWritten}`)
        }
        .padding({ left: 16, right: 16, bottom: this.windowWidthVp >= 720 ? 24 : 100 })
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
  }
}
