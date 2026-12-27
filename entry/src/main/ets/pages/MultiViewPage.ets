import router from '@ohos.router';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { DARK_THEATER_THEME, PureThemeTokens, ThemeManager } from '../common/Theme';
import { AvPlayerEngine } from '../core/media/AvPlayerEngine';
import { LiveMediaSelector, LivePlayerEngine } from '../core/media/LivePlayerEngine';
import { SiteRegistry } from '../core/sites/LiveSite';
import { LocalStoreService } from '../core/store/LocalStoreService';
import {
  FollowRecord,
  getSiteMeta,
  LiveRoomRouteParams,
  SiteId,
  ThemeMode
} from '../model/LiveModels';

interface MultiSlotState {
  slotIndex: number;
  siteId: SiteId | '';
  roomId: string;
  title: string;
  userName: string;
  status: string;
  playing: boolean;
}

/**
 * PureLive Multi-View (多画面同看):
 * Supports 2-slot and 4-slot simultaneous live streams with independent AvPlayerEngine instances,
 * single active audio focus (tap to switch audio), and one-tap expand into full LiveRoomPage.
 */
@Entry
@Component
struct MultiViewPage {
  @StorageProp('safeAreaTop') safeAreaTop: number = 38;
  @StorageProp('safeAreaBottom') safeAreaBottom: number = 16;
  @StorageProp('appThemeMode') appThemeMode: ThemeMode = 'auto';
  @StorageProp('systemColorMode') systemColorMode: number = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;

  @State layoutMode: number = 4; // 2 or 4 slots
  @State audioFocusSlot: number = 0;
  @State slots: MultiSlotState[] = [
    { slotIndex: 0, siteId: '', roomId: '', title: '', userName: '', status: '点击添加直播间', playing: false },
    { slotIndex: 1, siteId: '', roomId: '', title: '', userName: '', status: '点击添加直播间', playing: false },
    { slotIndex: 2, siteId: '', roomId: '', title: '', userName: '', status: '点击添加直播间', playing: false },
    { slotIndex: 3, siteId: '', roomId: '', title: '', userName: '', status: '点击添加直播间', playing: false }
  ];
  @State pickingForSlot: number = -1;
  @State followCandidates: FollowRecord[] = [];

  private readonly xControllers: XComponentController[] = [
    new XComponentController(),
    new XComponentController(),
    new XComponentController(),
    new XComponentController()
  ];
  private readonly engines: LivePlayerEngine[] = [
    new AvPlayerEngine(),
    new AvPlayerEngine(),
    new AvPlayerEngine(),
    new AvPlayerEngine()
  ];

  private getTheme(): PureThemeTokens {
    return ThemeManager.resolve(this.appThemeMode, this.systemColorMode);
  }

  aboutToAppear(): void {
    this.followCandidates = LocalStoreService.getInstance().getFollows();
    for (let i = 0; i < 4; i++) {
      const idx = i;
      this.engines[idx].setCallbacks({
        onStateChange: (state, msg) => {
          this.updateSlot(idx, {
            playing: state === 'playing',
            status: state === 'playing' ? '' : (msg || state)
          });
        },
        onError: (_c, msg) => {
          this.updateSlot(idx, { playing: false, status: `异常: ${msg}` });
        }
      });
    }

    // Auto-fill up to 2 live followed rooms if available
    const liveFollows = this.followCandidates.filter((f: FollowRecord) => f.liveStatus);
    for (let i = 0; i < Math.min(2, liveFollows.length); i++) {
      void this.assignRoomToSlot(i, liveFollows[i].siteId, liveFollows[i].roomId, liveFollows[i].title, liveFollows[i].userName);
    }
  }

  aboutToDisappear(): void {
    for (let i = 0; i < this.engines.length; i++) {
      void this.engines[i].release();
    }
  }

  private updateSlot(idx: number, patch: Partial<MultiSlotState>): void {
    const next = this.slots.slice();
    const cur = next[idx];
    next[idx] = {
      slotIndex: cur.slotIndex,
      siteId: patch.siteId !== undefined ? patch.siteId : cur.siteId,
      roomId: patch.roomId !== undefined ? patch.roomId : cur.roomId,
      title: patch.title !== undefined ? patch.title : cur.title,
      userName: patch.userName !== undefined ? patch.userName : cur.userName,
      status: patch.status !== undefined ? patch.status : cur.status,
      playing: patch.playing !== undefined ? patch.playing : cur.playing
    };
    this.slots = next;
  }

  private setAudioFocus(slotIdx: number): void {
    this.audioFocusSlot = slotIdx;
    for (let i = 0; i < this.engines.length; i++) {
      this.engines[i].setMuted(i !== slotIdx);
    }
  }

