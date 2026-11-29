import { PredictionStorage } from '../../main/ets/prediction/contract/PredictionStorage';

/**
 * 测试用内存持久化：按"文件名 → 内容"保存，语义与文件版一致
 * （读到的是最近一次 write 的完整内容；未写过返回 undefined）。
 */
export class InMemoryPredictionStorage implements PredictionStorage {
  private files: Map<string, string> = new Map<string, string>();
  private readonly path: string;

  constructor(path: string) {
    this.path = path;
  }

  async read(): Promise<string | undefined> {
    const value = this.files.get(this.path);
    return value === undefined ? undefined : value;
  }

  async write(value: string): Promise<void> {
    this.files.set(this.path, value);
  }
}
