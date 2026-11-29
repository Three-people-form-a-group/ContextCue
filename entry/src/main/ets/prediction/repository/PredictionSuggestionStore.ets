import { PredictionStorage } from '../contract/PredictionStorage';
import { PREDICTION_EXPIRE_MS, PREDICTION_LOG_LIMIT } from '../PredictionPolicy';
import { PredictionLogEntry, Suggestion, SuggestionStatus } from '../model/PredictionTypes';

interface SuggestionDocument {
  version: number;
  suggestions: Suggestion[];
  logs: PredictionLogEntry[];
}

const DOC_VERSION: number = 1;

function emptyDocument(): SuggestionDocument {
  return { version: DOC_VERSION, suggestions: [], logs: [] };
}

function copySuggestion(s: Suggestion): Suggestion {
  return {
    id: s.id, sceneId: s.sceneId, sceneName: s.sceneName, itemText: s.itemText,
    reasonType: s.reasonType, reasonDetail: s.reasonDetail,
    sourceReminderId: s.sourceReminderId, status: s.status, createdAt: s.createdAt
  };
}

/**
 * 建议与交互日志的持久化（确认稿 §7）。
 *
 * - 建议与日志放在同一份文档：写入永远同时可见，评测导出不需要对齐两份数据。
 * - 交互日志只增改不删（评测与频率依据的数据源），仅按 LOG_LIMIT 丢弃最旧的。
 * - purgeExpired 只清理"仍然 PROPOSED 且超过 48h"的建议——已接受/忽略的建议
 *   保留作统计（确认稿 §3：建议记录保留，不再展示）。
 * - clearAll 服务设置页的"清空全部建议数据"（确认稿 §8）。
 *
 * 所有写操作经进程内串行门；传入的时间由调用方注入，便于离线回放测试。
 */
export class PredictionSuggestionStore {
  private readonly storage: PredictionStorage;
  private gate: Promise<void> = Promise.resolve();

  constructor(storage: PredictionStorage) {
    this.storage = storage;
  }

  private async serialize<T>(action: () => Promise<T>): Promise<T> {
    const previous = this.gate;
    let release: () => void = () => {};
    this.gate = new Promise<void>((resolve: () => void) => {
      release = resolve;
    });
    await previous;
    try {
      return await action();
    } finally {
      release();
    }
  }

  private async readDocument(): Promise<SuggestionDocument> {
    let raw: string | undefined = undefined;
    try {
      raw = await this.storage.read();
    } catch (_) {
      raw = undefined;
    }
    if (raw === undefined || raw.trim().length === 0) {
      return emptyDocument();
    }
    try {
      const parsed = JSON.parse(raw) as SuggestionDocument;
      if (parsed.version !== DOC_VERSION || !Array.isArray(parsed.suggestions) ||
        !Array.isArray(parsed.logs)) {
        // 损坏时 fail closed：返回空文档但不清写盘，等待人工/升级处理
        return emptyDocument();
      }
      return parsed;
    } catch (_) {
      return emptyDocument();
    }
  }

  private async writeDocument(doc: SuggestionDocument): Promise<void> {
    await this.storage.write(JSON.stringify(doc));
  }

  async list(): Promise<Suggestion[]> {
    return this.serialize(async (): Promise<Suggestion[]> => {
      const doc = await this.readDocument();
      return doc.suggestions.map(copySuggestion);
    });
  }

  /** 按 ID 插入或更新；防御性拷贝，调用方后续修改不影响已存数据。 */
  async put(suggestion: Suggestion): Promise<void> {
    await this.serialize(async (): Promise<void> => {
      const doc = await this.readDocument();
      const copy = copySuggestion(suggestion);
      let replaced = false;
      for (let i = 0; i < doc.suggestions.length; i++) {
        if (doc.suggestions[i].id === copy.id) {
          doc.suggestions[i] = copy;
          replaced = true;
          break;
        }
      }
      if (!replaced) {
        doc.suggestions.push(copy);
      }
      await this.writeDocument(doc);
    });
  }

  /** 更新状态（确认稿 §3 的四条出路）；找不到返回 false。 */
  async setStatus(id: string, status: SuggestionStatus): Promise<boolean> {
    return this.serialize(async (): Promise<boolean> => {
      const doc = await this.readDocument();
      let found = false;
      for (let i = 0; i < doc.suggestions.length; i++) {
        if (doc.suggestions[i].id === id) {
          doc.suggestions[i].status = status;
          found = true;
          break;
        }
      }
      if (found) {
        await this.writeDocument(doc);
      }
      return found;
    });
  }

  /** 交互日志只增不删，超过上限丢弃最旧的（频率依据与评测的数据源）。 */
  async appendLog(entry: PredictionLogEntry): Promise<void> {
    await this.serialize(async (): Promise<void> => {
      const doc = await this.readDocument();
      const copy: PredictionLogEntry = {
        time: entry.time, suggestionId: entry.suggestionId, action: entry.action
      };
      doc.logs.push(copy);
      if (doc.logs.length > PREDICTION_LOG_LIMIT) {
        doc.logs = doc.logs.slice(doc.logs.length - PREDICTION_LOG_LIMIT);
      }
      await this.writeDocument(doc);
    });
  }

  async logs(): Promise<PredictionLogEntry[]> {
    return this.serialize(async (): Promise<PredictionLogEntry[]> => {
      const doc = await this.readDocument();
      const result: PredictionLogEntry[] = [];
      for (let i = 0; i < doc.logs.length; i++) {
        const e = doc.logs[i];
        const copy: PredictionLogEntry = {
          time: e.time, suggestionId: e.suggestionId, action: e.action
        };
        result.push(copy);
      }
      return result;
    });
  }

  /**
   * 过期清理：只删除"仍然 PROPOSED 且超过 48h"的建议（确认稿 §3——没看的自动过期，
   * 不计入忽略）。返回清理的数量；日志保留，评测口径不受清理影响。
   */
  async purgeExpired(now: number): Promise<number> {
    return this.serialize(async (): Promise<number> => {
      const doc = await this.readDocument();
      const kept: Suggestion[] = [];
      let removed = 0;
      for (let i = 0; i < doc.suggestions.length; i++) {
        const s = doc.suggestions[i];
        const expired = s.status === SuggestionStatus.PROPOSED &&
          s.createdAt + PREDICTION_EXPIRE_MS <= now;
        if (expired) {
          removed++;
        } else {
          kept.push(s);
        }
      }
      if (removed > 0) {
        doc.suggestions = kept;
        await this.writeDocument(doc);
      }
      return removed;
    });
  }

  /** 设置页"清空全部建议数据"（确认稿 §8）：建议与日志一并清空。 */
  async clearAll(): Promise<void> {
    await this.serialize(async (): Promise<void> => {
      await this.writeDocument(emptyDocument());
    });
  }
}
