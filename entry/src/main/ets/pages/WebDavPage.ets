import router from '@ohos.router';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { PureThemeTokens, ThemeManager } from '../common/Theme';
import { LocalStoreService, RestoreBackupResult } from '../core/store/LocalStoreService';
import { ParsedBackupData, PureLiveBackupCodec } from '../core/sync/PureLiveBackupCodec';
import {
  formatWebDavTime,
  isBackupFileName,
  isValidWebDavUrl,
  WebDavEntry,
  WebDavProfile,
  WebDavSyncService
} from '../core/sync/WebDavSyncService';
import { formatFileSize, ThemeMode } from '../model/LiveModels';

type ActiveOverlay = '' | 'profiles' | 'editProfile' | 'moreMenu' | 'fileActions' | 'restorePreview' | 'newFolder';

@Entry
@Component
struct WebDavPage {
  @StorageProp('safeAreaTop') safeAreaTop: number = 38;
  @StorageProp('safeAreaBottom') safeAreaBottom: number = 16;
  @StorageProp('appThemeMode') appThemeMode: ThemeMode = 'auto';
  @StorageProp('systemColorMode') systemColorMode: number = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;

  @State profiles: WebDavProfile[] = [];
  @State currentProfile: WebDavProfile | null = null;
  @State currentDir: string[] = [];
  @State entries: WebDavEntry[] = [];
  @State loading: boolean = false;
  @State busyMessage: string = '';
  @State errorMessage: string = '';
  @State toastMessage: string = '';
  @State autoBackupEnabled: boolean = false;

  @State activeOverlay: ActiveOverlay = '';
  @State editProfileId: string = '';
  @State formName: string = '';
  @State formUrl: string = '';
  @State formUser: string = '';
  @State formPass: string = '';
  @State formSaving: boolean = false;
  @State formError: string = '';

  @State selectedEntry: WebDavEntry | null = null;
  @State previewBackup: ParsedBackupData | null = null;
  @State previewFileName: string = '';
  @State newFolderName: string = '';

  private loadSeq: number = 0;

  private getTheme(): PureThemeTokens {
    return ThemeManager.resolve(this.appThemeMode, this.systemColorMode);
  }

  aboutToAppear(): void {
    this.syncProfilesAndLoad();
  }

  private syncProfilesAndLoad(): void {
    const store = LocalStoreService.getInstance();
    this.profiles = store.getWebDavProfiles();
    this.currentProfile = store.getCurrentWebDavProfile();
    this.autoBackupEnabled = store.getSettings().webDavAutoBackup;
    if (this.currentProfile) {
      void this.loadCurrentDirectory();
    } else {
      this.entries = [];
      this.errorMessage = '';
    }
  }

  private showToast(msg: string): void {
    this.toastMessage = msg;
    setTimeout(() => {
      if (this.toastMessage === msg) {
        this.toastMessage = '';
      }
    }, 3500);
  }

  private async loadCurrentDirectory(): Promise<void> {
    const profile = this.currentProfile;
    if (!profile) {
      this.entries = [];
      return;
    }
    const seq = ++this.loadSeq;
    this.loading = true;
    this.errorMessage = '';
    try {
      const list = await WebDavSyncService.listDirectory(profile, this.currentDir);
      if (seq !== this.loadSeq) {
        return;
      }
      this.entries = list;
    } catch (err) {
      if (seq !== this.loadSeq) {
        return;
      }
      this.entries = [];
      this.errorMessage = err instanceof Error ? err.message : String(err);
    } finally {
      if (seq === this.loadSeq) {
        this.loading = false;
      }
    }
  }

  private enterDirectory(dirPath: string[]): void {
    if (this.busyMessage) {
      return;
    }
    this.currentDir = dirPath.slice();
    void this.loadCurrentDirectory();
  }

  private goParentDirectory(): void {
    if (this.currentDir.length === 0 || this.busyMessage) {
      return;
    }
    this.currentDir = this.currentDir.slice(0, this.currentDir.length - 1);
    void this.loadCurrentDirectory();
  }

  private openAddProfileModal(): void {
    this.editProfileId = '';
    this.formName = '';
    this.formUrl = '';
    this.formUser = '';
    this.formPass = '';
    this.formError = '';
    this.activeOverlay = 'editProfile';
  }

