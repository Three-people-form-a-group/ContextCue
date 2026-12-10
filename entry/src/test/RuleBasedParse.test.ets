import { describe, it, expect } from '@ohos/hypium';
import { AIParseContext } from '../main/ets/ai/contract/AIService';
import { RuleBasedParseService, extractTimeText, extractContent } from '../main/ets/ai/RuleBasedParseService';
import { AIParseIssueCode, AIParseStatus } from '../main/ets/ai/model/AIParseResult';
import { SceneResolveResult, SceneResolveStatus, SceneResolver } from '../main/ets/reminder/contract/SceneResolver';
import { ReminderSource, TriggerType } from '../main/ets/model/ReminderEnums';

/**
 * 规则式解析的句料：与 AIEvalCorpus 的语料风格一致，基准时刻 2026-10-25T09:00+08:00（周日）。
 * 只收录规则引擎能稳定覆盖的规整句式；模糊表达留在 NEEDS_CONFIRMATION 断言里。
 */
const CORPUS_NOW: number = new Date('2026-10-25T09:00:00+08:00').getTime();

function at(iso: string): number {
  return new Date(iso).getTime();
}

class CorpusResolver implements SceneResolver {
  private readonly ids: Map<string, string> = new Map();

  constructor() {
    this.ids.set('实验室', 'lab-1');
    this.ids.set('家', 'home-1');
    this.ids.set('图书馆', 'library-1');
    this.ids.set('九龙湖实验室', 'jiulonghu-lab-1');
  }

  async resolveByName(sceneName: string): Promise<SceneResolveResult> {
    const id: string | undefined = this.ids.get(sceneName);
    if (id === undefined) {
      return { status: SceneResolveStatus.NOT_FOUND, candidates: [] };
    }
    return { status: SceneResolveStatus.RESOLVED, match: { id: id, name: sceneName }, candidates: [] };
  }
}

export default function ruleBasedParseTest() {
  describe('ruleBasedParseTest', () => {
    const context: AIParseContext = {
      now: CORPUS_NOW,
      timeZone: 'Asia/Shanghai',
      locale: 'zh-CN',
      savedSceneNames: ['实验室', '家', '图书馆', '九龙湖实验室']
    };

    it('extracts time text with period prefix from sentence', 0, () => {
      expect(extractTimeText('明天下午三点五十去实验室交作业')).assertEqual('明天下午三点五十');
      expect(extractTimeText('今晚八点给妈妈打电话')).assertEqual('今晚八点');
      expect(extractTimeText('2026年11月3日15:30参加项目评审')).assertEqual('2026年11月3日15:30');
    });
    it('extracts content by removing time and scene', 0, () => {
      expect(extractContent('明天下午三点五十去实验室交作业', '明天下午三点五十', '实验室')).assertEqual('去交作业');
      expect(extractContent('提醒我明天下午两点提交实验报告', '明天下午两点', '')).assertEqual('提交实验报告');
    });
    it('parses time-only sentence into TIME reminder', 0, async () => {
      const service = new RuleBasedParseService(new CorpusResolver());
      const outcome = await service.parseReminder('明天下午两点提醒我提交实验报告', context);
      expect(outcome.status).assertEqual(AIParseStatus.READY);
      expect(outcome.draft?.triggerType).assertEqual(TriggerType.TIME);
      expect(outcome.draft?.triggerTime).assertEqual(at('2026-10-26T14:00:00+08:00'));
      expect(outcome.draft?.content).assertEqual('提交实验报告');
      expect(outcome.draft?.source).assertEqual(ReminderSource.MANUAL);
    });
    it('parses time and saved scene into BOTH reminder', 0, async () => {
      const service = new RuleBasedParseService(new CorpusResolver());
      const outcome = await service.parseReminder('明天下午三点五十去实验室交作业', context);
      expect(outcome.status).assertEqual(AIParseStatus.READY);
      expect(outcome.draft?.triggerType).assertEqual(TriggerType.BOTH);
      expect(outcome.draft?.triggerTime).assertEqual(at('2026-10-26T15:50:00+08:00'));
      expect(outcome.draft?.sceneId).assertEqual('lab-1');
      expect(outcome.draft?.content.includes('交作业')).assertTrue();
    });
    it('prefers longer saved scene name over substring', 0, async () => {
      const service = new RuleBasedParseService(new CorpusResolver());
      const outcome = await service.parseReminder('周五下午两点去九龙湖实验室开会', context);
      expect(outcome.status).assertEqual(AIParseStatus.READY);
      expect(outcome.draft?.sceneId).assertEqual('jiulonghu-lab-1');
    });
    it('downgrades BOTH to TIME when scene is saved by name only but resolver misses', 0, async () => {
      // 地点名在 savedSceneNames 里但 resolver 找不到（模拟名称改写/大小写差异）
      const context2: AIParseContext = {
        now: CORPUS_NOW, timeZone: 'Asia/Shanghai', locale: 'zh-CN',
        savedSceneNames: ['健身房']
      };
      const service = new RuleBasedParseService(new CorpusResolver());
      const outcome = await service.parseReminder('明天早上九点去健身房锻炼', context2);
      expect(outcome.status).assertEqual(AIParseStatus.READY);
      expect(outcome.draft?.triggerType).assertEqual(TriggerType.TIME);
      expect(outcome.draft?.content.includes('健身房')).assertTrue();
      expect(outcome.draft?.sceneId).assertUndefined();
    });
    it('keeps scene-only sentence as LOCATION reminder with resolved id', 0, async () => {
      const service = new RuleBasedParseService(new CorpusResolver());
      const outcome = await service.parseReminder('到图书馆提醒我还书', context);
      expect(outcome.status).assertEqual(AIParseStatus.READY);
      expect(outcome.draft?.triggerType).assertEqual(TriggerType.LOCATION);
      expect(outcome.draft?.sceneId).assertEqual('library-1');
      expect(outcome.draft?.triggerTime).assertUndefined();
    });
    it('asks confirmation when nothing recognizable', 0, async () => {
      const service = new RuleBasedParseService(new CorpusResolver());
      const outcome = await service.parseReminder('下周三之前抽空弄一下', context);
      expect(outcome.status).assertEqual(AIParseStatus.NEEDS_CONFIRMATION);
      expect(outcome.issues[0].code).assertEqual(AIParseIssueCode.AMBIGUOUS_RESULT);
    });
    it('rejects empty input without guessing', 0, async () => {
      const service = new RuleBasedParseService(new CorpusResolver());
      const outcome = await service.parseReminder('   ', context);
      expect(outcome.status).assertEqual(AIParseStatus.NEEDS_CONFIRMATION);
      expect(outcome.issues[0].code).assertEqual(AIParseIssueCode.INVALID_INPUT);
    });
    it('reports past time as confirmation with partial draft', 0, async () => {
      const service = new RuleBasedParseService(new CorpusResolver());
      const outcome = await service.parseReminder('昨天下午三点开会', context);
      expect(outcome.status).assertEqual(AIParseStatus.NEEDS_CONFIRMATION);
      expect(outcome.issues[0].code).assertEqual(AIParseIssueCode.INVALID_TIME);
      // 部分草稿保留原始内容，方便用户改时间后直接用
      expect(outcome.draft?.content.includes('开会')).assertTrue();
    });
  });
}
