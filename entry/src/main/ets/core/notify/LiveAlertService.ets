import { notificationManager } from '@kit.NotificationKit';
import { FollowRecord, getSiteMeta } from '../../model/LiveModels';

let alertIdCounter: number = 9000;

/**
 * HarmonyOS system notification helper for streamer live-start alerts (开播提醒).
 */
export class LiveAlertService {
  static async notifyLiveStarted(rec: FollowRecord): Promise<void> {
    try {
      const enabled = await notificationManager.isNotificationEnabled();
      if (!enabled) {
        return;
      }
      const siteName = getSiteMeta(rec.siteId).shortName;
      const req: notificationManager.NotificationRequest = {
        id: ++alertIdCounter,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: `[${siteName}] ${rec.userName} 开播啦`,
            text: rec.title || '点击进入直播间观看',
            additionalText: '纯粹直播 · 开播提醒'
          }
        }
      };
      await notificationManager.publish(req);
    } catch (_e) {
      // ignore if user denied notification permission
    }
  }
}
