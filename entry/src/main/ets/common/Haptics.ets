import { vibrator } from '@kit.SensorServiceKit';

/**
 * 轻触觉反馈：8ms，用于完成、删除、到达边界和 Tab 切换。
 * 设备不支持或没有振动权限时静默失败，不影响主流程。
 */
export function hapticTap(): void {
  try {
    vibrator.startVibration(
      { type: 'time', duration: 8 },
      { id: 0, usage: 'touch' }
    ).catch(() => {
    });
  } catch (_) {
  }
}
