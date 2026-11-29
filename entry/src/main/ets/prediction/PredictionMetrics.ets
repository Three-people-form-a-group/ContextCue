import { PredictionLogEntry } from './model/PredictionTypes';

/**
 * 预测质量的实测指标（确认稿 §11）。
 * 只引用实测数字：展示数为 0 时各比率返回 undefined，不用 0% 冒充"测过为零"。
 */
export interface PredictionQualityMetrics {
  shown: number;
  /** 接受 = ACCEPTED + MODIFIED（确认稿 §11 的口径）。 */
  accepted: number;
  ignored: number;
  /** 拒绝 = DISMISSED——确认稿 §11"最需要盯的：高了说明在骚扰用户"。 */
  dismissed: number;
  acceptanceRate?: number;
  ignoreRate?: number;
  rejectionRate?: number;
}

export function computePredictionMetrics(logs: PredictionLogEntry[]): PredictionQualityMetrics {
  let shown = 0;
  let accepted = 0;
  let ignored = 0;
  let dismissed = 0;
  for (let i = 0; i < logs.length; i++) {
    const action = logs[i].action;
    if (action === 'SHOWN') {
      shown++;
    } else if (action === 'ACCEPTED' || action === 'MODIFIED') {
      accepted++;
    } else if (action === 'IGNORED') {
      ignored++;
    } else if (action === 'DISMISSED') {
      dismissed++;
    }
  }
  const rate = (part: number): number | undefined => shown === 0 ? undefined : part / shown;
  return {
    shown: shown,
    accepted: accepted,
    ignored: ignored,
    dismissed: dismissed,
    acceptanceRate: rate(accepted),
    ignoreRate: rate(ignored),
    rejectionRate: rate(dismissed)
  };
}
