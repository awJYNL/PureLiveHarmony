import { PiPWindow } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';

export interface PiPActionCallbacks {
  onStateChange?: (active: boolean) => void;
  onPlay?: () => void;
  onPause?: () => void;
}

/**
 * HarmonyOS NEXT native Picture-in-Picture (PiPWindow) helper for live video playback.
 */
export class PiPControllerHelper {
  private controller: PiPWindow.PiPController | null = null;
  private active: boolean = false;
  private callbacks: PiPActionCallbacks = {};

  static isSupported(): boolean {
    try {
      return PiPWindow.isPiPEnabled();
    } catch (_e) {
      return false;
    }
  }

  async init(
    context: common.UIAbilityContext | undefined,
    xComponentController: XComponentController,
    autoStartOnBackground: boolean,
    callbacks: PiPActionCallbacks
  ): Promise<boolean> {
    this.callbacks = callbacks;
    if (!context || !PiPControllerHelper.isSupported()) {
      return false;
    }
    try {
      if (!this.controller) {
        const config: PiPWindow.PiPConfiguration = {
          context: context,
          componentController: xComponentController,
          templateType: PiPWindow.PiPTemplateType.VIDEO_LIVE,
          contentWidth: 1280,
          contentHeight: 720
        };
        this.controller = await PiPWindow.create(config);
        this.controller.on('stateChange', (state: PiPWindow.PiPState, _reason: string) => {
          if (state === PiPWindow.PiPState.STARTED) {
            this.active = true;
            this.callbacks.onStateChange?.(true);
          } else if (
            state === PiPWindow.PiPState.STOPPED ||
            state === PiPWindow.PiPState.ERROR ||
            state === PiPWindow.PiPState.ABOUT_TO_RESTORE
          ) {
            this.active = false;
            this.callbacks.onStateChange?.(false);
          }
        });
        this.controller.on('controlPanelActionEvent', (event: PiPWindow.PiPActionEventType, status?: number) => {
          if (event === 'playbackStateChanged') {
            if (status === 1) {
              this.callbacks.onPlay?.();
            } else {
              this.callbacks.onPause?.();
            }
          }
        });
      }
      this.controller.setAutoStartEnabled(autoStartOnBackground);
      return true;
    } catch (_e) {
      return false;
    }
  }

  updateVideoSize(width: number, height: number): void {
    if (!this.controller || width <= 0 || height <= 0) {
      return;
    }
    try {
      this.controller.updateContentSize(Math.round(width), Math.round(height));
    } catch (_e) {
      // ignore
    }
  }

  async start(): Promise<boolean> {
    if (!this.controller) {
      return false;
    }
    try {
      await this.controller.startPiP();
      this.active = true;
      return true;
    } catch (_e) {
      return false;
    }
  }

  async stop(): Promise<void> {
    if (!this.controller || !this.active) {
      return;
    }
    try {
      await this.controller.stopPiP();
    } catch (_e) {
      // ignore
    }
    this.active = false;
  }

  isActive(): boolean {
    return this.active;
  }

  destroy(): void {
    const ctrl = this.controller;
    this.controller = null;
    this.active = false;
    if (ctrl) {
      try {
        ctrl.setAutoStartEnabled(false);
        ctrl.off('stateChange');
        ctrl.off('controlPanelActionEvent');
      } catch (_e) {
        // ignore
      }
    }
  }
}
