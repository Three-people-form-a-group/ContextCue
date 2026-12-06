import { describe, it, expect } from '@ohos/hypium';
import { AIParseContext } from '../main/ets/ai/contract/AIService';
import { DefaultAIService } from '../main/ets/ai/DefaultAIService';
import { AIParseIssueCode, AIParseStatus } from '../main/ets/ai/model/AIParseResult';
import { FakeAIModelProvider } from '../main/ets/ai/provider/FakeAIModelProvider';
import { AIModelProvider, AIProviderResult } from '../main/ets/ai/provider/AIModelProvider';
import { SceneResolveResult, SceneResolveStatus, SceneResolver } from '../main/ets/reminder/contract/SceneResolver';
import { ReminderSource, TriggerType } from '../main/ets/model/ReminderEnums';

class TestResolver implements SceneResolver {
  calls: number = 0;
  result: SceneResolveResult = { status: SceneResolveStatus.RESOLVED, match: { id: 'lab-1', name: '实验室' }, candidates: [] };
  async resolveByName(_name: string): Promise<SceneResolveResult> {
    this.calls++;
    return this.result;
  }
}

class NetworkFailureProvider implements AIModelProvider {
  async requestParse(_text: string, _context: AIParseContext): Promise<AIProviderResult> {
    return { failure: { code: AIParseIssueCode.NETWORK_ERROR, retryable: true } };
  }
}

class ThrowingProvider implements AIModelProvider {
  async requestParse(_text: string, _context: AIParseContext): Promise<AIProviderResult> {
    throw new Error('private provider detail');
  }
}

class HangingProvider implements AIModelProvider {
  async requestParse(_text: string, _context: AIParseContext): Promise<AIProviderResult> {
    return new Promise<AIProviderResult>(() => {});
  }
}

