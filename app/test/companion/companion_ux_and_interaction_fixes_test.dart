import 'dart:async';
import 'dart:io';

import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/ui/companion/companion_chrome.dart';
import 'package:dsh_app/ui/companion/companion_log.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('CompanionSpeech renders compact width for short lines and expands for long lines', (tester) async {
    Future<double> pumpAndMeasure(String text) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: SizedBox(
              width: 390,
              child: CompanionSpeech(
                text: text,
                speakerName: '奶牛猫',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(CompanionSpeech), findsOneWidget);
      expect(find.text('奶牛猫'), findsOneWidget);
      return tester.getSize(find.text(text)).width;
    }

    final shortW = await pumpAndMeasure('嗯，怎么了？');
    final longW = await pumpAndMeasure('这是一段比较长的回复内容，超过二十八个字符后应该自动切换到完整宽度气泡，以便多行舒适阅读并支持向上回拉查看历史记录。');
    expect(shortW, lessThan(longW));
  });

  testWidgets('CompanionLog humanizes raw screen step label in Chinese', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: CompanionLog(
            layout: CompanionLogLayout.full,
            name: '奶牛猫',
            entries: const [
              CompanionLogEntry.did('screen', code: true),
              CompanionLogEntry.did('screen', code: true),
              CompanionLogEntry.her('看到你在写代码呢'),
            ],
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('查看了屏幕'), findsOneWidget);
    expect(find.text('2 步'), findsOneWidget);
    expect(find.text('screen'), findsNothing);
  });

  test('CompanionSpeaker.cancelPreview aborts an in-flight preview owned by that token', () async {
    final fetchStarted = Completer<void>();
    final fetchGate = Completer<http.Response>();
    final root = await Directory.systemTemp.createTemp('dsh-preview-cancel-');
    addTearDown(() async {
      try {
        await root.delete(recursive: true);
      } on FileSystemException {}
    });

    final speaker = CompanionSpeaker(
      CompanionVoice(),
      () => MockClient((_) {
        if (!fetchStarted.isCompleted) fetchStarted.complete();
        return fetchGate.future;
      }),
      () async => root,
    );
    addTearDown(speaker.dispose);

    const settings = CompanionVoiceSettings(
      source: CompanionVoiceSource.openai,
      openaiBase: 'https://tts.example.com/v1',
      openaiKey: 'test-key',
      openaiModel: 'tts-1',
      openaiVoice: 'alloy',
    );

    final future = speaker.preview(settings, '你好呀', token: 42);
    await fetchStarted.future;
    // Cancelling with a non-matching token does not abort the preview.
    speaker.cancelPreview(99);
    // Cancelling with the matching token invalidates the preview.
    speaker.cancelPreview(42);
    fetchGate.complete(http.Response.bytes(const [0x52, 0x49, 0x46, 0x46], 200));

    final err = await future;
    expect(err, 'cancelled');
  });

  test('stage.js contains prop re-entry guard, held emotion cleanup, pan clamp, drag gesture and resetView', () {
    final js = File('assets/companion/stage.js').readAsStringSync();
    expect(js, contains('function finishHeldEmotion()'));
    expect(js, contains('resetView: () =>'));
    expect(js, contains("gesture: 'drag'"));
    expect(js, contains('if (home.show)'));
    expect(js, contains('const maxPan ='));
  });

  test('PetOverlay.kt delays resident single tap by doubleTapTimeout and cancels on doubleTap/drag', () {
    final kt = File('android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pet/PetOverlay.kt').readAsStringSync();
    expect(kt, contains('private var pendingResidentAsk: Runnable? = null'));
    expect(kt, contains('private fun cancelPendingResidentAsk()'));
    expect(kt, contains('ViewConfiguration.getDoubleTapTimeout()'));
  });
}
