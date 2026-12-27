import window from '@ohos.window';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { ThemeMode } from '../model/LiveModels';

export interface PureThemeTokens {
  isDark: boolean;
  isOled: boolean;
  bgPage: string;
  bgCard: string;
  bgElevated: string;
  bgInput: string;
  bgSheet: string;
  bgOverlay: string;
  borderSubtle: string;
  brandPrimary: string;
  brandSoft: string;
  brandOnSolid: string;
  textPrimary: string;
  textSecondary: string;
  textMuted: string;
  liveBadgeBg: string;
  liveBadgeText: string;
  offlineBadgeBg: string;
  offlineBadgeText: string;
  success: string;
  warning: string;
  tabBarBg: string;
  pillShadow: string;
}

/**
 * HarmonyOS NEXT Minimalist Design Language Palette
 * Light: #F1F3F5 mist canvas + borderless #FFFFFF 20vp cards + #0A59F7 HarmonyOS Blue
 */
export const LIGHT_THEME: PureThemeTokens = {
  isDark: false,
  isOled: false,
  bgPage: '#F1F3F5',
  bgCard: '#FFFFFF',
  bgElevated: '#0C000000',
  bgInput: '#0A000000',
  bgSheet: '#F6F7F9',
  bgOverlay: '#6B000000',
  borderSubtle: '#0F000000',
  brandPrimary: '#0A59F7',
  brandSoft: '#1C0A59F7',
  brandOnSolid: '#FFFFFF',
  textPrimary: '#E6000000',
  textSecondary: '#99000000',
  textMuted: '#61000000',
  liveBadgeBg: '#E84026',
  liveBadgeText: '#FFFFFF',
  offlineBadgeBg: '#94A3B8',
  offlineBadgeText: '#FFFFFF',
  success: '#64BB5C',
  warning: '#ED6F21',
  tabBarBg: '#D4FFFFFF',
  pillShadow: '#14000000'
};

/**
 * HarmonyOS NEXT Dark Palette: pure black canvas + #1C1C1E cards + #317AF7 luminous blue
 */
export const DARK_THEATER_THEME: PureThemeTokens = {
  isDark: true,
  isOled: false,
  bgPage: '#000000',
  bgCard: '#1C1C1E',
  bgElevated: '#14FFFFFF',
  bgInput: '#17FFFFFF',
  bgSheet: '#161618',
  bgOverlay: '#80000000',
  borderSubtle: '#17FFFFFF',
  brandPrimary: '#317AF7',
  brandSoft: '#33317AF7',
  brandOnSolid: '#FFFFFF',
  textPrimary: '#EBFFFFFF',
  textSecondary: '#9EFFFFFF',
  textMuted: '#61FFFFFF',
  liveBadgeBg: '#D94838',
  liveBadgeText: '#FFFFFF',
  offlineBadgeBg: '#475569',
  offlineBadgeText: '#E2E8F0',
  success: '#5BB054',
  warning: '#E87D36',
  tabBarBg: '#D4222226',
  pillShadow: '#59000000'
};

export const OLED_DARK_THEME: PureThemeTokens = {
  isDark: true,
  isOled: true,
  bgPage: '#000000',
  bgCard: '#141416',
  bgElevated: '#12FFFFFF',
  bgInput: '#15FFFFFF',
  bgSheet: '#121214',
  bgOverlay: '#8C000000',
  borderSubtle: '#14FFFFFF',
  brandPrimary: '#317AF7',
  brandSoft: '#33317AF7',
  brandOnSolid: '#FFFFFF',
  textPrimary: '#F2FFFFFF',
  textSecondary: '#9EFFFFFF',
  textMuted: '#61FFFFFF',
  liveBadgeBg: '#D94838',
  liveBadgeText: '#FFFFFF',
  offlineBadgeBg: '#334155',
  offlineBadgeText: '#CBD5E1',
  success: '#5BB054',
  warning: '#E87D36',
  tabBarBg: '#D91A1A1E',
  pillShadow: '#66000000'
};

export class ThemeManager {
  static resolve(mode: ThemeMode, systemColorMode: number): PureThemeTokens {
    if (mode === 'light') {
      return LIGHT_THEME;
    }
    if (mode === 'dark') {
      return DARK_THEATER_THEME;
    }
    if (mode === 'oled') {
      return OLED_DARK_THEME;
    }
    const sysDark = systemColorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    return sysDark ? DARK_THEATER_THEME : LIGHT_THEME;
  }

  static applySystemBars(mode: ThemeMode, systemColorMode: number): void {
    const tokens = ThemeManager.resolve(mode, systemColorMode);
    const stage = AppStorage.get<window.WindowStage>('mainWindowStage');
    if (!stage) {
      return;
    }
    try {
      const mainWin = stage.getMainWindowSync();
      void mainWin.setWindowSystemBarProperties({
        statusBarColor: '#00000000',
        navigationBarColor: '#00000000',
        statusBarContentColor: tokens.isDark ? '#EBFFFFFF' : '#E6000000',
        navigationBarContentColor: tokens.isDark ? '#EBFFFFFF' : '#E6000000'
      });
    } catch (_e) {
      // ignore on unsupported previewer
    }
  }
}
