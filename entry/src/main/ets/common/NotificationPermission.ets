import { common } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';

/**
 * 确保系统通知授权真正写入系统通知服务状态库。
 *
 * API 12 之后 `requestEnableNotification` 是唯一入口：设置页显示“开”不代表
 * 状态库是“开”。流程：已授权直接返回；否则弹一次系统授权；仍不可用
 * （拒绝过 / 勾了不再询问）就打开本应用的通知设置页，交给用户手动开启。
 */
export async function ensureNotificationEnabled(context: common.UIAbilityContext): Promise<boolean> {
  if (notificationManager.isNotificationEnabledSync()) {
    return true;
  }
  try {
    await notificationManager.requestEnableNotification(context);
  } catch (_) {
  }
  if (notificationManager.isNotificationEnabledSync()) {
    return true;
  }
  try {
    await notificationManager.openNotificationSettings(context);
  } catch (_) {
  }
  return false;
}
