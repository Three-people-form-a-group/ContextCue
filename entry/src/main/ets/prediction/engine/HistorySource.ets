import { Reminder } from '../../model/Reminder';
import { PredictionSource, PredictionCandidate, PredictionContext } from '../contract/PredictionSource';
import { ReasonType } from '../model/PredictionTypes';
import { PredictionChecklistStore } from '../repository/PredictionChecklistStore';
import { allKnownItems, itemContainedIn } from '../Vocabulary';
import { matchTemplate } from '../TemplateTable';
import { PREDICTION_MIN_RATE, PREDICTION_MIN_SAMPLES } from '../PredictionPolicy';

/**
 * 来源二：历史规律（确认稿 §4.2，次可信）。
 * 统计"去某个场景的历史提醒里，某件物品出现过多少次"：
 * 样本 ≥3 条且出现率 ≥60% 才生成候选，出现率按出现该物品的提醒条数 / 样本总数。
 *
 * 扫描词表 = 已知物品词表 ∪ 该场景命中的模板物品 ∪ 该场景的准备清单物品。
 * 理由文案："近N次去X的提醒里M次包含……（依据：你的历史提醒）"。
 */
export class HistorySource implements PredictionSource {
  readonly kind: ReasonType = ReasonType.HISTORY;
  private remindersProvider: () => Promise<Reminder[]>;
  private checklist: PredictionChecklistStore;

  constructor(remindersProvider: () => Promise<Reminder[]>, checklist: PredictionChecklistStore) {
    this.remindersProvider = remindersProvider;
    this.checklist = checklist;
  }

  async collect(context: PredictionContext): Promise<PredictionCandidate[]> {
    const all = await this.remindersProvider();
    const samples: string[] = [];
    for (let i = 0; i < all.length; i++) {
      const r = all[i];
      if (r.sceneId !== context.sceneId || r.id === context.sourceReminderId) {
        continue;
      }
      samples.push(r.content);
    }
    if (samples.length < PREDICTION_MIN_SAMPLES) {
      return [];
    }

    const vocabulary = await this.vocabularyFor(context);
    const candidates: PredictionCandidate[] = [];
    for (let i = 0; i < vocabulary.length; i++) {
      const item = vocabulary[i];
      if (itemContainedIn(item, context.reminderContent)) {
        continue;
      }
      let hits = 0;
      for (let k = 0; k < samples.length; k++) {
        if (itemContainedIn(item, samples[k])) {
          hits++;
        }
      }
      if (samples.length < PREDICTION_MIN_SAMPLES || hits / samples.length < PREDICTION_MIN_RATE) {
        continue;
      }
      const candidate: PredictionCandidate = {
        itemText: item,
        reasonType: ReasonType.HISTORY,
        reasonDetail: `近${samples.length}次去${context.sceneName}的提醒里${hits}次包含${item}（依据：你的历史提醒）`
      };
      candidates.push(candidate);
    }
    return candidates;
  }

  /** 统计词表：已知物品 ∪ 模板物品（场景名命中时）∪ 准备清单物品，去重。 */
  private async vocabularyFor(context: PredictionContext): Promise<string[]> {
    const seen = new Set<string>();
    const items: string[] = [];
    const push = (item: string): void => {
      if (!seen.has(item)) {
        seen.add(item);
        items.push(item);
      }
    };
    for (const item of allKnownItems()) {
      push(item);
    }
    const template = matchTemplate(context.sceneName);
    if (template !== undefined) {
      for (const item of template.items) {
        push(item);
      }
    }
    for (const item of await this.checklist.find(context.sceneId)) {
      push(item);
    }
    return items;
  }
}
