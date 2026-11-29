import { preferences } from '@kit.ArkData';
import { PREDICTION_SWITCH_DEFAULT } from './PredictionPolicy';

/**
 * AI 预测总开关（确认稿 §6/§8）。
 *
 * 与 NotifyPref 同款模式：静态内存镜像 + preferences 持久化。
 * 与系统通知权限不同——这个开关完全由用户在应用内控制，
 * 关闭时停止一切计算和日志记录（确认稿 §8），并提供"清空全部建议数据"入口。
 * 默认关闭：新用户不看说明不会看到任何建议卡片。
 */
export class PredictionPref {
  private static readonly STORE_NAME: string = 'contextcue_ui';
  private static readonly KEY: string = 'predictionEnabled';
  private static current: boolean = PREDICTION_SWITCH_DEFAULT;

  static enabled(): boolean {
    return PredictionPref.current;
  }

  static async load(context: Context): Promise<void> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, PredictionPref.STORE_NAME);
      PredictionPref.current = await store.get(PredictionPref.KEY, PREDICTION_SWITCH_DEFAULT) as boolean;
    } catch (_) {
    }
  }

  static loadSync(context: Context): void {
    try {
      const store: preferences.Preferences = preferences.getPreferencesSync(context, {
        name: PredictionPref.STORE_NAME
      });
      PredictionPref.current = store.getSync(PredictionPref.KEY, PREDICTION_SWITCH_DEFAULT) as boolean;
    } catch (_) {
    }
  }

  /** 只更新内存镜像（无 Ability 上下文时使用；持久化随下次 save 落盘）。 */
  static setCurrent(value: boolean): void {
    PredictionPref.current = value;
  }

  static async save(context: Context, value: boolean): Promise<void> {
    PredictionPref.setCurrent(value);
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, PredictionPref.STORE_NAME);
      await store.put(PredictionPref.KEY, value);
      await store.flush();
    } catch (_) {
    }
  }
}
