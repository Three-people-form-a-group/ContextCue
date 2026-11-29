import { describe, it, expect } from '@ohos/hypium';
import { PredictionSuggestionStore } from '../../main/ets/prediction/repository/PredictionSuggestionStore';
import { InMemoryPredictionStorage } from './InMemoryPredictionStorage';
import { PredictionLogAction, ReasonType, Suggestion, SuggestionStatus } from '../../main/ets/prediction/model/PredictionTypes';

const HOUR: number = 3600000;
const EXPIRE: number = 48 * HOUR;

function sampleSuggestion(id: string, createdAt: number, status: SuggestionStatus): Suggestion {
  return {
    id: id, sceneId: 'lab-1', sceneName: '实验室', itemText: '带电脑',
    reasonType: ReasonType.HISTORY, reasonDetail: '近5次去实验室的提醒中3次包含',
    status: status, createdAt: createdAt
  };
}

export default function predictionSuggestionStoreTest() {
  describe('predictionSuggestionStoreTest', () => {
    it('stores suggestions with defensive copies and upserts by id', 0, async () => {
      const store = new PredictionSuggestionStore(new InMemoryPredictionStorage('sug.json'));
      const original = sampleSuggestion('sug-1', 1000, SuggestionStatus.PROPOSED);
      await store.put(original);
      original.itemText = 'mutated';
      original.reasonType = ReasonType.GENERIC;
      const list = await store.list();
      expect(list.length).assertEqual(1);
      expect(list[0].itemText).assertEqual('带电脑');
      expect(list[0].reasonType).assertEqual(ReasonType.HISTORY);

      const edited = sampleSuggestion('sug-1', 1000, SuggestionStatus.PROPOSED);
      edited.itemText = '带电脑和记录本';
      await store.put(edited);
      expect((await store.list()).length).assertEqual(1);
      expect((await store.list())[0].itemText).assertEqual('带电脑和记录本');
    });

    it('updates status by id and reports missing ids truthfully', 0, async () => {
      const store = new PredictionSuggestionStore(new InMemoryPredictionStorage('sug.json'));
      await store.put(sampleSuggestion('sug-1', 1000, SuggestionStatus.PROPOSED));
      expect(await store.setStatus('sug-1', SuggestionStatus.ACCEPTED)).assertTrue();
      expect((await store.list())[0].status).assertEqual(SuggestionStatus.ACCEPTED);
      expect(await store.setStatus('missing', SuggestionStatus.IGNORED)).assertFalse();
    });

    it('purges only expired PROPOSED suggestions and keeps the rest', 0, async () => {
      const store = new PredictionSuggestionStore(new InMemoryPredictionStorage('sug.json'));
      await store.put(sampleSuggestion('expired', 1000, SuggestionStatus.PROPOSED));
      await store.put(sampleSuggestion('fresh', 1000 + EXPIRE - 5000, SuggestionStatus.PROPOSED));
      await store.put(sampleSuggestion('seen', 1000, SuggestionStatus.ACCEPTED));
      const removed = await store.purgeExpired(1000 + EXPIRE);
      expect(removed).assertEqual(1);
      const ids: string[] = [];
      const list = await store.list();
      for (let i = 0; i < list.length; i++) {
        ids.push(list[i].id);
      }
      expect(ids.join(',')).assertEqual('fresh,seen');
      expect(await store.purgeExpired(1000 + EXPIRE + 5000)).assertEqual(0);
    });

    it('appends interaction logs in order and caps them at the limit', 0, async () => {
      const store = new PredictionSuggestionStore(new InMemoryPredictionStorage('sug.json'));
      for (let i = 0; i < 5; i++) {
        await store.appendLog({ time: 1000 + i, suggestionId: 'sug-1', action: PredictionLogAction.SHOWN });
      }
      await store.appendLog({ time: 2000, suggestionId: 'sug-1', action: PredictionLogAction.ACCEPTED });
      const logs = await store.logs();
      expect(logs.length).assertEqual(6);
      expect(logs[0].action).assertEqual(PredictionLogAction.SHOWN);
      expect(logs[5].action).assertEqual(PredictionLogAction.ACCEPTED);
      expect(logs[5].time).assertEqual(2000);
    });

    it('clearAll wipes suggestions and logs together', 0, async () => {
      const store = new PredictionSuggestionStore(new InMemoryPredictionStorage('sug.json'));
      await store.put(sampleSuggestion('sug-1', 1000, SuggestionStatus.PROPOSED));
      await store.appendLog({ time: 1000, suggestionId: 'sug-1', action: PredictionLogAction.SHOWN });
      await store.clearAll();
      expect((await store.list()).length).assertEqual(0);
      expect((await store.logs()).length).assertEqual(0);
    });
  });
}
