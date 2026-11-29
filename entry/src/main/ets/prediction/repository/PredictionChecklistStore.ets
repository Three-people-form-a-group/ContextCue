import { PredictionStorage } from '../contract/PredictionStorage';
import { PredictionChecklist } from '../model/PredictionTypes';

interface ChecklistDocument {
  version: number;
  checklists: PredictionChecklist[];
}

const DOC_VERSION: number = 1;

/**
 * 准备清单的持久化（确认稿 §4.1）：用户在某个场景下自维护的"去这儿常带什么"。
 * 它是三种建议来源里最可信的一种——完全确定性的匹配，不需要任何 AI。
 *
 * 规范化规则：物品文本 trim、丢弃空串、按首次出现顺序去重；
 * sceneId 必须非空（与 SceneCatalog 的场景对应）。
 */
export class PredictionChecklistStore {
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

  private async readDocument(): Promise<ChecklistDocument> {
    let raw: string | undefined = undefined;
    try {
      raw = await this.storage.read();
    } catch (_) {
      raw = undefined;
    }
    if (raw === undefined || raw.trim().length === 0) {
      return { version: DOC_VERSION, checklists: [] };
    }
    try {
      const parsed = JSON.parse(raw) as ChecklistDocument;
      if (parsed.version !== DOC_VERSION || !Array.isArray(parsed.checklists)) {
        return { version: DOC_VERSION, checklists: [] };
      }
      return parsed;
    } catch (_) {
      return { version: DOC_VERSION, checklists: [] };
    }
  }

  private async writeDocument(doc: ChecklistDocument): Promise<void> {
    await this.storage.write(JSON.stringify(doc));
  }

  private static normalize(items: string[]): string[] {
    const seen = new Set<string>();
    const result: string[] = [];
    for (let i = 0; i < items.length; i++) {
      const item = items[i].trim();
      if (item.length === 0 || seen.has(item)) {
        continue;
      }
      seen.add(item);
      result.push(item);
    }
    return result;
  }

  /** 读取某场景的清单；没有则返回空数组。 */
  async find(sceneId: string): Promise<string[]> {
    return this.serialize(async (): Promise<string[]> => {
      const doc = await this.readDocument();
      const key = sceneId.trim();
      for (let i = 0; i < doc.checklists.length; i++) {
        if (doc.checklists[i].sceneId === key) {
          return doc.checklists[i].items.slice();
        }
      }
      return [];
    });
  }

  /** 覆盖式写入某场景的清单（用户编辑的就是整张清单，天然覆盖语义）。 */
  async put(sceneId: string, items: string[]): Promise<void> {
    await this.serialize(async (): Promise<void> => {
      const key = sceneId.trim();
      if (key.length === 0) {
        throw new Error('CHECKLIST_SCENE_ID_EMPTY');
      }
      const doc = await this.readDocument();
      const normalized = PredictionChecklistStore.normalize(items);
      for (let i = 0; i < doc.checklists.length; i++) {
        if (doc.checklists[i].sceneId === key) {
          doc.checklists[i].items = normalized;
          await this.writeDocument(doc);
          return;
        }
      }
      doc.checklists.push({ sceneId: key, items: normalized });
      await this.writeDocument(doc);
    });
  }

  /** 删除某场景的清单（场景被删除时级联调用）。 */
  async remove(sceneId: string): Promise<boolean> {
    return this.serialize(async (): Promise<boolean> => {
      const doc = await this.readDocument();
      const key = sceneId.trim();
      for (let i = 0; i < doc.checklists.length; i++) {
        if (doc.checklists[i].sceneId === key) {
          doc.checklists.splice(i, 1);
          await this.writeDocument(doc);
          return true;
        }
      }
      return false;
    });
  }

  /** 清单存储的清空（跟随"清空全部建议数据"入口）。 */
  async clearAll(): Promise<void> {
    await this.serialize(async (): Promise<void> => {
      await this.writeDocument({ version: DOC_VERSION, checklists: [] });
    });
  }
}
