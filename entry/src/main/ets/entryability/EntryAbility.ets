import UIAbility from '@ohos.app.ability.UIAbility';
import window from '@ohos.window';
import { AbilityConstant, Configuration, ConfigurationConstant, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ThemeManager } from '../common/Theme';
import { LocalStoreService } from '../core/store/LocalStoreService';
import { ThemeMode } from '../model/LiveModels';

export default class EntryAbility extends UIAbility {
  onCreate(_want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    AppStorage.setOrCreate('abilityContext', this.context);
    AppStorage.setOrCreate('safeAreaTop', 38);
    AppStorage.setOrCreate('safeAreaBottom', 16);
    AppStorage.setOrCreate('windowWidthVp', 390);
    AppStorage.setOrCreate('windowHeightVp', 844);
    AppStorage.setOrCreate<ThemeMode>('appThemeMode', 'auto');
    AppStorage.setOrCreate('followVersion', 0);
    AppStorage.setOrCreate('historyVersion', 0);
    AppStorage.setOrCreate('iptvVersion', 0);
    AppStorage.setOrCreate('settingsVersion', 0);
    AppStorage.setOrCreate('recordVersion', 0);
    AppStorage.setOrCreate('pendingSwitchTab', -1);

    this.syncSystemConfiguration(this.context?.config);
    void LocalStoreService.getInstance().ensureInitialized(this.context).then(() => {
      const settings = LocalStoreService.getInstance().getSettings();
      AppStorage.setOrCreate<ThemeMode>('appThemeMode', settings.themeMode);
      const sysMode = AppStorage.get<number>('systemColorMode') ??
        ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
      ThemeManager.applySystemBars(settings.themeMode, sysMode);
    });
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    AppStorage.setOrCreate('mainWindowStage', windowStage);

    windowStage.loadContent('pages/Index', (err: BusinessError) => {
      if (err.code) {
        return;
      }
      this.setupWindowMetrics(windowStage);
      const settings = LocalStoreService.getInstance().getSettings();
      const sysMode = AppStorage.get<number>('systemColorMode') ??
        ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
      ThemeManager.applySystemBars(settings.themeMode, sysMode);
    });
  }

  onConfigurationUpdate(config: Configuration): void {
    this.syncSystemConfiguration(config);
    const settings = LocalStoreService.getInstance().getSettings();
    const sysMode = AppStorage.get<number>('systemColorMode') ??
      ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    ThemeManager.applySystemBars(settings.themeMode, sysMode);
  }

  private syncSystemConfiguration(config: Configuration | undefined): void {
    AppStorage.setOrCreate(
      'systemColorMode',
      config?.colorMode ?? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
    );
  }

  private setupWindowMetrics(windowStage: window.WindowStage): void {
    try {
      const mainWin = windowStage.getMainWindowSync();
      void mainWin.setWindowLayoutFullScreen(true);
      const uiContext = mainWin.getUIContext();

      const updateMetrics = (): void => {
        try {
          const props = mainWin.getWindowProperties();
          const widthVp = uiContext.px2vp(props.windowRect.width);
          const heightVp = uiContext.px2vp(props.windowRect.height);
          if (widthVp > 0) {
            AppStorage.setOrCreate('windowWidthVp', widthVp);
          }
          if (heightVp > 0) {
            AppStorage.setOrCreate('windowHeightVp', heightVp);
          }
          const sysArea = mainWin.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
          const navArea = mainWin.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
          const topVp = uiContext.px2vp(sysArea.topRect.height);
          const bottomVp = Math.max(
            uiContext.px2vp(sysArea.bottomRect.height),
            uiContext.px2vp(navArea.bottomRect.height)
          );
          AppStorage.setOrCreate('safeAreaTop', topVp > 0 ? topVp : 0);
          AppStorage.setOrCreate('safeAreaBottom', bottomVp > 0 ? bottomVp : 0);
        } catch (_e) {
          // ignore
        }
      };

      updateMetrics();
      mainWin.on('windowSizeChange', () => {
        updateMetrics();
      });
      mainWin.on('avoidAreaChange', () => {
        updateMetrics();
      });
    } catch (_e) {
      // ignore
    }
  }
}
