import { AIParseOutcome } from '../model/AIParseResult';

export interface AIParseContext {
  now: number;
  timeZone: string;
  locale: string;
  /** 用户已保存的地点名；注入提示词，让模型只对已保存地点输出 BOTH/LOCATION */
  savedSceneNames?: string[];
}

export interface AIService {
  parseReminder(text: string, context: AIParseContext): Promise<AIParseOutcome>;
}
