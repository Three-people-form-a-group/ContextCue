import { describe, it, expect } from '@ohos/hypium';
import { PredictionChecklistStore } from '../../main/ets/prediction/repository/PredictionChecklistStore';
import { InMemoryPredictionStorage } from './InMemoryPredictionStorage';

export default function predictionChecklistTest() {
  describe('predictionChecklistTest', () => {
    it('stores and reads a per-scene checklist', 0, async () => {
      const store = new PredictionChecklistStore(new InMemoryPredictionStorage('checklist.json'));
      await store.put('lab-1', ['电脑', '实验记录本', '门禁卡']);
      expect(await store.find('lab-1').then((items) => items.join(',')))
        .assertEqual('电脑,实验记录本,门禁卡');
      expect((await store.find('other')).length).assertEqual(0);
    });

    it('normalizes items: trims, drops empties, dedupes, and overwrites', 0, async () => {
      const store = new PredictionChecklistStore(new InMemoryPredictionStorage('checklist.json'));
      await store.put('lab-1', [' 电脑 ', '电脑', '', ' 记录本']);
      expect(await store.find('lab-1').then((items) => items.join(','))).assertEqual('电脑,记录本');
      await store.put('lab-1', ['充电宝']);
      expect(await store.find('lab-1').then((items) => items.join(','))).assertEqual('充电宝');
    });

    it('rejects an empty scene id and removes checklists on demand', 0, async () => {
      const store = new PredictionChecklistStore(new InMemoryPredictionStorage('checklist.json'));
      let rejected = false;
      try {
        await store.put('   ', ['电脑']);
      } catch (_) {
        rejected = true;
      }
      expect(rejected).assertTrue();
      await store.put('lab-1', ['电脑']);
      expect(await store.remove('lab-1')).assertTrue();
      expect(await store.remove('lab-1')).assertFalse();
      expect((await store.find('lab-1')).length).assertEqual(0);
    });

    it('clearAll removes every scene checklist', 0, async () => {
      const store = new PredictionChecklistStore(new InMemoryPredictionStorage('checklist.json'));
      await store.put('lab-1', ['电脑']);
      await store.put('gym-1', ['毛巾', '水杯']);
      await store.clearAll();
      expect((await store.find('lab-1')).length).assertEqual(0);
      expect((await store.find('gym-1')).length).assertEqual(0);
    });
  });
}