  private openEditProfileModal(p: WebDavProfile): void {
    this.editProfileId = p.id;
    this.formName = p.name;
    this.formUrl = p.serverUrl;
    this.formUser = p.username;
    this.formPass = p.password;
    this.formError = '';
    this.activeOverlay = 'editProfile';
  }

  private async saveAndConnectProfile(): Promise<void> {
    const name = this.formName.trim() || 'WebDAV';
    const url = this.formUrl.trim();
    if (!isValidWebDavUrl(url)) {
      this.formError = '请输入有效的 http:// 或 https:// 服务器地址';
      return;
    }
    const profile: WebDavProfile = {
      id: this.editProfileId || `wd_${Date.now()}`,
      name,
      serverUrl: url,
      username: this.formUser.trim(),
      password: this.formPass
    };
    this.formSaving = true;
    this.formError = '';
    try {
      await WebDavSyncService.testProfile(profile);
      await LocalStoreService.getInstance().saveWebDavProfile(profile, true);
      this.profiles = LocalStoreService.getInstance().getWebDavProfiles();
      this.currentProfile = LocalStoreService.getInstance().getCurrentWebDavProfile();
      this.currentDir = [];
      this.activeOverlay = '';
      this.showToast(`已连接 ${profile.name}`);
      await this.loadCurrentDirectory();
    } catch (err) {
      this.formError = err instanceof Error ? err.message : String(err);
    } finally {
      this.formSaving = false;
    }
  }

  private async saveProfileWithoutTest(): Promise<void> {
    const name = this.formName.trim() || 'WebDAV';
    const url = this.formUrl.trim();
    if (!isValidWebDavUrl(url)) {
      this.formError = '请输入有效的 http:// 或 https:// 服务器地址';
      return;
    }
    const profile: WebDavProfile = {
      id: this.editProfileId || `wd_${Date.now()}`,
      name,
      serverUrl: url,
      username: this.formUser.trim(),
      password: this.formPass
    };
    await LocalStoreService.getInstance().saveWebDavProfile(profile, true);
    this.profiles = LocalStoreService.getInstance().getWebDavProfiles();
    this.currentProfile = LocalStoreService.getInstance().getCurrentWebDavProfile();
    this.currentDir = [];
    this.activeOverlay = '';
    void this.loadCurrentDirectory();
  }

  private async selectProfile(p: WebDavProfile): Promise<void> {
    await LocalStoreService.getInstance().selectWebDavProfile(p.id);
    this.profiles = LocalStoreService.getInstance().getWebDavProfiles();
    this.currentProfile = LocalStoreService.getInstance().getCurrentWebDavProfile();
    this.currentDir = [];
    this.activeOverlay = '';
    await this.loadCurrentDirectory();
  }

  private async deleteProfile(p: WebDavProfile): Promise<void> {
    await LocalStoreService.getInstance().removeWebDavProfile(p.id);
    this.profiles = LocalStoreService.getInstance().getWebDavProfiles();
    this.currentProfile = LocalStoreService.getInstance().getCurrentWebDavProfile();
    this.currentDir = [];
    if (this.currentProfile) {
      await this.loadCurrentDirectory();
    } else {
      this.entries = [];
    }
  }

  private async toggleAutoBackup(): Promise<void> {
    const store = LocalStoreService.getInstance();
    const next = store.getSettings();
    next.webDavAutoBackup = !next.webDavAutoBackup;
    await store.saveSettings(next);
    this.autoBackupEnabled = next.webDavAutoBackup;
    this.showToast(this.autoBackupEnabled ? '已开启自动备份' : '已关闭自动备份');
  }

  private async uploadBackup(scope: 'full' | 'follows'): Promise<void> {
    const profile = this.currentProfile;
    if (!profile) {
      this.openAddProfileModal();
      return;
    }
    if (this.busyMessage) {
      return;
    }
    this.activeOverlay = '';
    this.busyMessage = scope === 'follows' ? '正在备份关注列表...' : '正在打包并上传备份...';
    try {
      const json = LocalStoreService.getInstance().exportPureLiveBackupJson(scope);
      const fileName = await WebDavSyncService.uploadBackupFile(profile, this.currentDir, json, scope, true);
      this.showToast(`已备份 ${fileName}`);
      await this.loadCurrentDirectory();
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
    } finally {
      this.busyMessage = '';
    }
  }

