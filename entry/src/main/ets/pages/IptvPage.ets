import router from '@ohos.router';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { PureThemeTokens, ThemeManager } from '../common/Theme';
import { IptvEpgService } from '../core/iptv/IptvEpgService';
import { IptvParser } from '../core/iptv/IptvParser';
import { HttpClient } from '../core/net/HttpClient';
import { LocalStoreService } from '../core/store/LocalStoreService';
import {
  IptvChannel,
  IptvSource,
  LiveRoomRouteParams,
  ThemeMode
} from '../model/LiveModels';

@Entry
@Component
struct IptvPage {
  @StorageProp('safeAreaTop') safeAreaTop: number = 38;
  @StorageProp('safeAreaBottom') safeAreaBottom: number = 16;
  @StorageProp('appThemeMode') appThemeMode: ThemeMode = 'auto';
  @StorageProp('systemColorMode') systemColorMode: number = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  @StorageProp('iptvVersion') @Watch('syncSources') iptvVersion: number = 0;

  @State sources: IptvSource[] = [];
  @State selectedSourceId: string = '';
  @State channels: IptvChannel[] = [];
  @State groups: string[] = [];
  @State selectedGroup: string = '全部';
  @State searchKeyword: string = '';
  @State importName: string = '';
  @State importInput: string = '';
  @State importing: boolean = false;
  @State statusMessage: string = '';
  @State showImportPanel: boolean = false;
  @State epgLoadedCount: number = 0;

  private getTheme(): PureThemeTokens {
    return ThemeManager.resolve(this.appThemeMode, this.systemColorMode);
  }

  aboutToAppear(): void {
    this.syncSources();
  }

  syncSources(): void {
    this.sources = LocalStoreService.getInstance().getIptvSources();
    if (this.sources.length > 0) {
      let active = this.sources[0];
      for (let i = 0; i < this.sources.length; i++) {
        if (this.sources[i].id === this.selectedSourceId) {
          active = this.sources[i];
          break;
        }
      }
      this.selectedSourceId = active.id;
      this.applySource(active);
    } else {
      this.channels = [];
      this.groups = [];
    }
  }

  private applySource(source: IptvSource): void {
    const parsed = IptvParser.parse(source.rawContent, source.url);
    this.channels = parsed.channels;
    const gs: string[] = ['全部'];
    const seen = new Set<string>(['全部']);
    for (let i = 0; i < parsed.channels.length; i++) {
      const g = parsed.channels[i].group;
      if (g && !seen.has(g)) {
        seen.add(g);
        gs.push(g);
      }
    }
    this.groups = gs;
    if (!seen.has(this.selectedGroup)) {
      this.selectedGroup = '全部';
    }
    if (parsed.epgUrls.length > 0) {
      void IptvEpgService.getInstance().loadFromUrl(parsed.epgUrls[0]).then((cnt: number) => {
        this.epgLoadedCount = cnt;
      }).catch(() => {
        // EPG optional
      });
    }
  }

  private async importSource(): Promise<void> {
    const raw = this.importInput.trim();
    if (!raw || this.importing) {
      return;
    }
    this.importing = true;
    this.statusMessage = '';
    try {
      let content = raw;
      let url = '';
      if (raw.startsWith('http://') || raw.startsWith('https://')) {
        url = raw;
        const resp = await HttpClient.get(raw);
        content = resp.body;
      }
      const parsed = IptvParser.parse(content, url);
      if (parsed.channels.length === 0) {
        this.statusMessage = '未解析到有效频道，请确认 M3U 或 TXT 格式';
        return;
      }
      const source: IptvSource = {
        id: `iptv_${Date.now()}`,
        name: this.importName.trim() || (url ? '远程订阅源' : '手动导入源'),
        url,
        updatedAt: Date.now(),
        channelCount: parsed.channels.length,
        rawContent: content
      };
      await LocalStoreService.getInstance().saveIptvSource(source);
      this.selectedSourceId = source.id;
      this.syncSources();
      this.importName = '';
      this.importInput = '';
      this.showImportPanel = false;
      this.statusMessage = `导入成功，共 ${parsed.channels.length} 个频道`;
    } catch (err) {
      this.statusMessage = `导入失败: ${err instanceof Error ? err.message : String(err)}`;
    } finally {
      this.importing = false;
    }
  }

  private filteredChannels(): IptvChannel[] {
    const kw = this.searchKeyword.trim().toLowerCase();
    return this.channels.filter((c: IptvChannel) => {
      if (this.selectedGroup !== '全部' && c.group !== this.selectedGroup) {
        return false;
      }
      if (kw && !c.name.toLowerCase().includes(kw) && !c.group.toLowerCase().includes(kw)) {
        return false;
      }
      return true;
    });
  }

  private openChannel(ch: IptvChannel): void {
    const params: LiveRoomRouteParams = {
      siteId: 'iptv',
      roomId: ch.id,
      title: ch.name,
      userName: ch.group,
      areaName: ch.group,
      directUrls: ch.urls,
      directHeaders: ch.headers
    };
    void router.pushUrl({ url: 'pages/LiveRoomPage', params });
  }

