/**
 * AI 预测模块的数据类型（预测需求确认稿 §3/§7）。
 *
 * 红线（确认稿 §14 第 7 条）：本目录的数据结构不进公共 model/**，不修改
 * Reminder 结构或任何冻结接口。建议（Suggestion）与提醒（Reminder）是两个东西：
 * 建议永远不会变成 ACTIVE 提醒，除非用户点了"接受"——接受后走 ReminderService
 * 公共创建链，与手动创建没有任何特殊通道。
 */

/** 建议的生命周期（确认稿 §3）：PROPOSED 是唯一可展示的状态；48h 未看自动过期。 */
export enum SuggestionStatus {
  PROPOSED = 'PROPOSED',
  ACCEPTED = 'ACCEPTED',
  MODIFIED = 'MODIFIED',
  IGNORED = 'IGNORED',
  DISMISSED = 'DISMISSED'
}

/** 建议依据的三种来源（确认稿 §4），优先级：CHECKLIST > HISTORY > GENERIC。 */
export enum ReasonType {
  CHECKLIST = 'CHECKLIST',
  HISTORY = 'HISTORY',
  GENERIC = 'GENERIC'
}

/** 交互日志的动作集（确认稿 §7）：每次展示/点击记一条，仅在总开关开启时记录。 */
export enum PredictionLogAction {
  SHOWN = 'SHOWN',
  ACCEPTED = 'ACCEPTED',
  MODIFIED = 'MODIFIED',
  IGNORED = 'IGNORED',
  DISMISSED = 'DISMISSED'
}

/**
 * 一条建议。理由文案（reasonDetail）必须区分"你的历史"与"通用建议"，
 * 两种依据永不在文案里混淆（确认稿 §4.2/§4.3，项目介绍 5.5 节明文要求）。
 */
export interface Suggestion {
  id: string;
  sceneId: string;
  sceneName: string;
  itemText: string;
  reasonType: ReasonType;
  reasonDetail: string;
  sourceReminderId?: string;
  status: SuggestionStatus;
  createdAt: number;
}

/** 交互日志的单条记录：给规则引擎当频率依据、给评测当数据源（确认稿 §7/§11）。 */
export interface PredictionLogEntry {
  time: number;
  suggestionId: string;
  action: PredictionLogAction;
}

/** 准备清单（确认稿 §4.1）：用户在某个场景下自维护的"去这儿常带什么"。 */
export interface PredictionChecklist {
  sceneId: string;
  items: string[];
}
