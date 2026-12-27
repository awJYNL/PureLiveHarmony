import router from '@ohos.router';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { PureThemeTokens, ThemeManager } from '../common/Theme';
import { LocalStoreService } from '../core/store/LocalStoreService';
import {
  getSiteMeta,
  HistoryRecord,
  LiveRoomRouteParams,
  ThemeMode
} from '../model/LiveModels';

@Entry
@Component
struct HistoryPage {
  @StorageProp('safeAreaTop') safeAreaTop: number = 38;
  @StorageProp('safeAreaBottom') safeAreaBottom: number = 16;
  @StorageProp('appThemeMode') appThemeMode: ThemeMode = 'auto';
  @StorageProp('systemColorMode') systemColorMode: number = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  @StorageProp('historyVersion') @Watch('syncHistory') historyVersion: number = 0;

  @State history: HistoryRecord[] = [];

  private getTheme(): PureThemeTokens {
    return ThemeManager.resolve(this.appThemeMode, this.systemColorMode);
  }

  aboutToAppear(): void {
    this.syncHistory();
  }

  syncHistory(): void {
    this.history = LocalStoreService.getInstance().getHistory();
  }

  private openHistory(h: HistoryRecord): void {
    const params: LiveRoomRouteParams = h.siteId === 'iptv' && h.streamUrl
      ? {
        siteId: 'iptv',
        roomId: h.roomId,
        title: h.title,
        userName: h.userName,
        directUrl: h.streamUrl
      }
      : {
        siteId: h.siteId,
        roomId: h.roomId,
        title: h.title,
        userName: h.userName,
        userAvatar: h.userAvatar,
        cover: h.cover,
        areaName: h.areaName
      };
    void router.pushUrl({ url: 'pages/LiveRoomPage', params });
  }

  private formatTime(ts: number): string {
    const d = new Date(ts);
    const mm = String(d.getMonth() + 1).padStart(2, '0');
    const dd = String(d.getDate()).padStart(2, '0');
    const hh = String(d.getHours()).padStart(2, '0');
    const mi = String(d.getMinutes()).padStart(2, '0');
    return `${mm}-${dd} ${hh}:${mi}`;
  }

  build() {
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

        Text('观看记录')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.getTheme().textPrimary)
          .layoutWeight(1)

        if (this.history.length > 0) {
          Text('清空')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.getTheme().liveBadgeBg)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .backgroundColor(this.getTheme().bgCard)
            .borderRadius(15)
            .onClick(() => {
              void LocalStoreService.getInstance().clearHistory();
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.safeAreaTop + 8, bottom: 12 })

      if (this.history.length === 0) {
        Column({ space: 8 }) {
          Text('暂无观看记录')
            .fontSize(15)
            .fontColor(this.getTheme().textSecondary)
          Text('打开任意直播间或 IPTV 频道后会自动记录在这里')
            .fontSize(12)
            .fontColor(this.getTheme().textMuted)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ space: 10 }) {
          ForEach(this.history, (h: HistoryRecord) => {
            ListItem() {
              Row({ space: 12 }) {
                if (h.userAvatar) {
                  Image(h.userAvatar)
                    .width(42)
                    .height(42)
                    .borderRadius(21)
                    .objectFit(ImageFit.Cover)
                    .backgroundColor(this.getTheme().bgElevated)
                } else {
                  Column() {
                    Text(getSiteMeta(h.siteId).shortName)
                      .fontSize(12)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#FFFFFF')
                  }
                  .width(42)
                  .height(42)
                  .borderRadius(21)
                  .justifyContent(FlexAlign.Center)
                  .backgroundColor(getSiteMeta(h.siteId).brandColor)
                }

                Column({ space: 4 }) {
                  Row({ space: 6 }) {
                    Text(getSiteMeta(h.siteId).shortName)
                      .fontSize(10)
                      .fontColor('#FFFFFF')
                      .backgroundColor(getSiteMeta(h.siteId).brandColor)
                      .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                      .borderRadius(4)
                    Text(h.title || h.roomId)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.getTheme().textPrimary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                  }
                  Row() {
                    Text(h.userName || '主播')
                      .fontSize(12)
                      .fontColor(this.getTheme().textSecondary)
                    Blank()
                    Text(this.formatTime(h.watchedAt))
                      .fontSize(11)
                      .fontColor(this.getTheme().textMuted)
                  }
                  .width('100%')
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.getTheme().bgCard)
              .borderRadius(14)
              .onClick(() => {
                this.openHistory(h);
              })
            }
          }, (h: HistoryRecord) => `${h.key}_${h.watchedAt}`)
        }
        .padding({ left: 16, right: 16, top: 6, bottom: this.safeAreaBottom + 16 })
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.getTheme().bgPage)
  }
}
