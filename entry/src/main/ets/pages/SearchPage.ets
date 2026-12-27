import router from '@ohos.router';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { PureThemeTokens, ThemeManager } from '../common/Theme';
import { RoomCard } from '../components/RoomCard';
import { SiteRegistry } from '../core/sites/LiveSite';
import { LocalStoreService } from '../core/store/LocalStoreService';
import {
  LiveRoomItem,
  LiveRoomRouteParams,
  SITE_METAS,
  SiteId,
  SiteMeta,
  ThemeMode
} from '../model/LiveModels';

@Entry
@Component
struct SearchPage {
  @StorageProp('safeAreaTop') safeAreaTop: number = 38;
  @StorageProp('safeAreaBottom') safeAreaBottom: number = 16;
  @StorageProp('windowWidthVp') windowWidthVp: number = 390;
  @StorageProp('appThemeMode') appThemeMode: ThemeMode = 'auto';
  @StorageProp('systemColorMode') systemColorMode: number = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;

  @State keyword: string = '';
  @State selectedSite: string = 'all';
  @State results: LiveRoomItem[] = [];
  @State loading: boolean = false;
  @State errorMsg: string = '';
  @State hasSearched: boolean = false;
  @State historyKeywords: string[] = [];

  private getTheme(): PureThemeTokens {
    return ThemeManager.resolve(this.appThemeMode, this.systemColorMode);
  }

  aboutToAppear(): void {
    this.historyKeywords = LocalStoreService.getInstance().getSearchHistory();
  }

