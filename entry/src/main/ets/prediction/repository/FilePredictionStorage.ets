import { fileIo as fs } from '@kit.CoreFileKit';
import { PredictionStorage } from '../contract/PredictionStorage';

/**
 * 文件版持久化：整份文档写临时文件、fsync 后 rename 覆盖。
 *
 * rename 是原子操作，读到的永远是完整版本；写失败时临时文件被丢弃，
 * 原文档不受影响。预测数据（建议/日志/清单）只由主进程读写，
 * 不与围栏扩展共享，因此不需要跨进程锁目录——进程内串行即可。
 */
export class FilePredictionStorage implements PredictionStorage {
  private readonly path: string;

  constructor(path: string) {
    this.path = path;
  }

  async read(): Promise<string | undefined> {
    try {
      const stat = fs.statSync(this.path);
      if (stat.size === 0) {
        return undefined;
      }
      return fs.readTextSync(this.path, { encoding: 'utf-8' });
    } catch (_) {
      return undefined;
    }
  }

  async write(value: string): Promise<void> {
    const tmp: string = `${this.path}.tmp`;
    const file = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, value, { encoding: 'utf-8' });
      fs.fsyncSync(file.fd);
    } finally {
      fs.closeSync(file.fd);
    }
    fs.renameSync(tmp, this.path);
  }
}
