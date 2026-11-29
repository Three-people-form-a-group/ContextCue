import { PredictionLogEntry, ReasonType, Suggestion } from '../model/PredictionTypes';

/**
 * P2 规则引擎与卡片层的契约（预测需求确认稿 §5 候选层/§11）。
 * P1 只定义数据形状与来源接口，不做任何实现。
 *
 * ---------- 离线回放脚本（P2 验收清单，确认稿 §11：10 个固定场景） ----------
 * 规则引擎完成后，以下场景逐一断言输出，作为单元测试（不联网、不依赖模型）：
 *  1. 历史充分：去实验室 5 次里 3 次含"电脑"（样本≥3 且 ≥60%）→ 建议"带电脑"（HISTORY）
 *  2. 历史不足：5 次里仅 2 次含（<60%）→ 不生成候选
 *  3. 新用户无历史 → 通用模板建议（GENERIC），文案带"通用建议"标注
 *  4. 清单优先：准备清单与历史同时命中 → 只出清单理由，同一物品不重复轰炸
 *  5. 已有内容相似的 ACTIVE 提醒 → 重复检查闸门拦截，不再建议同一件事
 *  6. 同组合 7 天内被忽略 → 冷却闸门拦截
 *  7. 当日已展示 3 条 → 每日上限闸门拦截第 4 条
 *  8. 用户点过"不再提示"的组合 → 拒绝名单拦截
 *  9. 建议 48h 未看 → 自动过期，不计入忽略
 * 10. 总开关关闭 → 零计算、零日志
 */

/** 一个候选物品：规则引擎算出"可以提什么"，闸门决定"哪些真的展示"。 */
export interface PredictionCandidate {
  itemText: string;
  reasonType: ReasonType;
  /** 面向用户的理由文案：区分"你的历史"与"通用建议"（确认稿 §4）。 */
  reasonDetail: string;
}

/** 一次预测计算的输入快照：三个事件时机（确认稿 §5①）由调用方构造。 */
export interface PredictionContext {
  sceneId: string;
  sceneName: string;
  /** 刚创建 / 刚完成的提醒内容，用于与清单和历史比对。 */
  reminderContent: string;
  /** 触发本次计算的提醒 ID：历史统计要排除它自己（它刚入库，会污染样本）。 */
  sourceReminderId?: string;
  now: number;
}

/**
 * 建议来源接口。P2 将提供三个实现：ChecklistSource / HistorySource / TemplateSource，
 * 优先级 CHECKLIST > HISTORY > GENERIC，同一物品只出最高优先级理由。
 */
export interface PredictionSource {
  readonly kind: ReasonType;
  collect(context: PredictionContext): Promise<PredictionCandidate[]>;
}

/** 建议展示前需要知道的已有状态（闸门判定用：重复检查/冷却/拒绝名单/每日计数）。 */
export interface PredictionGateInput {
  suggestions: Suggestion[];
  logs: PredictionLogEntry[];
  now: number;
}
