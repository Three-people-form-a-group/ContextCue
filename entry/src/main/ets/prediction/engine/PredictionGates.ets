import { Reminder } from '../../model/Reminder';
import { ReminderStatus } from '../../model/ReminderEnums';
import { PredictionCandidate } from '../contract/PredictionSource';
import { PredictionLogEntry, PredictionLogAction, Suggestion, SuggestionStatus } from '../model/PredictionTypes';
import { itemContainedIn } from '../Vocabulary';
import { PREDICTION_DAILY_LIMIT, PREDICTION_COOLDOWN_MS } from '../PredictionPolicy';

/**
 * 策略闸门（确认稿 §6）：全部在建议展示之前执行，逐道过滤候选。
 * 纯函数——依赖全部通过参数注入，离线回放可完整断言。
 */

export enum PredictionGateName {
  DUPLICATE = 'DUPLICATE',           // 已有内容相似的 ACTIVE 提醒
  REJECTED_LIST = 'REJECTED_LIST',   // 该组合被"不再提示"，永久拒绝
  COOLDOWN = 'COOLDOWN',             // 该组合 7 天内被忽略过
  DAILY_LIMIT = 'DAILY_LIMIT'        // 当日展示已达上限（3 条）
}

export interface BlockedCandidate {
  candidate: PredictionCandidate;
  gate: PredictionGateName;
}

export interface GateReport {
  passed: PredictionCandidate[];
  blocked: BlockedCandidate[];
}

/** 组合键：同一场景 + 同一物品 视为同一组合（冷却与拒绝名单的判定粒度）。 */
export function combinationKey(sceneId: string, itemText: string): string {
  return `${sceneId}|${itemText}`;
}

function sameLocalDay(a: number, b: number): boolean {
  const da = new Date(a);
  const db = new Date(b);
  return da.getFullYear() === db.getFullYear() && da.getMonth() === db.getMonth() &&
    da.getDate() === db.getDate();
}

/**
 * 闸门顺序：重复检查 → 拒绝名单 → 冷却 → 每日上限。
 * 前三道是"这个组合能不能提"，每日上限是"今天还能不能提"——放在最后一道，
 * 保证被上限挡掉的候选仍然记录（blocked），供回放评测统计。
 */
export function applyGates(candidates: PredictionCandidate[], sceneId: string,
  reminders: Reminder[], suggestions: Suggestion[], logs: PredictionLogEntry[],
  now: number): GateReport {
  const blocked: BlockedCandidate[] = [];
  const passed: PredictionCandidate[] = [];

  // 拒绝名单与冷却的判定数据：DISMISSED 建议的组合（永久），IGNORE 日志指向的组合（7 天）
  const rejectedKeys = new Set<string>();
  const ignoredKeys = new Map<string, number>();
  for (let i = 0; i < suggestions.length; i++) {
    const s = suggestions[i];
    const key = combinationKey(s.sceneId, s.itemText);
    if (s.status === SuggestionStatus.DISMISSED) {
      rejectedKeys.add(key);
    }
    if (s.status === SuggestionStatus.IGNORED) {
      ignoredKeys.set(key, s.createdAt);
    }
  }
  for (let i = 0; i < logs.length; i++) {
    if (logs[i].action !== PredictionLogAction.IGNORED) {
      continue;
    }
    for (let k = 0; k < suggestions.length; k++) {
      if (suggestions[k].id === logs[i].suggestionId) {
        ignoredKeys.set(combinationKey(suggestions[k].sceneId, suggestions[k].itemText),
          logs[i].time);
        break;
      }
    }
  }

  let shownToday = 0;
  for (let i = 0; i < logs.length; i++) {
    if (logs[i].action === PredictionLogAction.SHOWN && sameLocalDay(logs[i].time, now)) {
      shownToday++;
    }
  }

  for (let i = 0; i < candidates.length; i++) {
    const candidate = candidates[i];
    const key = combinationKey(sceneId, candidate.itemText);

    let blockedBy: PredictionGateName | undefined = undefined;
    for (let k = 0; k < reminders.length && blockedBy === undefined; k++) {
      if (reminders[k].status === ReminderStatus.ACTIVE &&
        itemContainedIn(candidate.itemText, reminders[k].content)) {
        blockedBy = PredictionGateName.DUPLICATE;
      }
    }
    if (blockedBy === undefined && rejectedKeys.has(key)) {
      blockedBy = PredictionGateName.REJECTED_LIST;
    }
    if (blockedBy === undefined && ignoredKeys.has(key) &&
      now - (ignoredKeys.get(key) as number) < PREDICTION_COOLDOWN_MS) {
      blockedBy = PredictionGateName.COOLDOWN;
    }
    if (blockedBy !== undefined) {
      blocked.push({ candidate: candidate, gate: blockedBy });
      continue;
    }
    passed.push(candidate);
  }

  // 每日上限：通过前三道的候选按顺序取剩余额度，多余的记 blocked
  const allowance = Math.max(0, PREDICTION_DAILY_LIMIT - shownToday);
  while (passed.length > allowance) {
    const overflow = passed.pop();
    if (overflow !== undefined) {
      blocked.push({ candidate: overflow, gate: PredictionGateName.DAILY_LIMIT });
    }
  }
  return { passed: passed, blocked: blocked };
}
