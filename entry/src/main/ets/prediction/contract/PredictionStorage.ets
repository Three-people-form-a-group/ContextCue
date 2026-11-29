/**
 * 预测模块自己的持久化抽象（与 location 的 TextStorage 同形，但不跨模块引用，
 * 保持 prediction/ 内部自足——确认稿 §14 第 7 条：预测不与现有模块产生新耦合）。
 * write 必须在数据落盘完成后才 resolve。
 */
export interface PredictionStorage {
  read(): Promise<string | undefined>;
  write(value: string): Promise<void>;
}