  private async assignRoomToSlot(
    slotIdx: number,
    siteId: SiteId,
    roomId: string,
    title: string,
    userName: string
  ): Promise<void> {
    this.pickingForSlot = -1;
    this.updateSlot(slotIdx, {
      siteId,
      roomId,
      title: title || `房间 ${roomId}`,
      userName,
      status: '正在解析拉流...',
      playing: false
    });
    const site = SiteRegistry.getInstance().getSite(siteId);
    if (!site) {
      this.updateSlot(slotIdx, { status: '不支持该平台' });
      return;
    }
    try {
      const detail = await site.getRoomDetail(roomId);
      if (!detail.liveStatus && !detail.isRecord) {
        this.updateSlot(slotIdx, {
          title: detail.title,
          userName: detail.userName,
          status: '主播未开播'
        });
        return;
      }
      const qualities = await site.getPlayQualities(detail);
      if (qualities.length === 0) {
        this.updateSlot(slotIdx, { status: '无可用画质' });
        return;
      }
      // Prefer a lighter/medium quality for multi-view stability if multiple exist
      const targetQ = qualities.length >= 2 ? qualities[Math.min(1, qualities.length - 1)] : qualities[0];
      const rawLines = await site.getPlayUrls(detail, targetQ);
      const ordered = LiveMediaSelector.orderLines(rawLines, true);
      if (ordered.length === 0) {
        this.updateSlot(slotIdx, { status: '无可用线路' });
        return;
      }
      this.updateSlot(slotIdx, {
        title: detail.title || title,
        userName: detail.userName || userName,
        status: '连接中...'
      });
      this.engines[slotIdx].setMuted(slotIdx !== this.audioFocusSlot);
      await this.engines[slotIdx].open(ordered[0], true);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      this.updateSlot(slotIdx, { status: `解析失败: ${msg}` });
    }
  }

  private clearSlot(slotIdx: number): void {
    void this.engines[slotIdx].stop();
    this.updateSlot(slotIdx, {
      siteId: '',
      roomId: '',
      title: '',
      userName: '',
      status: '点击添加直播间',
      playing: false
    });
  }

  private expandSlot(slot: MultiSlotState): void {
    if (!slot.siteId || !slot.roomId) {
      return;
    }
    const params: LiveRoomRouteParams = {
      siteId: slot.siteId,
      roomId: slot.roomId,
      title: slot.title,
      userName: slot.userName
    };
    void router.pushUrl({ url: 'pages/LiveRoomPage', params });
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        // HarmonyOS Theater Dark Top Bar
        Row({ space: 10 }) {
          Stack() {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(19)
              .fontColor(['#FFFFFF'])
          }
          .width(36)
          .height(36)
          .borderRadius(18)
          .backgroundColor('#1AFFFFFF')
          .onClick(() => {
            router.back();
          })

          Text('多画面同看')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')

          Blank()

          Row({ space: 3 }) {
            Text('双画面')
              .fontSize(12)
              .fontWeight(this.layoutMode === 2 ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.layoutMode === 2 ? '#FFFFFF' : '#94A3B8')
              .backgroundColor(this.layoutMode === 2 ? '#0A59F7' : Color.Transparent)
              .padding({ left: 11, right: 11, top: 6, bottom: 6 })
              .borderRadius(14)
              .onClick(() => {
                this.layoutMode = 2;
                void this.engines[2].stop();
                void this.engines[3].stop();
              })

            Text('四画面')
              .fontSize(12)
              .fontWeight(this.layoutMode === 4 ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.layoutMode === 4 ? '#FFFFFF' : '#94A3B8')
              .backgroundColor(this.layoutMode === 4 ? '#0A59F7' : Color.Transparent)
              .padding({ left: 11, right: 11, top: 6, bottom: 6 })
              .borderRadius(14)
              .onClick(() => {
                this.layoutMode = 4;
              })
          }
          .padding(3)
          .backgroundColor('#1C1C1E')
          .borderRadius(17)
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: this.safeAreaTop + 8, bottom: 10 })
        .backgroundColor('#000000')

        // Video Grid
        Grid() {
          ForEach(this.slots.slice(0, this.layoutMode), (slot: MultiSlotState) => {
            GridItem() {
              this.slotTile(slot)
            }
          }, (slot: MultiSlotState) => `${slot.slotIndex}_${slot.roomId}_${slot.status}_${this.audioFocusSlot === slot.slotIndex}`)
        }
        .columnsTemplate(this.layoutMode === 2 ? '1fr' : '1fr 1fr')
        .columnsGap(4)
        .rowsGap(4)
        .padding({ left: 4, right: 4, bottom: this.safeAreaBottom + 8 })
        .layoutWeight(1)
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#000000')

