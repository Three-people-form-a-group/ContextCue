import { PredictionSource, PredictionCandidate, PredictionContext } from '../contract/PredictionSource';
import { ReasonType } from '../model/PredictionTypes';
import { itemContainedIn } from '../Vocabulary';
import { matchTemplate } from '../TemplateTable';

/**
 * 来源三：通用模板（确认稿 §4.3，兜底）。
 * 新用户或无历史时使用；理由文案必须带"通用建议，非你的个人历史"标注。
 */
export class TemplateSource implements PredictionSource {
  readonly kind: ReasonType = ReasonType.GENERIC;

  async collect(context: PredictionContext): Promise<PredictionCandidate[]> {
    const template = matchTemplate(context.sceneName);
    if (template === undefined) {
      return [];
    }
    const candidates: PredictionCandidate[] = [];
    for (let i = 0; i < template.items.length; i++) {
      const item = template.items[i];
      if (itemContainedIn(item, context.reminderContent)) {
        continue;
      }
      const candidate: PredictionCandidate = {
        itemText: item,
        reasonType: ReasonType.GENERIC,
        reasonDetail: `通用建议：去${template.keyword}常需要携带这些（非你的个人历史）`
      };
      candidates.push(candidate);
    }
    return candidates;
  }
}
