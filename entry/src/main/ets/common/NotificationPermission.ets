import { common } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';

/** 授权结果写入系统状态库有延迟：短暂轮询，避免刚点“允许”就立刻排期被判成未开启。 */
async function waitNotificationEnabled(timeoutMs: number): Promise<boolean> {
  if (notificationManager.isNotificationEnabledSync()) {
    return true;
  }
  const deadline: number = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    await new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, 100);
    });
    if (notificationManager.isNotificationEnabledSync()) {
      return true;
    }
  }
  return false;
}

/**
 * 确保系统通知授权真正写入系统通知服务状态库。
 *
 * API 12 之后 `requestEnableNotification` 是唯一入口：设置页显示“开”不代表
 * 状态库是“开”。流程：已授权直接返回；否则弹一次系统授权；仍不可用
 * （拒绝过 / 勾了不再询问）就打开本应用的通知设置页，交给用户手动开启。
 */
export async function ensureNotificationEnabled(context: common.UIAbilityContext): Promise<boolean> {
  if (await waitNotificationEnabled(0)) {
    return true;
  }
  try {
    await notificationManager.requestEnableNotification(context);
  } catch (_) {
  }
  if (await waitNotificationEnabled(1200)) {
    return true;
  }
  try {
    await notificationManager.openNotificationSettings(context);
  } catch (_) {
  }
  return await waitNotificationEnabled(1200);
}