      if (this.pickingForSlot >= 0) {
        this.roomPickerSheet()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private slotTile(slot: MultiSlotState) {
    Stack({ alignContent: Alignment.BottomStart }) {
      XComponent({
        id: `multiview_slot_${slot.slotIndex}`,
        type: XComponentType.SURFACE,
        controller: this.xControllers[slot.slotIndex]
      })
        .onLoad(() => {
          const sid = this.xControllers[slot.slotIndex].getXComponentSurfaceId();
          this.engines[slot.slotIndex].attachSurface(sid);
        })
        .width('100%')
        .height('100%')

      if (!slot.roomId) {
        Column({ space: 6 }) {
          Text('+')
            .fontSize(28)
            .fontColor('#64748B')
          Text('添加直播间')
            .fontSize(12)
            .fontColor('#94A3B8')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#12161F')
        .onClick(() => {
          this.followCandidates = LocalStoreService.getInstance().getFollows();
          this.pickingForSlot = slot.slotIndex;
        })
      } else {
        if (slot.status) {
          Column() {
            Text(slot.status)
              .fontSize(11)
              .fontColor('#E2E8F0')
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .backgroundColor('#B3000000')
              .borderRadius(10)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        }

        // Top controls
        Row({ space: 6 }) {
          Text(this.audioFocusSlot === slot.slotIndex ? '🔊 主声道' : '🔇 静音')
            .fontSize(10)
            .fontColor('#FFFFFF')
            .backgroundColor(this.audioFocusSlot === slot.slotIndex ? '#2563EB' : '#80000000')
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
            .borderRadius(10)
            .onClick(() => {
              this.setAudioFocus(slot.slotIndex);
            })

          Blank()

          Text('换台')
            .fontSize(10)
            .fontColor('#FFFFFF')
            .backgroundColor('#80000000')
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
            .borderRadius(10)
            .onClick(() => {
              this.followCandidates = LocalStoreService.getInstance().getFollows();
              this.pickingForSlot = slot.slotIndex;
            })

          Text('放大')
            .fontSize(10)
            .fontColor('#FFFFFF')
            .backgroundColor('#80000000')
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
            .borderRadius(10)
            .onClick(() => {
              this.expandSlot(slot);
            })

          Text('×')
            .fontSize(11)
            .fontColor('#FCA5A5')
            .backgroundColor('#80000000')
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
            .borderRadius(10)
            .onClick(() => {
              this.clearSlot(slot.slotIndex);
            })
        }
        .width('100%')
        .padding(6)
        .position({ x: 0, y: 0 })

        // Bottom info strip
        Row({ space: 5 }) {
          if (slot.siteId) {
            Text(getSiteMeta(slot.siteId).shortName)
              .fontSize(9)
              .fontColor('#FFFFFF')
              .backgroundColor(getSiteMeta(slot.siteId).brandColor)
              .padding({ left: 4, right: 4, top: 1, bottom: 1 })
              .borderRadius(4)
          }
          Text(slot.userName || slot.title)
            .fontSize(11)
            .fontColor('#FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 8, bottom: 6 })
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['#00000000', 0.0], ['#BF000000', 1.0]]
        })
      }
    }
    .width('100%')
    .height(this.layoutMode === 2 ? '48%' : '48%')
    .backgroundColor('#0F1218')
    .border({
      width: this.audioFocusSlot === slot.slotIndex && slot.roomId ? 1.5 : 0.6,
      color: this.audioFocusSlot === slot.slotIndex && slot.roomId ? '#3B82F6' : '#33FFFFFF'
    })
    .borderRadius(8)
    .clip(true)
    .onClick(() => {
      if (slot.roomId) {
        this.setAudioFocus(slot.slotIndex);
      }
    })
  }

  @Builder
  private roomPickerSheet() {
    Column() {
      Row()
        .width('100%')
        .layoutWeight(1)
        .backgroundColor('#80000000')
        .onClick(() => {
          this.pickingForSlot = -1;
        })

      Column({ space: 12 }) {
        Row() {
          Text(`为画面 ${this.pickingForSlot + 1} 选择直播间`)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(DARK_THEATER_THEME.textPrimary)
          Blank()
          Text('关闭')
            .fontSize(13)
            .fontColor(DARK_THEATER_THEME.brandPrimary)
            .onClick(() => {
              this.pickingForSlot = -1;
            })
        }
        .width('100%')

        if (this.followCandidates.length === 0) {
          Text('关注列表为空，请先在首页导入或关注直播间')
            .fontSize(13)
            .fontColor(DARK_THEATER_THEME.textMuted)
            .padding(20)
        } else {
          List({ space: 8 }) {
            ForEach(this.followCandidates, (rec: FollowRecord) => {
              ListItem() {
                Row({ space: 10 }) {
                  Text(getSiteMeta(rec.siteId).shortName)
                    .fontSize(10)
                    .fontColor('#FFFFFF')
                    .backgroundColor(getSiteMeta(rec.siteId).brandColor)
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .borderRadius(5)
                  Column({ space: 2 }) {
                    Text(rec.userName)
                      .fontSize(13)
                      .fontColor('#FFFFFF')
                    Text(rec.title || rec.roomId)
                      .fontSize(11)
                      .fontColor('#94A3B8')
                      .maxLines(1)
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Text(rec.liveStatus ? '直播中' : '未开播')
                    .fontSize(11)
                    .fontColor(rec.liveStatus ? '#34D399' : '#64748B')
                }
                .width('100%')
                .padding(10)
                .backgroundColor('#1F2633')
                .borderRadius(10)
                .onClick(() => {
                  const targetSlot = this.pickingForSlot;
                  void this.assignRoomToSlot(targetSlot, rec.siteId, rec.roomId, rec.title, rec.userName);
                })
              }
            }, (rec: FollowRecord) => rec.key)
          }
          .constraintSize({ maxHeight: 300 })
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
}
