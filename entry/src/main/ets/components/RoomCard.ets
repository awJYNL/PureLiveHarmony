import { PureThemeTokens } from '../common/Theme';
import { formatOnlineCount, getSiteMeta, LiveRoomItem } from '../model/LiveModels';

/**
 * HarmonyOS NEXT minimalist live room card:
 * - Explicit 16:10 Stack aspect ratio so cover image never gets pushed down by overlays
 * - Borderless 20vp squircle card with soft ambient shadow
 * - Smooth bottom gradient scrim + frosted top-left platform micro-capsule
 */
@Component
export struct RoomCard {
  @Prop item: LiveRoomItem;
  @Prop theme: PureThemeTokens;
  @Prop showSiteBadge: boolean = true;
  @Prop selectable: boolean = false;
  @Prop selected: boolean = false;
  onSelect: (room: LiveRoomItem) => void = () => {};

  build() {
    Column() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        if (this.item.cover && this.item.cover.length > 0) {
          Image(this.item.cover)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .backgroundColor(this.theme.bgElevated)
        } else {
          Column() {
            Text(getSiteMeta(this.item.siteId).shortName)
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.theme.textMuted)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor(this.theme.bgElevated)
        }

        // Fixed-height bottom scrim (never expands the Stack height)
        Column()
          .width('100%')
          .height(44)
          .linearGradient({
            direction: GradientDirection.Bottom,
            colors: [['#00000000', 0.0], ['#8A000000', 1.0]]
          })

        // Top-left frosted platform micro-capsule + Top-right multi-select circle
        Row() {
          if (this.showSiteBadge) {
            Row({ space: 4 }) {
              Row()
                .width(6)
                .height(6)
                .borderRadius(3)
                .backgroundColor(this.item.liveStatus ? '#FF4D4F' : '#94A3B8')
              Text(getSiteMeta(this.item.siteId).shortName)
                .fontSize(10.5)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
            }
            .padding({ left: 7, right: 8, top: 3, bottom: 3 })
            .backgroundColor('#7A000000')
            .borderRadius(12)
          }

          Blank()

          if (this.selectable) {
            Stack() {
              if (this.selected) {
                SymbolGlyph($r('sys.symbol.checkmark'))
                  .fontSize(12)
                  .fontColor(['#FFFFFF'])
              }
            }
            .width(22)
            .height(22)
            .borderRadius(11)
            .backgroundColor(this.selected ? this.theme.brandPrimary : '#66000000')
            .border({ width: 1.5, color: '#FFFFFF' })
          }
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 8 })
        .position({ x: 0, y: 0 })

        // Clean viewer count floating on scrim
        Text(this.item.liveStatus ? formatOnlineCount(this.item.online) : '未开播')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor('#F2FFFFFF')
          .margin({ right: 9, bottom: 7 })
      }
      .width('100%')
      .aspectRatio(16 / 10)
      .clip(true)

      // Airy bottom card body
      Row({ space: 9 }) {
        if (this.item.userAvatar && this.item.userAvatar.length > 0) {
          Image(this.item.userAvatar)
            .width(30)
            .height(30)
            .borderRadius(15)
            .objectFit(ImageFit.Cover)
            .backgroundColor(this.theme.bgElevated)
        } else {
          Column() {
            Text((this.item.userName || getSiteMeta(this.item.siteId).shortName).substring(0, 1))
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
          }
          .width(30)
          .height(30)
          .borderRadius(15)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(getSiteMeta(this.item.siteId).brandColor)
        }

        Column({ space: 2 }) {
          Text(this.item.title || '无标题直播间')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.textPrimary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          Text(this.item.userName || '主播')
            .fontSize(11.5)
            .fontColor(this.theme.textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 11, right: 11, top: 10, bottom: 11 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .backgroundColor(this.theme.bgCard)
    .borderRadius(20)
    .border(this.selected ? { width: 2, color: this.theme.brandPrimary } : { width: 0, color: Color.Transparent })
    .shadow({
      radius: 12,
      color: this.theme.pillShadow,
      offsetX: 0,
      offsetY: 3
    })
    .clip(true)
    .onClick(() => {
      this.onSelect(this.item);
    })
  }
}
