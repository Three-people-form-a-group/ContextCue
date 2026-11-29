import { describe, it, expect } from '@ohos/hypium';
import { PredictionPref } from '../../main/ets/prediction/PredictionPref';
import { PREDICTION_DAILY_LIMIT, PREDICTION_COOLDOWN_MS, PREDICTION_EXPIRE_MS,
  PREDICTION_MIN_RATE, PREDICTION_MIN_SAMPLES } from '../../main/ets/prediction/PredictionPolicy';

/**
 * 总开关的合同（确认稿 §6/§8）：默认关闭——新用户不看说明不会看到任何建议卡片。
 * load/save 需要 Ability 上下文（preferences），在组合根接线后由真机验收覆盖；
 * 本地单测锁定的是"未载入时的默认值"与参数表的初始值。
 */
export default function predictionPrefTest() {
  describe('predictionPrefTest', () => {
    it('starts disabled before any preferences load', 0, async () => {
      expect(PredictionPref.enabled()).assertFalse();
    });

    it('keeps the confirmed gate parameters from the requirement doc', 0, async () => {
      expect(PREDICTION_DAILY_LIMIT).assertEqual(3);
      expect(PREDICTION_COOLDOWN_MS).assertEqual(7 * 86400000);
      expect(PREDICTION_MIN_SAMPLES).assertEqual(3);
      expect(PREDICTION_MIN_RATE).assertEqual(0.6);
      expect(PREDICTION_EXPIRE_MS).assertEqual(48 * 3600000);
    });
  });
}