  private async runSearch(kw?: string): Promise<void> {
    const q = (kw ?? this.keyword).trim();
    if (!q) {
      return;
    }
    this.keyword = q;
    this.loading = true;
    this.errorMsg = '';
    this.hasSearched = true;
    await LocalStoreService.getInstance().addSearchKeyword(q);
    this.historyKeywords = LocalStoreService.getInstance().getSearchHistory();

    const registry = SiteRegistry.getInstance();
    const targets: SiteId[] = this.selectedSite === 'all'
      ? ['bilibili', 'douyu', 'huya', 'douyin', 'kuaishou', 'cc', 'yy', 'twitch', 'chzzk', 'soop', 'kick']
      : [this.selectedSite as SiteId];

    const collected: LiveRoomItem[] = [];
    const promises: Promise<void>[] = [];

    for (let i = 0; i < targets.length; i++) {
      const siteId = targets[i];
      const site = registry.getSite(siteId);
      if (!site) {
        continue;
      }
      promises.push(
        site.searchRooms(q, 1).then((res) => {
          for (let j = 0; j < res.items.length; j++) {
            collected.push(res.items[j]);
          }
        }).catch(() => {
          // isolate single-platform search failures
        })
      );
    }

    await Promise.all(promises);
    collected.sort((a: LiveRoomItem, b: LiveRoomItem) => {
      if (a.liveStatus !== b.liveStatus) {
        return a.liveStatus ? -1 : 1;
      }
      return b.online - a.online;
    });
    this.results = collected;
    if (collected.length === 0) {
      this.errorMsg = '未找到匹配的直播间，可尝试输入精确房间号直达。';
    }
    this.loading = false;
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

  private openDirectRoom(siteId: SiteId): void {
    const q = this.keyword.trim();
    if (!q) {
      return;
    }
    const params: LiveRoomRouteParams = {
      siteId,
      roomId: q,
      title: `房间 ${q}`
    };
    void router.pushUrl({ url: 'pages/LiveRoomPage', params });
  }

  build() {
    Column() {
      // HarmonyOS Search Header
      Row({ space: 10 }) {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(20)
            .fontColor([this.getTheme().textPrimary])
        }
        .width(38)
        .height(38)
        .backgroundColor(this.getTheme().bgElevated)
        .borderRadius(19)
        .onClick(() => {
          router.back();
        })

        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(15)
            .fontColor([this.getTheme().textMuted])
          TextInput({ text: this.keyword, placeholder: '搜索主播、标题或输入房间号...' })
            .layoutWeight(1)
            .height(40)
            .fontSize(14)
            .fontColor(this.getTheme().textPrimary)
            .placeholderColor(this.getTheme().textMuted)
            .backgroundColor(Color.Transparent)
            .enterKeyType(EnterKeyType.Search)
            .onChange((val: string) => {
              this.keyword = val;
            })
            .onSubmit(() => {
              void this.runSearch();
            })
        }
        .layoutWeight(1)
        .height(40)
        .padding({ left: 14, right: 10 })
        .backgroundColor(this.getTheme().bgCard)
        .borderRadius(20)

        Button('搜索')
          .height(38)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.getTheme().brandOnSolid)
          .backgroundColor(this.getTheme().brandPrimary)
          .borderRadius(19)
          .padding({ left: 15, right: 15 })
          .onClick(() => {
            void this.runSearch();
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: this.safeAreaTop + 8, bottom: 10 })
      .backgroundColor(this.getTheme().bgCard)

      // Site Filter Chips
      Scroll() {
        Row({ space: 8 }) {
          this.siteFilterChip('all', '全部平台')
          ForEach(SITE_METAS, (meta: SiteMeta) => {
            this.siteFilterChip(meta.id, meta.name)
          }, (meta: SiteMeta) => meta.id)
        }
        .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')

      // Direct room ID jump bar when keyword looks like a room ID
      if (this.keyword.trim().length >= 2 && /^[a-zA-Z0-9_.-]{2,32}$/.test(this.keyword.trim())) {
        Scroll() {
          Row({ space: 8 }) {
            Text('直达房间:')
              .fontSize(12)
              .fontColor(this.getTheme().textSecondary)
            ForEach(SITE_METAS, (meta: SiteMeta) => {
              Text(meta.shortName)
                .fontSize(11)
                .fontColor('#FFFFFF')
                .backgroundColor(meta.brandColor)
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(12)
                .onClick(() => {
                  this.openDirectRoom(meta.id);
                })
            }, (meta: SiteMeta) => meta.id)
          }
          .padding({ left: 14, right: 14, bottom: 8 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }

      if (this.loading) {
        Column({ space: 10 }) {
          LoadingProgress().width(36).height(36).color(this.getTheme().brandPrimary)
          Text('正在跨平台检索...').fontSize(13).fontColor(this.getTheme().textSecondary)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (!this.hasSearched) {
        Column({ space: 12 }) {
          if (this.historyKeywords.length > 0) {
            Row() {
              Text('最近搜索')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.getTheme().textPrimary)
              Blank()
              Text('清空')
                .fontSize(12)
                .fontColor(this.getTheme().textMuted)
                .onClick(() => {
                  void LocalStoreService.getInstance().clearSearchHistory().then(() => {
                    this.historyKeywords = [];
                  });
                })
            }
            .width('100%')

            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.historyKeywords, (kw: string) => {
                Text(kw)
                  .fontSize(12)
                  .fontColor(this.getTheme().textPrimary)
                  .backgroundColor(this.getTheme().bgCard)
                  .border({ width: 0.6, color: this.getTheme().borderSubtle })
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  .borderRadius(14)
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => {
                    void this.runSearch(kw);
                  })
              }, (kw: string) => kw)
            }
            .width('100%')
          } else {
            Text('输入主播名、游戏关键词或直接输入房间号')
              .fontSize(13)
              .fontColor(this.getTheme().textMuted)
              .margin({ top: 48 })
          }
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 12 })
      } else if (this.results.length === 0) {
        Column({ space: 8 }) {
          Text(this.errorMsg || '暂无搜索结果')
            .fontSize(14)
            .fontColor(this.getTheme().textSecondary)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding(24)
      } else {
        Grid() {
          ForEach(this.results, (item: LiveRoomItem) => {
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
        .columnsTemplate(this.windowWidthVp >= 720 ? '1fr 1fr 1fr 1fr' : '1fr 1fr')
        .columnsGap(10)
        .rowsGap(10)
        .padding({ left: 12, right: 12, top: 4, bottom: this.safeAreaBottom + 16 })
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.getTheme().bgPage)
  }

  @Builder
  private siteFilterChip(id: string, label: string) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.selectedSite === id ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.selectedSite === id ? this.getTheme().brandOnSolid : this.getTheme().textSecondary)
      .backgroundColor(this.selectedSite === id ? this.getTheme().brandPrimary : this.getTheme().bgCard)
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .borderRadius(14)
      .onClick(() => {
        this.selectedSite = id;
        if (this.hasSearched && this.keyword.trim().length > 0) {
          void this.runSearch();
        }
      })
  }
}
