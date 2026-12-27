import { avSession } from '@kit.AVSessionKit';
import { common } from '@kit.AbilityKit';

export interface AvSessionControlCallbacks {
  onPlay?: () => void;
  onPause?: () => void;
  onStop?: () => void;
}

/**
 * Integrates live playback with HarmonyOS system AVSession (media control center & lock screen).
 */
export class AvSessionController {
  private session: avSession.AVSession | null = null;
  private callbacks: AvSessionControlCallbacks = {};

  async activate(
    context: common.UIAbilityContext | undefined,
    title: string,
    artist: string,
    coverUrl: string,
    callbacks: AvSessionControlCallbacks
  ): Promise<void> {
    this.callbacks = callbacks;
    if (!context) {
      return;
    }
    try {
      if (!this.session) {
        this.session = await avSession.createAVSession(context, 'PureLiveSession', 'video');
        this.session.on('play', () => {
          this.callbacks.onPlay?.();
        });
        this.session.on('pause', () => {
          this.callbacks.onPause?.();
        });
        this.session.on('stop', () => {
          this.callbacks.onStop?.();
        });
        await this.session.activate();
      }
      const metadata: avSession.AVMetadata = {
        assetId: `${artist}_${title}`.slice(0, 64),
        title: title || '纯粹直播',
        artist: artist || 'PureLive',
        mediaImage: coverUrl || undefined
      };
      await this.session.setAVMetadata(metadata);
      await this.updatePlaybackState(true);
    } catch (_e) {
      // AVSession may be unavailable in previewer/emulator
    }
  }

  async updatePlaybackState(isPlaying: boolean): Promise<void> {
    if (!this.session) {
      return;
    }
    try {
      const state: avSession.AVPlaybackState = {
        state: isPlaying
          ? avSession.PlaybackState.PLAYBACK_STATE_PLAY
          : avSession.PlaybackState.PLAYBACK_STATE_PAUSE
      };
      await this.session.setAVPlaybackState(state);
    } catch (_e) {
      // ignore
    }
  }

  async destroy(): Promise<void> {
    const s = this.session;
    this.session = null;
    if (s) {
      try {
        s.off('play');
        s.off('pause');
        s.off('stop');
        await s.deactivate();
        await s.destroy();
      } catch (_e) {
        // ignore
      }
    }
  }
}
