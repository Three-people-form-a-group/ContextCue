import { PredictionSource, PredictionCandidate, PredictionContext } from '../contract/PredictionSource';
import { ReasonType } from '../model/PredictionTypes';
import { PredictionChecklistStore } from '../repository/PredictionChecklistStore';
import { itemContainedIn } from '../Vocabulary';

/**
 * 来源一：准备清单（确认稿 §4.1，最可信）。
 * 用户在场景下自维护"去这儿常带什么"；清单里的物品没有出现在
 * 刚创建的提醒内容里 → 生成候选。完全确定性匹配，不需要任何 AI。
 */
export class ChecklistSource implements PredictionSource {
  readonly kind: ReasonType = ReasonType.CHECKLIST;
  private store: PredictionChecklistStore;

  constructor(store: PredictionChecklistStore) {
    this.store = store;
  }

  async collect(context: PredictionContext): Promise<PredictionCandidate[]> {
    const items = await this.store.find(context.sceneId);
    const candidates: PredictionCandidate[] = [];
    for (let i = 0; i < items.length; i++) {
      if (itemContainedIn(items[i], context.reminderContent)) {
        continue;
      }
      const candidate: PredictionCandidate = {
        itemText: items[i],
        reasonType: ReasonType.CHECKLIST,
        reasonDetail: `来自你的${context.sceneName}准备清单`
      };
      candidates.push(candidate);
    }
    return candidates;
  }
}