export default function aiServiceTest() {
  describe('aiServiceTest', () => {
    const context: AIParseContext = { now: 1000, timeZone: 'Asia/Shanghai', locale: 'zh-CN' };
    it('makes valid BOTH input ready with resolved scene', 0, async () => {
      const fixtures = new Map<string, string>();
      fixtures.set('input', '{"content":"带电脑","triggerType":"BOTH","triggerTime":"1970-01-01T08:00:02+08:00","sceneName":"实验室","ambiguous":false}');
      const resolver = new TestResolver();
      const outcome = await new DefaultAIService(new FakeAIModelProvider(fixtures), resolver).parseReminder('input', context);
      expect(outcome.status).assertEqual(AIParseStatus.READY);
      expect(outcome.draft?.triggerType).assertEqual(TriggerType.BOTH);
      expect(outcome.draft?.sceneId).assertEqual('lab-1');
      expect(outcome.draft?.source).assertEqual(ReminderSource.AI);
      expect(resolver.calls).assertEqual(1);
    });
    it('requires confirmation when location is not unique', 0, async () => {
      const fixtures = new Map<string, string>();
      fixtures.set('input', '{"content":"带电脑","triggerType":"LOCATION","triggerTime":null,"sceneName":"实验室","ambiguous":false}');
      const resolver = new TestResolver();
      resolver.result = { status: SceneResolveStatus.AMBIGUOUS, candidates: [{ id: 'a', name: '实验室' }, { id: 'b', name: '实验室' }] };
      const outcome = await new DefaultAIService(new FakeAIModelProvider(fixtures), resolver).parseReminder('input', context);
      expect(outcome.status).assertEqual(AIParseStatus.NEEDS_CONFIRMATION);
      // 地点有歧义时仍回填部分 draft，编辑台据此预填内容和地点名
      expect(outcome.draft?.triggerType).assertEqual(TriggerType.LOCATION);
      expect(outcome.draft?.sceneName).assertEqual('实验室');
      expect(outcome.draft?.sceneId).assertUndefined();
      expect(outcome.issues[0].code).assertEqual(AIParseIssueCode.UNRESOLVED_LOCATION);
    });
    it('fails retryably on network failure without a draft', 0, async () => {
      const outcome = await new DefaultAIService(new NetworkFailureProvider(), new TestResolver()).parseReminder('input', context);
      expect(outcome.status).assertEqual(AIParseStatus.FAILED);
      expect(outcome.draft).assertUndefined();
      expect(outcome.issues[0].retryable).assertTrue();
    });
    it('requires confirmation for past time without resolver call', 0, async () => {
      const fixtures = new Map<string, string>();
      fixtures.set('input', '{"content":"带电脑","triggerType":"TIME","triggerTime":"1970-01-01T00:00:00.500Z","sceneName":null,"ambiguous":false}');
      const resolver = new TestResolver();
      const outcome = await new DefaultAIService(new FakeAIModelProvider(fixtures), resolver).parseReminder('input', context);
      expect(outcome.status).assertEqual(AIParseStatus.NEEDS_CONFIRMATION);
      expect(outcome.issues[0].code).assertEqual(AIParseIssueCode.INVALID_TIME);
      expect(resolver.calls).assertEqual(0);
    });
    it('fails on malformed JSON without exposing a draft', 0, async () => {
      const fixtures = new Map<string, string>();
      fixtures.set('input', 'not json');
      const outcome = await new DefaultAIService(new FakeAIModelProvider(fixtures), new TestResolver()).parseReminder('input', context);
      expect(outcome.status).assertEqual(AIParseStatus.FAILED);
      expect(outcome.issues[0].code).assertEqual(AIParseIssueCode.INVALID_JSON);
      expect(outcome.draft).assertUndefined();
    });
    it('requires confirmation for scene not found with a partial draft (D9)', 0, async () => {
      const fixtures = new Map<string, string>();
      fixtures.set('input', '{"content":"带电脑","triggerType":"LOCATION","triggerTime":null,"sceneName":"实验室","ambiguous":false}');
      const resolver = new TestResolver();
      resolver.result = { status: SceneResolveStatus.NOT_FOUND, candidates: [] };
      const outcome = await new DefaultAIService(new FakeAIModelProvider(fixtures), resolver).parseReminder('input', context);
      expect(outcome.status).assertEqual(AIParseStatus.NEEDS_CONFIRMATION);
      // D9：地点未解析也回填部分草稿，编辑台据此预填并用地点名引导选择/新建
      expect(outcome.draft?.content).assertEqual('带电脑');
      expect(outcome.draft?.triggerType).assertEqual(TriggerType.LOCATION);
      expect(outcome.draft?.sceneName).assertEqual('实验室');
      expect(outcome.draft?.sceneId).assertUndefined();
      expect(outcome.issues[0].code).assertEqual(AIParseIssueCode.UNRESOLVED_LOCATION);
    });
    it('downgrades BOTH to TIME when scene is not saved and keeps place in content', 0, async () => {
      // 模型漏判：把未保存地点“医院”拆进了 sceneName 并输出 BOTH
      const fixtures = new Map<string, string>();
      fixtures.set('input', '{"content":"去体检","triggerType":"BOTH","triggerTime":"1970-01-01T08:00:02+08:00","sceneName":"医院","ambiguous":false}');
      const resolver = new TestResolver();
      resolver.result = { status: SceneResolveStatus.NOT_FOUND, candidates: [] };
      const outcome = await new DefaultAIService(new FakeAIModelProvider(fixtures), resolver).parseReminder('input', context);
      expect(outcome.status).assertEqual(AIParseStatus.READY);
      expect(outcome.draft?.triggerType).assertEqual(TriggerType.TIME);
      expect(outcome.draft?.sceneId).assertUndefined();
      expect(outcome.draft?.sceneName).assertUndefined();
      // 地点留回内容，不丢信息
      expect(outcome.draft?.content.includes('医院')).assertTrue();
      expect(outcome.draft?.content.includes('体检')).assertTrue();
      expect(outcome.draft?.triggerTime).assertEqual(2000);
    });
    it('downgrades BOTH to TIME on ambiguous scene without losing content', 0, async () => {
      const fixtures = new Map<string, string>();
      fixtures.set('input', '{"content":"开会","triggerType":"BOTH","triggerTime":"1970-01-01T08:00:02+08:00","sceneName":"实验室","ambiguous":false}');
      const resolver = new TestResolver();
      resolver.result = { status: SceneResolveStatus.AMBIGUOUS, candidates: [{ id: 'a', name: '实验室' }, { id: 'b', name: '实验室' }] };
      const outcome = await new DefaultAIService(new FakeAIModelProvider(fixtures), resolver).parseReminder('input', context);
      expect(outcome.status).assertEqual(AIParseStatus.READY);
      expect(outcome.draft?.triggerType).assertEqual(TriggerType.TIME);
      expect(outcome.draft?.content.includes('实验室')).assertTrue();
    });
    it('keeps BOTH unchanged when scene resolves normally', 0, async () => {
      const fixtures = new Map<string, string>();
      fixtures.set('input', '{"content":"带电脑","triggerType":"BOTH","triggerTime":"1970-01-01T08:00:02+08:00","sceneName":"实验室","ambiguous":false}');
      const resolver = new TestResolver();
      const outcome = await new DefaultAIService(new FakeAIModelProvider(fixtures), resolver).parseReminder('input', context);
      expect(outcome.status).assertEqual(AIParseStatus.READY);
      expect(outcome.draft?.triggerType).assertEqual(TriggerType.BOTH);
      expect(outcome.draft?.sceneId).assertEqual('lab-1');
      expect(outcome.draft?.content).assertEqual('带电脑');
    });
    it('contains unexpected provider exception', 0, async () => {
      const outcome = await new DefaultAIService(new ThrowingProvider(), new TestResolver()).parseReminder('input', context);
      expect(outcome.status).assertEqual(AIParseStatus.FAILED);
      expect(outcome.issues[0].code).assertEqual(AIParseIssueCode.PROVIDER_ERROR);
      expect(outcome.issues[0].message.includes('private')).assertFalse();
    });
    it('fails on invalid caller context instead of asking user to edit text', 0, async () => {
      const badContext: AIParseContext = { now: Number.NaN, timeZone: 'Asia/Shanghai', locale: 'zh-CN' };
      const outcome = await new DefaultAIService(new ThrowingProvider(), new TestResolver()).parseReminder('input', badContext);
      expect(outcome.status).assertEqual(AIParseStatus.FAILED);
      expect(outcome.issues[0].field).assertEqual('now');
      expect(outcome.draft).assertUndefined();
    });
    it('fails retryably when the provider exceeds the timeout budget', 0, async () => {
      const outcome = await new DefaultAIService(new HangingProvider(), new TestResolver(), 30).parseReminder('input', context);
      expect(outcome.status).assertEqual(AIParseStatus.FAILED);
      expect(outcome.issues[0].code).assertEqual(AIParseIssueCode.NETWORK_ERROR);
      expect(outcome.issues[0].retryable).assertTrue();
      expect(outcome.draft).assertUndefined();
    });
    it('accepts markdown-fenced responses and falls back to the default timeout budget', 0, async () => {
      const fixtures = new Map<string, string>();
      fixtures.set('input', '```json\n{"content":"带电脑","triggerType":"BOTH","triggerTime":"1970-01-01T08:00:02+08:00","sceneName":"实验室","ambiguous":false}\n```');
      const outcome = await new DefaultAIService(new FakeAIModelProvider(fixtures), new TestResolver(), -5).parseReminder('input', context);
      expect(outcome.status).assertEqual(AIParseStatus.READY);
      expect(outcome.draft?.triggerTime).assertEqual(2000);
    });
  });
}
