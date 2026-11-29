/**
 * AI 预测的闸门与阈值常量（确认稿 §6 参数表）。
 *
 * 全部是**初始值，待实测校准**，不是承诺（确认稿 §0）。P2 的策略闸门在展示前
 * 逐道执行；这里只集中定义数值，便于评审与后续按数据调整。
 */

/** 每日上限：超出的候选直接丢弃，不排队到明天。 */
export const PREDICTION_DAILY_LIMIT: number = 3;

/** 同组合冷却："实验室+电脑"被忽略后，7 天内不再出现。 */
export const PREDICTION_COOLDOWN_MS: number = 7 * 86400000;

/** 历史规律的样本门槛：目的地提醒历史至少 3 条。 */
export const PREDICTION_MIN_SAMPLES: number = 3;

/** 历史规律的出现率门槛：物品出现率 ≥ 60%。 */
export const PREDICTION_MIN_RATE: number = 0.6;

/** 未看建议的过期时长：48 小时没看自动过期，不计入忽略。 */
export const PREDICTION_EXPIRE_MS: number = 48 * 3600000;

/** 交互日志上限（工程兜底，非产品参数）：超出丢弃最旧，防止无限增长。 */
export const PREDICTION_LOG_LIMIT: number = 1000;

/** 总开关默认值：默认关闭（确认稿 §6/§8），新用户看了说明才会自己开。 */
export const PREDICTION_SWITCH_DEFAULT: boolean = false;
