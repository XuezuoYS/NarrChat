import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:narrchat/providers/prompt_settings_provider.dart';
import 'package:narrchat/services/local_config_service.dart';

/// 提示词输出行为设置（「每轮全量重写角色状态栏」）：默认关闭、读取 / 持久化、
/// 非法类型回落与构造注入。
void main() {
  late Directory tempRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('narrchat_prompt_');
    LocalConfigService.testRootOverride = tempRoot.path;
    LocalConfigService.resetForTest();
  });

  tearDown(() async {
    LocalConfigService.testRootOverride = null;
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('默认关闭；读取缺失 / 非法类型都回落关闭，且读取不写盘', () async {
    final provider = PromptSettingsProvider();
    expect(provider.fullCharacterStateRewrite, isFalse);

    await provider.load();
    expect(provider.fullCharacterStateRewrite, isFalse);
    final config = await LocalConfigService.read();
    expect(
      config.containsKey(PromptSettingsProvider.keyFullCharacterStateRewrite),
      isFalse,
      reason: 'load 不物化配置键',
    );

    await LocalConfigService.update({
      PromptSettingsProvider.keyFullCharacterStateRewrite: 'yes',
    });
    final dirty = PromptSettingsProvider();
    await dirty.load();
    expect(dirty.fullCharacterStateRewrite, isFalse);
  });

  test('读取 true 生效', () async {
    await LocalConfigService.update({
      PromptSettingsProvider.keyFullCharacterStateRewrite: true,
    });
    final provider = PromptSettingsProvider();
    await provider.load();
    expect(provider.fullCharacterStateRewrite, isTrue);
  });

  test('切换：通知 + 持久化；同值不重复通知', () async {
    final provider = PromptSettingsProvider();
    var notified = 0;
    provider.addListener(() => notified++);

    expect(await provider.setFullCharacterStateRewrite(true), isTrue);
    expect(provider.fullCharacterStateRewrite, isTrue);
    expect(notified, 1);
    expect(
      (await LocalConfigService.read())[PromptSettingsProvider
          .keyFullCharacterStateRewrite],
      isTrue,
    );

    expect(await provider.setFullCharacterStateRewrite(true), isTrue);
    expect(notified, 1, reason: '同值不重复通知');

    // 持久化后重新加载（模拟重启）仍为开。
    final reloaded = PromptSettingsProvider();
    await reloaded.load();
    expect(reloaded.fullCharacterStateRewrite, isTrue);

    expect(await provider.setFullCharacterStateRewrite(false), isTrue);
    expect(provider.fullCharacterStateRewrite, isFalse);
    expect(notified, 2);
    final cleared = await LocalConfigService.read();
    expect(
      cleared[PromptSettingsProvider.keyFullCharacterStateRewrite],
      isFalse,
    );
  });

  test('构造注入初值（不触碰真实配置）', () {
    final provider = PromptSettingsProvider(
      initialFullCharacterStateRewrite: true,
    );
    expect(provider.fullCharacterStateRewrite, isTrue);
  });
}
