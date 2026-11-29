import { Reminder } from '../../model/Reminder';
import { PredictionCandidate, PredictionContext, PredictionSource } from '../contract/PredictionSource';
import { PredictionLogAction, PredictionLogEntry, Suggestion, SuggestionStatus } from '../model/PredictionTypes';
import { PredictionSuggestionStore } from '../repository/PredictionSuggestionStore';
import { PredictionChecklistStore } from '../repository/PredictionChecklistStore';
import { ChecklistSource } from './ChecklistSource';
import { HistorySource } from './HistorySource';
import { TemplateSource } from './TemplateSource';
import { applyGates, BlockedCandidate } from './PredictionGates';

export interface PredictionEngineDeps {
  store: PredictionSuggestionStore;
  checklist: PredictionChecklistStore;
  /** 信号源：提醒历史 + 重复检查 + 历史统计全部来自这一份列表（主进程 findAll）。 */
  remindersProvider: () => Promise<Reminder[]>;
  newId: () => string;
  /** 开关注入：正式接线用 PredictionPref.enabled，测试用桩，保证离线回放确定性。 */
  enabled: () => boolean;
  /** 可选注入自定义来源；默认为内置三来源（清单 > 历史 > 模板）。 */
  sources?: PredictionSource[];
}

export interface PredictionOutcome {
  /** false = 总开关关闭：零计算、零存储、零日志（确认稿 §10 回放场景 10）。 */
  enabled: boolean;
  /** 本轮实际产生并已记录（PROPOSED + SHOWN）的建议。 */
  shown: Suggestion[];
  /** 被闸门挡下的候选与原因，供回放评测统计。 */
  blocked: BlockedCandidate[];
}

function defaultSources(checklist: PredictionChecklistStore,
  remindersProvider: () => Promise<Reminder[]>): PredictionSource[] {
  return [
    new ChecklistSource(checklist),
    new HistorySource(remindersProvider, checklist),
    new TemplateSource()
  ];
}

function statusFor(action: PredictionLogAction): SuggestionStatus {
  if (action === PredictionLogAction.ACCEPTED) {
    return SuggestionStatus.ACCEPTED;
  }
  if (action === PredictionLogAction.MODIFIED) {
    return SuggestionStatus.MODIFIED;
  }
  if (action === PredictionLogAction.IGNORED) {
    return SuggestionStatus.IGNORED;
  }
  return SuggestionStatus.DISMISSED;
}

/**
 * AI 预测的规则引擎（确认稿 §5，P2）。
 *
 * 编排顺序：开关检查 → 三来源按优先级出候选（同一物品只保留最高优先级理由）
 * → 策略闸门 → 为通过者创建 PROPOSED 建议并记 SHOWN 日志。
 * 接受建议后的创建走 ReminderService 公共链路，本引擎绝不代替用户创建。
 *
 * 隐私边界（确认稿 §8）：只用应用内已有数据；总开关关闭时本方法第一行就返回，
 * 零计算、零存储、零日志。
 */
export class PredictionEngine {
  private store: PredictionSuggestionStore;
  private checklist: PredictionChecklistStore;
  private remindersProvider: () => Promise<Reminder[]>;
  private newId: () => string;
  private enabled: () => boolean;
  private sources: PredictionSource[];

  constructor(deps: PredictionEngineDeps) {
    this.store = deps.store;
    this.checklist = deps.checklist;
    this.remindersProvider = deps.remindersProvider;
    this.newId = deps.newId;
    this.enabled = deps.enabled;
    this.sources = deps.sources !== undefined && deps.sources.length > 0
      ? deps.sources
      : defaultSources(deps.checklist, deps.remindersProvider);
  }

  async evaluate(context: PredictionContext): Promise<PredictionOutcome> {
    if (!this.enabled()) {
      return { enabled: false, shown: [], blocked: [] };
    }
    // 过期自愈：48h 未看的 PROPOSED 建议先清理，再进入候选与闸门（确认稿 §3）
    await this.store.purgeExpired(context.now);
    const reminders = await this.remindersProvider();
    const suggestions = await this.store.list();
    const logs = await this.store.logs();

    // 三来源按优先级出候选，同一物品保留最高优先级的理由
    const merged: PredictionCandidate[] = [];
    const seenItems = new Set<string>();
    for (let i = 0; i < this.sources.length; i++) {
      const candidates = await this.sources[i].collect(context);
      for (let k = 0; k < candidates.length; k++) {
        const item = candidates[k].itemText;
        if (seenItems.has(item)) {
          continue;
        }
        seenItems.add(item);
        merged.push(candidates[k]);
      }
    }

    const report = applyGates(merged, context.sceneId, reminders, suggestions, logs, context.now);
    const shown: Suggestion[] = [];
    for (let i = 0; i < report.passed.length; i++) {
      const candidate = report.passed[i];
      const suggestion: Suggestion = {
        id: this.newId(),
        sceneId: context.sceneId,
        sceneName: context.sceneName,
        itemText: candidate.itemText,
        reasonType: candidate.reasonType,
        reasonDetail: candidate.reasonDetail,
        sourceReminderId: context.sourceReminderId,
        status: SuggestionStatus.PROPOSED,
        createdAt: context.now
      };
      await this.store.put(suggestion);
      const shownLog: PredictionLogEntry = {
        time: context.now, suggestionId: suggestion.id, action: PredictionLogAction.SHOWN
      };
      await this.store.appendLog(shownLog);
      shown.push(suggestion);
    }
    return { enabled: true, shown: shown, blocked: report.blocked };
  }

  /**
   * 用户对建议的裁决（确认稿 §3 四条出路）：更新状态并记交互日志，
   * 供卡片 UI（W14）一次性调用。找到并记录返回 true。
   */
  async recordDecision(id: string, action: PredictionLogAction, now: number): Promise<boolean> {
    const updated = await this.store.setStatus(id, statusFor(action));
    if (!updated) {
      return false;
    }
    await this.store.appendLog({ time: now, suggestionId: id, action: action });
    return true;
  }
}