  private currentEpgTitle(ch: IptvChannel): string {
    if (this.epgLoadedCount <= 0) {
      return '';
    }
    const prog = IptvEpgService.getInstance().getCurrentProgramme(ch.tvgId, ch.tvgName, ch.name);
    return prog ? `正在播出: ${prog.title}` : '';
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

        Column({ space: 2 }) {
          Text('IPTV 电视')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.getTheme().textPrimary)
          if (this.epgLoadedCount > 0) {
            Text(`已加载 EPG 节目单 (${this.epgLoadedCount} 条)`)
              .fontSize(11)
              .fontColor(this.getTheme().brandPrimary)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Button(this.showImportPanel ? '收起' : '+ 导入源')
          .height(36)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(this.getTheme().brandPrimary)
          .borderRadius(18)
          .padding({ left: 14, right: 14 })
          .onClick(() => {
            this.showImportPanel = !this.showImportPanel;
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.safeAreaTop + 8, bottom: 10 })

      if (this.showImportPanel) {
        Column({ space: 8 }) {
          TextInput({ text: this.importName, placeholder: '直播源名称（如：央视卫视）' })
            .height(38)
            .fontSize(13)
            .fontColor(this.getTheme().textPrimary)
            .backgroundColor(this.getTheme().bgInput)
            .borderRadius(10)
            .onChange((v: string) => {
              this.importName = v;
            })
          TextArea({
            text: this.importInput,
            placeholder: '粘贴 M3U / TXT 订阅链接（自动解析 x-tvg-url EPG）或直接粘贴直播源文本'
          })
            .height(86)
            .fontSize(12)
            .fontColor(this.getTheme().textPrimary)
            .backgroundColor(this.getTheme().bgInput)
            .borderRadius(10)
            .onChange((v: string) => {
              this.importInput = v;
            })
          Row({ space: 10 }) {
            Button(this.importing ? '解析中...' : '解析并保存')
              .height(34)
              .fontSize(13)
              .fontColor('#FFFFFF')
              .backgroundColor(this.getTheme().brandPrimary)
              .borderRadius(17)
              .onClick(() => {
                void this.importSource();
              })
            if (this.statusMessage) {
              Text(this.statusMessage)
                .fontSize(12)
                .fontColor(this.getTheme().brandPrimary)
                .layoutWeight(1)
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .margin({ left: 12, right: 12, bottom: 8 })
        .backgroundColor(this.getTheme().bgCard)
        .borderRadius(14)
      }

      if (this.sources.length > 0) {
        TextInput({ text: this.searchKeyword, placeholder: '搜索频道名称或分组...' })
          .height(38)
          .fontSize(13)
          .fontColor(this.getTheme().textPrimary)
          .backgroundColor(this.getTheme().bgInput)
          .borderRadius(19)
          .padding({ left: 14, right: 14 })
          .margin({ left: 12, right: 12, bottom: 6 })
          .onChange((v: string) => {
            this.searchKeyword = v;
          })

        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.sources, (src: IptvSource) => {
              Row({ space: 6 }) {
                Text(`${src.name} (${src.channelCount})`)
                  .fontSize(12)
                  .fontColor(this.selectedSourceId === src.id ? '#FFFFFF' : this.getTheme().textPrimary)
                Text('×')
                  .fontSize(13)
                  .fontColor(this.selectedSourceId === src.id ? '#FFFFFF' : this.getTheme().textMuted)
                  .onClick(() => {
                    void LocalStoreService.getInstance().removeIptvSource(src.id);
                  })
              }
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .backgroundColor(this.selectedSourceId === src.id ? this.getTheme().brandPrimary : this.getTheme().bgCard)
              .borderRadius(14)
              .onClick(() => {
                this.selectedSourceId = src.id;
                this.applySource(src);
              })
            }, (src: IptvSource) => src.id)
          }
          .padding({ left: 12, right: 12, bottom: 6 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')

        if (this.groups.length > 1) {
          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.groups, (g: string) => {
                Text(g)
                  .fontSize(12)
                  .fontColor(this.selectedGroup === g ? this.getTheme().brandPrimary : this.getTheme().textSecondary)
                  .backgroundColor(this.selectedGroup === g ? this.getTheme().brandSoft : this.getTheme().bgCard)
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(12)
                  .onClick(() => {
                    this.selectedGroup = g;
                  })
              }, (g: string) => g)
            }
            .padding({ left: 12, right: 12, bottom: 8 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        List({ space: 8 }) {
          ForEach(this.filteredChannels(), (ch: IptvChannel) => {
            ListItem() {
              Row({ space: 10 }) {
                Column({ space: 3 }) {
                  Text(ch.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.getTheme().textPrimary)
                  Text(this.currentEpgTitle(ch) || ch.group)
                    .fontSize(11)
                    .fontColor(this.currentEpgTitle(ch) ? this.getTheme().brandPrimary : this.getTheme().textMuted)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Text(`${ch.urls.length} 源`)
                  .fontSize(11)
                  .fontColor(this.getTheme().brandPrimary)
                  .backgroundColor(this.getTheme().brandSoft)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .borderRadius(10)
              }
              .width('100%')
              .padding(12)
              .backgroundColor(this.getTheme().bgCard)
              .borderRadius(14)
              .onClick(() => {
                this.openChannel(ch);
              })
            }
          }, (ch: IptvChannel) => `${ch.id}_${ch.name}`)
        }
        .padding({ left: 12, right: 12, bottom: this.safeAreaBottom + 16 })
        .layoutWeight(1)
      } else {
        Column({ space: 12 }) {
          Text('尚未导入 IPTV 直播源')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.getTheme().textPrimary)
          Text('支持 M3U/M3U8（含 XMLTV EPG 节目单与请求头）和 TXT 直播源')
            .fontSize(12)
            .fontColor(this.getTheme().textSecondary)
            .textAlign(TextAlign.Center)
          Button('立即导入直播源')
            .height(38)
            .fontSize(13)
            .fontColor('#FFFFFF')
            .backgroundColor(this.getTheme().brandPrimary)
            .borderRadius(19)
            .onClick(() => {
              this.showImportPanel = true;
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding(28)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.getTheme().bgPage)
  }
}
