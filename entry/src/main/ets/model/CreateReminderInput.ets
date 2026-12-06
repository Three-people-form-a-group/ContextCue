import {
  LocationTriggerMode,
  ReminderSource,
  TriggerType
} from './ReminderEnums';

export interface CreateReminderInput {
  content: string;
  triggerType: TriggerType;
  triggerTime?: number;
  /** 提前多少分钟提醒（仅时间提醒）；0/undefined 表示准时 */
  leadMinutes?: number;
  sceneId?: string;
  sceneName?: string;
  locationTriggerMode?: LocationTriggerMode;
  source: ReminderSource;
}
