import { common } from '@kit.AbilityKit';
import { Reminder } from '../model/Reminder';
import { PredictionEngine, PredictionOutcome } from './engine/PredictionEngine';
import { PredictionLogAction } from './model/PredictionTypes';
import { PredictionSuggestionStore } from './repository/PredictionSuggestionStore';
import { PredictionChecklistStore } from './repository/PredictionChecklistStore';
import { FilePredictionStorage } from './repository/FilePredictionStorage';
import { PredictionStorage } from './contract/PredictionStorage';
import { PredictionPref } from './PredictionPref';
import { PredictionQualityMetrics, computePredictionMetrics } from './PredictionMetrics';
import { Suggestion, SuggestionStatus } from './model/PredictionTypes';

export interface PredictionServiceDeps {
  /** 应用沙箱目录：建议与清单的持久化文件都放在这里。 */
  baseDir: string;
  /** 组合根提供：预测的信号源与重复检查都走 ReminderService.findAll。 */
  remindersProvider: () => Promise<Reminder[]>;
  newId: () => string;
  now: () => number;
  /** 组合根的 UIAbilityContext：总开关的 preferences 载入/保存需要；单测可不传。 */
  context?: common.UIAbilityContext;
  /** 可注入存储工厂：默认文件版；单测注入内存版（按路径隔离）。 */
  storageFactory?: (path: string) => PredictionStorage;
}

/**
 * AI 预测模块对外的唯一入口（P2 门面，W14 卡片 UI 只对接这一个类）。
 *
 * 三个事件时机（确认稿 §5①）对应三个方法：
 * - onReminderCreated：用户刚保存了一条带场景的提醒（编辑台保存成功后调用）
 * - onReminderCompleted：用户刚完成一条提醒（详情页完成后调用）
 * - onAppOpen：应用回到前台（EntryAbility.onForeground 调用，只做过期清理）
 *
 * 总开关默认关闭：关闭时上述方法全部是 no-op，零计算零日志（确认稿 §8）。
 * 卡片 UI 的四按钮裁决统一走 recordDecision；引擎绝不代替用户创建提醒，
 * "接受"后的正式创建由页面按既有链路调用 ReminderService.create。
 */
export class PredictionService {
  private readonly baseDir: string;
  private readonly context?: common.UIAbilityContext;
  private readonly remindersProvider: () => Promise<Reminder[]>;
  private readonly newId: () => string;
  private readonly now: () => number;
  private readonly store: PredictionSuggestionStore;
  private readonly checklist: PredictionChecklistStore;
  private readonly engine: PredictionEngine;

  constructor(deps: PredictionServiceDeps) {
    this.baseDir = deps.baseDir;
    this.context = deps.context;
    this.remindersProvider = deps.remindersProvider;
    this.newId = deps.newId;
    this.now = deps.now;
    if (deps.context !== undefined) {
      PredictionPref.loadSync(deps.context);
    }
    const factory = deps.storageFactory !== undefined
      ? deps.storageFactory
      : (path: string): PredictionStorage => new FilePredictionStorage(path);
    this.store = new PredictionSuggestionStore(factory(`${deps.baseDir}/prediction.json`));
    this.checklist = new PredictionChecklistStore(factory(`${deps.baseDir}/prediction_checklist.json`));
    this.engine = new PredictionEngine({
      store: this.store,
      checklist: this.checklist,
      remindersProvider: deps.remindersProvider,
      newId: deps.newId,
      enabled: (): boolean => PredictionPref.enabled()
    });
  }

  /** 总开关查询（设置页显示状态用）。 */
  enabled(): boolean {
    return PredictionPref.enabled();
  }

  async setEnabled(value: boolean): Promise<void> {
    if (this.context === undefined) {
      PredictionPref.setCurrent(value);
      return;
    }
    await PredictionPref.save(this.context, value);
  }

  /** 事件时机①：保存带场景的提醒后调用。无场景或开关关闭时为 no-op。 */
  async onReminderCreated(reminder: Reminder): Promise<PredictionOutcome | undefined> {
    if (!this.engineApplies(reminder)) {
      return undefined;
    }
    return this.engine.evaluate({
      sceneId: reminder.sceneId as string,
      sceneName: reminder.sceneName === undefined ? '' : reminder.sceneName,
      reminderContent: reminder.content,
      sourceReminderId: reminder.id,
      now: this.now()
    });
  }

  /** 事件时机②：完成提醒后调用。无场景或开关关闭时为 no-op。 */
  async onReminderCompleted(reminder: Reminder): Promise<PredictionOutcome | undefined> {
    return this.onReminderCreated(reminder);
  }

  /** 事件时机③：应用回到前台调用。只做过期清理，零成本。 */
  async onAppOpen(): Promise<void> {
    if (!PredictionPref.enabled()) {
      return;
    }
    await this.store.purgeExpired(this.now());
  }

  /** 展示位数据：当前待看的建议（PROPOSED 且未过期）。 */
  async proposedSuggestions(): Promise<Suggestion[]> {
    const all = await this.store.list();
    const result: Suggestion[] = [];
    for (let i = 0; i < all.length; i++) {
      if (all[i].status === SuggestionStatus.PROPOSED) {
        result.push(all[i]);
      }
    }
    return result;
  }

  /** 卡片四按钮的统一裁决入口：更新状态 + 记交互日志。找到返回 true。 */
  async recordDecision(suggestionId: string, action: PredictionLogAction): Promise<boolean> {
    return this.engine.recordDecision(suggestionId, action, this.now());
  }

  /** 评测指标（确认稿 §11）：W16 验收报告与 P3 模型必要性决策的数据来源。 */
  async metrics(): Promise<PredictionQualityMetrics> {
    return computePredictionMetrics(await this.store.logs());
  }

  async getChecklist(sceneId: string): Promise<string[]> {
    return this.checklist.find(sceneId);
  }

  async saveChecklist(sceneId: string, items: string[]): Promise<void> {
    await this.checklist.put(sceneId, items);
  }

  async removeChecklist(sceneId: string): Promise<void> {
    await this.checklist.remove(sceneId);
  }

  /** 设置页"清空全部建议数据"（确认稿 §8）。 */
  async clearAllData(): Promise<void> {
    await this.store.clearAll();
    await this.checklist.clearAll();
  }

  private engineApplies(reminder: Reminder): boolean {
    return PredictionPref.enabled() && reminder.sceneId !== undefined &&
      (reminder.sceneId as string).trim().length > 0;
  }
}
