import router from '@ohos.router';
import { webview } from '@kit.ArkWeb';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { PureThemeTokens, ThemeManager } from '../common/Theme';
import { LocalStoreService } from '../core/store/LocalStoreService';
import { SiteId, ThemeMode } from '../model/LiveModels';

export interface WebLoginParams {
  siteId: SiteId;
  siteName: string;
  loginUrl: string;
  cookieUrl: string;
}

/**
 * In-app ArkWeb platform official login page (matching PureLive v5.3+ web login).
 * Captures authenticated cookies directly from HarmonyOS WebCookieManager.
 */
@Entry
@Component
struct WebLoginPage {
  @StorageProp('safeAreaTop') safeAreaTop: number = 38;
  @StorageProp('safeAreaBottom') safeAreaBottom: number = 16;
  @StorageProp('appThemeMode') appThemeMode: ThemeMode = 'auto';
  @StorageProp('systemColorMode') systemColorMode: number = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;

  @State siteId: SiteId = 'bilibili';
  @State siteName: string = '哔哩哔哩';
  @State loginUrl: string = 'https://passport.bilibili.com/h5-app/passport/login';
  @State cookieUrl: string = 'https://live.bilibili.com';
  @State statusTip: string = '请完成官方页面登录后点击右上角「保存登录态」';
  @State loadingProgress: number = 0;

  private readonly webController: webview.WebviewController = new webview.WebviewController();

  private getTheme(): PureThemeTokens {
    return ThemeManager.resolve(this.appThemeMode, this.systemColorMode);
  }

  aboutToAppear(): void {
    const params = router.getParams() as WebLoginParams | undefined;
    if (params) {
      this.siteId = params.siteId;
      this.siteName = params.siteName;
      this.loginUrl = params.loginUrl;
      this.cookieUrl = params.cookieUrl;
    }
  }

  private async captureAndSaveCookie(): Promise<void> {
    try {
      const cookieMain = webview.WebCookieManager.fetchCookieSync(this.cookieUrl) || '';
      const cookieLogin = webview.WebCookieManager.fetchCookieSync(this.loginUrl) || '';
      const combined = cookieMain.length >= cookieLogin.length ? cookieMain : cookieLogin;
      if (!combined || combined.trim().length < 8) {
        this.statusTip = '未检测到有效 Cookie，请确认已完成登录';
        return;
      }
      await LocalStoreService.getInstance().setSiteCookie(this.siteId, combined.trim());
      this.statusTip = `${this.siteName} 登录态已保存！`;
      setTimeout(() => {
        router.back();
      }, 600);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      this.statusTip = `获取 Cookie 失败: ${msg}`;
    }
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Text('←')
          .width(36)
          .height(36)
          .textAlign(TextAlign.Center)
          .fontSize(20)
          .fontColor(this.getTheme().textPrimary)
          .onClick(() => {
            router.back();
          })

        Text(`${this.siteName} 官方登录`)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.getTheme().textPrimary)
          .layoutWeight(1)

        Button('保存登录态')
          .height(34)
          .fontSize(12)
          .fontColor('#FFFFFF')
          .backgroundColor(this.getTheme().brandPrimary)
          .borderRadius(17)
          .onClick(() => {
            void this.captureAndSaveCookie();
          })
      }
      .width('100%')
      .padding({ left: 10, right: 14, top: this.safeAreaTop + 6, bottom: 8 })
      .backgroundColor(this.getTheme().bgCard)

      if (this.loadingProgress > 0 && this.loadingProgress < 100) {
        Progress({ value: this.loadingProgress, total: 100, type: ProgressType.Linear })
          .width('100%')
          .height(2)
          .color(this.getTheme().brandPrimary)
      }

      Text(this.statusTip)
        .fontSize(11)
        .fontColor(this.getTheme().brandPrimary)
        .width('100%')
        .padding({ left: 14, right: 14, top: 6, bottom: 6 })
        .backgroundColor(this.getTheme().brandSoft)

      Web({ src: this.loginUrl, controller: this.webController })
        .domStorageAccess(true)
        .javaScriptAccess(true)
        .databaseAccess(true)
        .mixedMode(MixedMode.Compatible)
        .onProgressChange((event) => {
          if (event) {
            this.loadingProgress = event.newProgress;
          }
        })
        .layoutWeight(1)
        .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.getTheme().bgPage)
  }
}