  private async inspectBackupFile(entry: WebDavEntry): Promise<void> {
    const profile = this.currentProfile;
    if (!profile || this.busyMessage) {
      return;
    }
    this.activeOverlay = '';
    this.busyMessage = `正在下载并解析 ${entry.name}...`;
    try {
      const text = await WebDavSyncService.downloadFileText(profile, entry.path);
      const parsed = PureLiveBackupCodec.parseBackupDocument(text);
      this.selectedEntry = entry;
      this.previewBackup = parsed;
      this.previewFileName = entry.name;
      this.activeOverlay = 'restorePreview';
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
    } finally {
      this.busyMessage = '';
    }
  }

  private async executeRestore(mode: 'merge' | 'replace', followsOnly: boolean): Promise<void> {
    const parsed = this.previewBackup;
    if (!parsed || this.busyMessage) {
      return;
    }
    this.activeOverlay = '';
    this.busyMessage = '正在写入本地数据库...';
    try {
      const res: RestoreBackupResult = await LocalStoreService.getInstance().restoreBackupData(
        parsed,
        mode,
        followsOnly
      );
      const parts: string[] = [`${res.followsCount} 个关注`];
      if (!followsOnly && res.historyCount > 0) {
        parts.push(`${res.historyCount} 条历史`);
      }
      if (res.tagsCount > 0) {
        parts.push(`${res.tagsCount} 个分组`);
      }
      if (!followsOnly && res.shieldCount > 0) {
        parts.push(`${res.shieldCount} 条屏蔽词`);
      }
      this.showToast(`已恢复：${parts.join(' · ')}`);
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
    } finally {
      this.busyMessage = '';
    }
  }

  private async deleteRemoteEntry(entry: WebDavEntry): Promise<void> {
    const profile = this.currentProfile;
    if (!profile || this.busyMessage) {
      return;
    }
    this.activeOverlay = '';
    this.busyMessage = `正在删除 ${entry.name}...`;
    try {
      await WebDavSyncService.deleteEntry(profile, entry.path, entry.isDir);
      this.showToast(`已删除 ${entry.name}`);
      await this.loadCurrentDirectory();
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
    } finally {
      this.busyMessage = '';
    }
  }

  private async submitCreateFolder(): Promise<void> {
    const profile = this.currentProfile;
    const name = this.newFolderName.trim().replace(/[\/\\]/g, '');
    if (!profile || !name) {
      return;
    }
    this.activeOverlay = '';
    this.busyMessage = `正在创建文件夹 ${name}...`;
    try {
      await WebDavSyncService.createFolder(profile, this.currentDir.concat([name]));
      this.newFolderName = '';
      this.showToast(`已创建文件夹 ${name}`);
      await this.loadCurrentDirectory();
    } catch (err) {
      this.showToast(err instanceof Error ? err.message : String(err));
    } finally {
      this.busyMessage = '';
    }
  }

  private formatEntrySubtitle(entry: WebDavEntry): string {
    if (entry.isDir) {
      return entry.modifiedMs > 0 ? `${formatWebDavTime(entry.modifiedMs)} · 文件夹` : '文件夹';
    }
    const timeText = entry.modifiedMs > 0 ? formatWebDavTime(entry.modifiedMs) : '';
    const sizeText = entry.size > 0 ? formatFileSize(entry.size) : '';
    if (timeText && sizeText) {
      return `${timeText} · ${sizeText}`;
    }
    return timeText || sizeText || '文件';
  }

  private fileBadgeLabel(name: string): string {
    const low = name.toLowerCase();
    if (low.endsWith('.json.gz')) {
      return 'v4 压缩';
    }
    if (low.endsWith('.txt')) {
      return '3.x 兼容';
    }
    if (low.endsWith('.json')) {
      return 'JSON';
    }
    return '';
  }

  private backupFormatLabel(data: ParsedBackupData): string {
    if (data.format === 'purelive_v4') {
      return `PureLive v${data.backupVersion}`;
    }
    if (data.format === 'purelive_v3') {
      return 'PureLive 3.x';
    }
    return 'HarmonyOS 备份';
  }

