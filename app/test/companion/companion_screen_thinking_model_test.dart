import 'dart:ui';

import 'package:dsh_app/companion/companion_agent.dart';
import 'package:dsh_app/companion/companion_screen_pace.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/companion/companion_page.dart' show companionScreenSilentMessage;
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const selection = ModelSelection(provider: 'openai-compatible', model: 'qwen4-35b-a3b');

  test('screen classification and aside output token budgets leave headroom for thinking models', () {
    expect(companionScreenClassifyMaxTokens, greaterThanOrEqualTo(2048));
    expect(companionScreenClassifyMaxTokens, lessThanOrEqualTo(3000));
    expect(companionScreenAsideMaxTokens, greaterThanOrEqualTo(2048));
    expect(companionScreenAsideMaxTokens, lessThanOrEqualTo(4000));
  });

  test('companionStripThinkingTags strips inline and orphan <think> blocks', () {
    expect(
      companionStripThinkingTags('<think>先看看画面里有 {"type":"screen_observation"} 信息</think>\n好家伙，这代码又报错了'),
      '好家伙，这代码又报错了',
    );
    expect(
      companionStripThinkingTags('思考过程残留...</THINK>\n[表情:surprised]真巧'),
      '[表情:surprised]真巧',
    );
    expect(companionStripThinkingTags('普通回复不受影响'), '普通回复不受影响');
  });

  test('companionParseScreenJson handles thinking blocks containing JSON and trailing commentary', () {
    const raw =
        '<think>分析 screen_observation: {"type":"screen_observation","app":"vscode"}，画面里在修 bug。</think>\n'
        '```json\n'
        '{"scene":"coding","mood":"focused","salience":0.82,"busy":false,"quip":"这个报错看着挺眼熟","saw":"NullPointerException","emotion":"surprised"}\n'
        '```';
    final parsed = companionParseScreenJson(raw, selection);
    expect(parsed, isNotNull);
    final reading = CompanionScreenReading.parse(parsed!.reading);
    expect(reading, isNotNull);
    expect(reading!.scene, 'coding');
    expect(reading.quip, '这个报错看着挺眼熟');
    expect(reading.emotion, 'surprised');
  });

  test('companionParseScreenJson falls back to last balanced valid JSON object when outer span has extra braces', () {
    const raw =
        '前面提到了 {"ignored": true} 之后再给出结果：\n'
        '{"scene":"video","mood":"relaxed","salience":0.7,"busy":false,"quip":"这一段剪辑节奏挺带感","saw":"B站","emotion":"happy"}';
    final parsed = companionParseScreenJson(raw, selection);
    expect(parsed, isNotNull);
    final reading = CompanionScreenReading.parse(parsed!.reading);
    expect(reading, isNotNull);
    expect(reading!.scene, 'video');
    expect(reading.quip, '这一段剪辑节奏挺带感');
  });

  test('companionScreenSilentMessage includes diagnostic detail only for request_failed', () {
    final zh = lookupL10n(const Locale('zh', 'CN'));
    final en = lookupL10n(const Locale('en'));
    expect(
      companionScreenSilentMessage(zh, 'request_failed', detail: 'vision:max_tokens|text:host_unavailable:max_tokens'),
      contains('vision:max_tokens|text:host_unavailable:max_tokens'),
    );
    expect(
      companionScreenSilentMessage(en, 'request_failed', detail: 'vision:http_400'),
      contains('vision:http_400'),
    );
    expect(companionScreenSilentMessage(zh, 'request_failed'), isNot(contains('（')));
    expect(companionScreenSilentMessage(zh, 'quota', detail: 'ignored'), zh.companionScreenSilentQuota);
  });
}