  private previewStreamerNames(data: ParsedBackupData): string {
    const names: string[] = [];
    const max = Math.min(6, data.follows.length);
    for (let i = 0; i < max; i++) {
      names.push(data.follows[i].userName || data.follows[i].roomId);
    }
    const suffix = data.follows.length > max ? ` 等共 ${data.follows.length} 人` : '';
    return names.length > 0 ? `${names.join('、')}${suffix}` : '无关注主播';
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        // HarmonyOS Top AppBar
        Row({ space: 8 }) {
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

          Row({ space: 8 }) {
            Text('WebDAV')
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.getTheme().textPrimary)

            Text(this.currentProfile ? `${this.currentProfile.name} ▾` : '未配置 ▾')
              .fontSize(11.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.getTheme().brandPrimary)
              .backgroundColor(this.getTheme().brandSoft)
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(12)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: 100 })
              .onClick(() => {
                this.activeOverlay = 'profiles';
              })
          }
          .layoutWeight(1)
          .alignItems(VerticalAlign.Center)

          Stack() {
            SymbolGlyph($r('sys.symbol.externaldrive'))
              .fontSize(17)
              .fontColor([this.getTheme().textPrimary])
          }
          .width(36)
          .height(36)
          .borderRadius(18)
          .backgroundColor(this.getTheme().bgElevated)
          .onClick(() => {
            this.activeOverlay = 'profiles';
          })

          Stack() {
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(17)
              .fontColor([this.getTheme().textPrimary])
          }
          .width(36)
          .height(36)
          .borderRadius(18)
          .backgroundColor(this.getTheme().bgElevated)
          .onClick(() => {
            void this.loadCurrentDirectory();
          })

          Stack() {
            SymbolGlyph($r('sys.symbol.dot_grid_1x2'))
              .fontSize(17)
              .fontColor([this.getTheme().textPrimary])
          }
          .width(36)
          .height(36)
          .borderRadius(18)
          .backgroundColor(this.getTheme().bgElevated)
          .onClick(() => {
            this.activeOverlay = 'moreMenu';
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.safeAreaTop + 8, bottom: 10 })

        // Clean HarmonyOS 20vp Action Capsule Card
        Column() {
          Row({ space: 10 }) {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.cloud_and_arrow_up'))
                .fontSize(16)
                .fontColor(['#FFFFFF'])
              Text('备份到当前目录')
                .fontSize(13.5)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
            }
            .layoutWeight(1.28)
            .height(42)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(this.getTheme().brandPrimary)
            .borderRadius(21)
            .onClick(() => {
              void this.uploadBackup('full');
            })

            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.arrow_counterclockwise'))
                .fontSize(15)
                .fontColor([this.autoBackupEnabled ? this.getTheme().brandPrimary : this.getTheme().textPrimary])
              Text(this.autoBackupEnabled ? '自动备份 已开' : '自动备份')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.autoBackupEnabled ? this.getTheme().brandPrimary : this.getTheme().textPrimary)
            }
            .layoutWeight(1)
            .height(42)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(this.autoBackupEnabled ? this.getTheme().brandSoft : this.getTheme().bgElevated)
            .borderRadius(21)
            .onClick(() => {
              void this.toggleAutoBackup();
            })
          }
          .width('100%')
          .padding(12)
          .backgroundColor(this.getTheme().bgCard)
          .borderRadius(20)
          .shadow({ radius: 12, color: this.getTheme().pillShadow, offsetX: 0, offsetY: 3 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 14 })

        if (this.busyMessage) {
          Row({ space: 8 }) {
            LoadingProgress().width(16).height(16).color(this.getTheme().brandPrimary)
            Text(this.busyMessage).fontSize(12).fontColor(this.getTheme().brandPrimary)
          }
          .width('100%')
          .padding({ left: 22, right: 22, bottom: 10 })
        }

        // Section Header + Breadcrumb
        Row({ space: 8 }) {
          Text(this.currentDir.length === 0 ? '我的文件' : `我的文件 / ${this.currentDir.join(' / ')}`)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.getTheme().textSecondary)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          if (this.currentDir.length > 0) {
            Text('返回上一级')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.getTheme().brandPrimary)
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .backgroundColor(this.getTheme().brandSoft)
              .borderRadius(12)
              .onClick(() => {
                this.goParentDirectory();
              })
          } else if (this.entries.length > 0) {
            Text(`共 ${this.entries.length} 项`)
              .fontSize(12)
              .fontColor(this.getTheme().textMuted)
          }
        }
        .width('100%')
        .padding({ left: 22, right: 22, bottom: 8 })

        // Content Area
        if (!this.currentProfile) {
          Column() {
            Column({ space: 12 }) {
              Stack() {
                SymbolGlyph($r('sys.symbol.cloud_and_arrow_up'))
                  .fontSize(26)
                  .fontColor([this.getTheme().brandPrimary])
              }
              .width(56)
              .height(56)
              .borderRadius(28)
              .backgroundColor(this.getTheme().brandSoft)

              Text('尚未配置 WebDAV 服务器')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.getTheme().textPrimary)
              Text('支持坚果云、Nextcloud、Alist、Cloudflare Workers WebDAV 等，连接后将自动显示历史 .json.gz 与 3.x .txt 备份。')
                .fontSize(12.5)
                .fontColor(this.getTheme().textSecondary)
                .textAlign(TextAlign.Center)
              Button('添加 WebDAV 服务器')
                .height(42)
                .padding({ left: 24, right: 24 })
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
                .backgroundColor(this.getTheme().brandPrimary)
                .borderRadius(21)
                .margin({ top: 4 })
                .onClick(() => {
                  this.openAddProfileModal();
                })
            }
            .width('100%')
            .padding({ left: 24, right: 24, top: 28, bottom: 28 })
            .backgroundColor(this.getTheme().bgCard)
            .borderRadius(24)
            .shadow({ radius: 12, color: this.getTheme().pillShadow, offsetX: 0, offsetY: 3 })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 16, right: 16, bottom: 40 })
        } else if (this.loading && this.entries.length === 0) {
          Column({ space: 10 }) {
            LoadingProgress().width(34).height(34).color(this.getTheme().brandPrimary)
            Text('正在获取云端备份列表...').fontSize(13).fontColor(this.getTheme().textSecondary)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.errorMessage) {
          Column() {
            Column({ space: 12 }) {
              Text('加载云端文件失败')
                .fontSize(15.5)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.getTheme().liveBadgeBg)
              Text(this.errorMessage)
                .fontSize(12.5)
                .fontColor(this.getTheme().textSecondary)
                .textAlign(TextAlign.Center)
              Row({ space: 10 }) {
                Button('重试')
                  .height(38)
                  .padding({ left: 22, right: 22 })
                  .fontSize(13)
                  .fontColor('#FFFFFF')
                  .backgroundColor(this.getTheme().brandPrimary)
                  .borderRadius(19)
                  .onClick(() => {
                    void this.loadCurrentDirectory();
                  })
                Button('检查配置')
                  .height(38)
                  .padding({ left: 18, right: 18 })
                  .fontSize(13)
                  .fontColor(this.getTheme().textPrimary)
                  .backgroundColor(this.getTheme().bgElevated)
                  .borderRadius(19)
                  .onClick(() => {
                    if (this.currentProfile) {
                      this.openEditProfileModal(this.currentProfile);
                    }
                  })
              }
            }
            .width('100%')
            .padding(24)
            .backgroundColor(this.getTheme().bgCard)
            .borderRadius(22)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 16, right: 16, bottom: 40 })
        } else if (this.entries.length === 0) {
          Column() {
            Column({ space: 8 }) {
              Text('当前目录暂无文件')
                .fontSize(14.5)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.getTheme().textPrimary)
              Text('点击上方「备份到当前目录」可立即生成 .json.gz 备份')
                .fontSize(12)
                .fontColor(this.getTheme().textSecondary)
            }
            .width('100%')
            .padding(26)
            .backgroundColor(this.getTheme().bgCard)
            .borderRadius(22)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 16, right: 16, bottom: 40 })
        } else {
          Scroll() {
            Column() {
              ForEach(this.entries, (entry: WebDavEntry, idx: number) => {
                if (idx > 0) {
                  Divider().color(this.getTheme().borderSubtle).margin({ left: 66, right: 16 })
                }
                Row({ space: 12 }) {
                  Stack() {
                    SymbolGlyph(entry.isDir ? $r('sys.symbol.folder_fill') : $r('sys.symbol.doc_text'))
                      .fontSize(19)
                      .fontColor([entry.isDir ? this.getTheme().warning : this.getTheme().brandPrimary])
                  }
                  .width(40)
                  .height(40)
                  .borderRadius(13)
                  .backgroundColor(entry.isDir ? '#1FED6F21' : this.getTheme().brandSoft)

                  Column({ space: 4 }) {
                    Text(entry.name)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.getTheme().textPrimary)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })

                    Row({ space: 6 }) {
                      Text(this.formatEntrySubtitle(entry))
                        .fontSize(11.5)
                        .fontColor(this.getTheme().textSecondary)
                      if (!entry.isDir && this.fileBadgeLabel(entry.name).length > 0) {
                        Text(this.fileBadgeLabel(entry.name))
                          .fontSize(10)
                          .fontColor(this.getTheme().textSecondary)
                          .backgroundColor(this.getTheme().bgElevated)
                          .padding({ left: 6, right: 6, top: 1.5, bottom: 1.5 })
                          .borderRadius(6)
                      }
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Stack() {
                    SymbolGlyph(entry.isDir ? $r('sys.symbol.chevron_right') : $r('sys.symbol.dot_grid_1x2'))
                      .fontSize(15)
                      .fontColor([this.getTheme().textMuted])
                  }
                  .width(32)
                  .height(34)
                  .onClick(() => {
                    if (entry.isDir) {
                      this.enterDirectory(entry.path);
                    } else {
                      this.selectedEntry = entry;
                      this.activeOverlay = 'fileActions';
                    }
                  })
                }
                .width('100%')
                .padding({ left: 14, right: 10, top: 13, bottom: 13 })
                .onClick(() => {
                  if (entry.isDir) {
                    this.enterDirectory(entry.path);
                  } else if (isBackupFileName(entry.name)) {
                    void this.inspectBackupFile(entry);
                  } else {
                    this.selectedEntry = entry;
                    this.activeOverlay = 'fileActions';
                  }
                })
              }, (entry: WebDavEntry) => `${entry.isDir ? 'd' : 'f'}_${entry.path.join('/')}_${entry.modifiedMs}_${entry.size}`)
            }
            .width('100%')
            .backgroundColor(this.getTheme().bgCard)
            .borderRadius(20)
            .shadow({ radius: 12, color: this.getTheme().pillShadow, offsetX: 0, offsetY: 3 })
            .margin({ bottom: this.safeAreaBottom + 24 })
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 16, right: 16 })
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.getTheme().bgPage)

      if (this.toastMessage) {
        Text(this.toastMessage)
          .fontSize(12.5)
          .fontColor('#FFFFFF')
          .backgroundColor('#D91C1C1E')
          .padding({ left: 18, right: 18, top: 10, bottom: 10 })
          .borderRadius(20)
          .margin({ bottom: this.safeAreaBottom + 24, left: 20, right: 20 })
      }

      if (this.activeOverlay !== '') {
        this.overlaySheet()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private overlaySheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#6B000000')
        .onClick(() => {
          if (!this.formSaving) {
            this.activeOverlay = '';
          }
        })

      Scroll() {
        Column({ space: 12 }) {
          Row().width(40).height(4).borderRadius(2).backgroundColor(this.getTheme().borderSubtle)

          if (this.activeOverlay === 'profiles') {
            Row() {
              Text('WebDAV 服务器配置')
                .fontSize(17)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.getTheme().textPrimary)
                .layoutWeight(1)
              Button('+ 新建')
                .height(32)
                .fontSize(12.5)
                .fontColor('#FFFFFF')
                .backgroundColor(this.getTheme().brandPrimary)
                .borderRadius(16)
                .onClick(() => {
                  this.openAddProfileModal();
                })
            }.width('100%')

            if (this.profiles.length === 0) {
              Text('暂无已保存的 WebDAV 配置，点击右上角「+ 新建」添加。')
                .fontSize(12.5)
                .fontColor(this.getTheme().textSecondary)
                .padding({ top: 12, bottom: 12 })
            } else {
              ForEach(this.profiles, (p: WebDavProfile) => {
                Row({ space: 8 }) {
                  Column({ space: 3 }) {
                    Row({ space: 6 }) {
                      Text(p.name)
                        .fontSize(14.5)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.getTheme().textPrimary)
                      if (this.currentProfile && this.currentProfile.id === p.id) {
                        Text('当前')
                          .fontSize(10.5)
                          .fontColor(this.getTheme().brandPrimary)
                          .backgroundColor(this.getTheme().brandSoft)
                          .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                          .borderRadius(8)
                      }
                    }
                    Text(p.serverUrl)
                      .fontSize(11.5)
                      .fontColor(this.getTheme().textMuted)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  .onClick(() => {
                    void this.selectProfile(p);
                  })

                  Text('编辑')
                    .fontSize(12.5)
                    .fontColor(this.getTheme().brandPrimary)
                    .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                    .onClick(() => {
                      this.openEditProfileModal(p);
                    })

                  Text('删除')
                    .fontSize(12.5)
                    .fontColor(this.getTheme().liveBadgeBg)
                    .padding({ left: 6, right: 6, top: 6, bottom: 6 })
                    .onClick(() => {
                      void this.deleteProfile(p);
                    })
                }
                .width('100%')
                .padding(14)
                .backgroundColor(this.getTheme().bgCard)
                .borderRadius(16)
              }, (p: WebDavProfile) => `${p.id}_${p.name}_${p.serverUrl}`)
            }
          } else if (this.activeOverlay === 'editProfile') {
            Text(this.editProfileId ? '编辑 WebDAV 服务器' : '添加 WebDAV 服务器')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.getTheme().textPrimary)
              .width('100%')

            TextInput({ text: this.formName, placeholder: '配置名称（如 cf / 坚果云）' })
              .height(44).fontSize(13.5).backgroundColor(this.getTheme().bgCard).borderRadius(16)
              .onChange((v: string) => {
                this.formName = v;
              })

            TextInput({ text: this.formUrl, placeholder: 'WebDAV 地址（如 https://dav.example.com/dav）' })
              .height(44).fontSize(13.5).backgroundColor(this.getTheme().bgCard).borderRadius(16)
              .onChange((v: string) => {
                this.formUrl = v;
              })

            TextInput({ text: this.formUser, placeholder: '用户名 / 邮箱（无认证可留空）' })
              .height(44).fontSize(13.5).backgroundColor(this.getTheme().bgCard).borderRadius(16)
              .onChange((v: string) => {
                this.formUser = v;
              })

            TextInput({ text: this.formPass, placeholder: '密码 / 应用密码' })
              .type(InputType.Password)
              .height(44).fontSize(13.5).backgroundColor(this.getTheme().bgCard).borderRadius(16)
              .onChange((v: string) => {
                this.formPass = v;
              })

            if (this.formError) {
              Text(this.formError)
                .fontSize(12)
                .fontColor(this.getTheme().liveBadgeBg)
                .width('100%')
            }

            Row({ space: 10 }) {
              Button('直接保存')
                .layoutWeight(1)
                .height(42)
                .fontSize(13.5)
                .fontColor(this.getTheme().textPrimary)
                .backgroundColor(this.getTheme().bgCard)
                .borderRadius(21)
                .enabled(!this.formSaving)
                .onClick(() => {
                  void this.saveProfileWithoutTest();
                })

              Button(this.formSaving ? '正在连接...' : '测试并连接')
                .layoutWeight(1.4)
                .height(42)
                .fontSize(13.5)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
                .backgroundColor(this.getTheme().brandPrimary)
                .borderRadius(21)
                .enabled(!this.formSaving)
                .onClick(() => {
                  void this.saveAndConnectProfile();
                })
            }.width('100%')
          } else if (this.activeOverlay === 'moreMenu') {
            Text('更多操作')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.getTheme().textPrimary)
              .width('100%')

            Button('仅备份关注列表到当前目录')
              .width('100%').height(44).fontSize(14).fontColor(this.getTheme().textPrimary).backgroundColor(this.getTheme().bgCard).borderRadius(16)
              .onClick(() => {
                void this.uploadBackup('follows');
              })

            Button('在当前目录新建文件夹')
              .width('100%').height(44).fontSize(14).fontColor(this.getTheme().textPrimary).backgroundColor(this.getTheme().bgCard).borderRadius(16)
              .onClick(() => {
                this.newFolderName = '';
                this.activeOverlay = 'newFolder';
              })

            Button('管理 / 切换 WebDAV 服务器')
              .width('100%').height(44).fontSize(14).fontColor(this.getTheme().brandPrimary).backgroundColor(this.getTheme().brandSoft).borderRadius(16)
              .onClick(() => {
                this.activeOverlay = 'profiles';
              })
          } else if (this.activeOverlay === 'newFolder') {
            Text('新建云端文件夹')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.getTheme().textPrimary)
              .width('100%')
            TextInput({ text: this.newFolderName, placeholder: '输入文件夹名称，如 PureLive' })
              .height(44).fontSize(13.5).backgroundColor(this.getTheme().bgCard).borderRadius(16)
              .onChange((v: string) => {
                this.newFolderName = v;
              })
            Button('创建文件夹')
              .width('100%').height(42).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#FFFFFF').backgroundColor(this.getTheme().brandPrimary).borderRadius(21)
              .onClick(() => {
                void this.submitCreateFolder();
              })
          } else if (this.activeOverlay === 'fileActions' && this.selectedEntry) {
            Text(this.selectedEntry.name)
              .fontSize(14.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.getTheme().textPrimary)
              .width('100%')
              .maxLines(2)

            if (isBackupFileName(this.selectedEntry.name)) {
              Button('预览并恢复此备份')
                .width('100%').height(44).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#FFFFFF').backgroundColor(this.getTheme().brandPrimary).borderRadius(22)
                .onClick(() => {
                  if (this.selectedEntry) {
                    void this.inspectBackupFile(this.selectedEntry);
                  }
                })
            }

            Button('删除云端文件')
              .width('100%').height(44).fontSize(14).fontColor(this.getTheme().liveBadgeBg).backgroundColor(this.getTheme().bgCard).borderRadius(22)
              .onClick(() => {
                if (this.selectedEntry) {
                  void this.deleteRemoteEntry(this.selectedEntry);
                }
              })
          } else if (this.activeOverlay === 'restorePreview' && this.previewBackup) {
            Row({ space: 8 }) {
              Text('恢复云端备份')
                .fontSize(17)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.getTheme().textPrimary)
                .layoutWeight(1)
              Text(this.backupFormatLabel(this.previewBackup))
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.getTheme().brandPrimary)
                .backgroundColor(this.getTheme().brandSoft)
                .padding({ left: 9, right: 9, top: 3, bottom: 3 })
                .borderRadius(10)
            }.width('100%')

            Text(this.previewFileName)
              .fontSize(12)
              .fontColor(this.getTheme().textMuted)
              .width('100%')

            Column({ space: 6 }) {
              Text(`解析到 ${this.previewBackup.follows.length} 个关注主播`)
                .fontSize(13.5).fontWeight(FontWeight.Medium).fontColor(this.getTheme().textPrimary)
              Text(this.previewStreamerNames(this.previewBackup))
                .fontSize(12.5).fontColor(this.getTheme().textSecondary)
              Text(`包含 ${this.previewBackup.tags.length} 个关注分组 · ${this.previewBackup.history.length} 条历史 · ${this.previewBackup.shieldKeywords.length} 条屏蔽词`)
                .fontSize(11.5).fontColor(this.getTheme().textMuted)
              if (this.previewBackup.unsupportedFollowCount > 0) {
                Text(`注：${this.previewBackup.unsupportedFollowCount} 个暂未适配平台的房间将自动跳过`)
                  .fontSize(11).fontColor(this.getTheme().textMuted)
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(14)
            .backgroundColor(this.getTheme().bgCard)
            .borderRadius(18)

            Button('合并恢复全部数据（推荐）')
              .width('100%').height(44).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#FFFFFF').backgroundColor(this.getTheme().brandPrimary).borderRadius(22)
              .onClick(() => {
                void this.executeRestore('merge', false);
              })

            Row({ space: 10 }) {
              Button('仅合并关注')
                .layoutWeight(1).height(40).fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.getTheme().brandPrimary).backgroundColor(this.getTheme().brandSoft).borderRadius(20)
                .onClick(() => {
                  void this.executeRestore('merge', true);
                })
              Button('覆盖恢复')
                .layoutWeight(1).height(40).fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.getTheme().liveBadgeBg).backgroundColor(this.getTheme().bgCard).borderRadius(20)
                .onClick(() => {
                  void this.executeRestore('replace', false);
                })
            }.width('100%')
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
}
