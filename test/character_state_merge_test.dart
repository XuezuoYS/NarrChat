import 'package:flutter_test/flutter_test.dart';

import 'package:narrchat/services/character_state_merge.dart';

/// 角色状态增量合并（默认模式）的纯逻辑测试。
///
/// 覆盖：整块替换、新增角色 / 类别、同名全局唯一、删除标记的严格匹配、
/// 未出场角色保留、无类别兜底、标点保留与格式规范化。
void main() {
  /// 紧凑写法（无空行）：顺便验证合并后会规范成空行格式。
  const compactBase =
      '# 主角\n'
      '## 林远\n'
      '- 气血：80\n'
      '## 苏浅浅\n'
      '- 心情：平静\n'
      '# NPC\n'
      '## 赵浩\n'
      '- 身份：店小二';

  group('删除标记', () {
    test('标准写法与任意空白都可删', () {
      expect(CharacterStateMerge.isDeleteBlock('<<< Delete. >>>'), isTrue);
      expect(CharacterStateMerge.isDeleteBlock('<<<Delete.>>>'), isTrue);
      expect(
        CharacterStateMerge.isDeleteBlock('  <<<  Delete.  >>>  '),
        isTrue,
      );
      expect(
        CharacterStateMerge.isDeleteBlock('\n<<<\tDelete.\n>>>\n'),
        isTrue,
      );
      expect(CharacterStateMerge.isDeleteBlock('<<<　Delete.　>>>'), isTrue);
    });

    test('大小写 / 全半角 / 附带文字一律不算删除', () {
      expect(CharacterStateMerge.isDeleteBlock('<<< delete. >>>'), isFalse);
      expect(CharacterStateMerge.isDeleteBlock('＜＜＜ Delete. ＞＞＞'), isFalse);
      expect(
        CharacterStateMerge.isDeleteBlock('<<< Delete. >>>\n（已退场）'),
        isFalse,
      );
      expect(CharacterStateMerge.isDeleteBlock('说明：<<< Delete. >>>'), isFalse);
      expect(CharacterStateMerge.isDeleteBlock('<<<Delete>>>'), isFalse);
    });
  });

  group('更新 / 新增', () {
    test('增量完全为空：原样返回上一轮，不做重排', () {
      expect(
        CharacterStateMerge.apply(base: compactBase, delta: ''),
        compactBase,
      );
      expect(
        CharacterStateMerge.apply(base: compactBase, delta: '  \n '),
        compactBase,
      );
    });

    test('更新已有角色：整块替换正文，其它角色原样保留', () {
      const delta = '# 主角\n## 林远\n- 气血：70\n- 状态：负伤';
      final merged = CharacterStateMerge.apply(base: compactBase, delta: delta);
      expect(merged, '''
# 主角

## 林远

- 气血：70
- 状态：负伤

## 苏浅浅

- 心情：平静

# NPC

## 赵浩

- 身份：店小二''');
    });

    test('新增角色：追加到所属类别末尾', () {
      const delta = '# 主角\n## 顾青\n- 身份：剑修';
      final merged = CharacterStateMerge.apply(base: compactBase, delta: delta);
      expect(merged, '''
# 主角

## 林远

- 气血：80

## 苏浅浅

- 心情：平静

## 顾青

- 身份：剑修

# NPC

## 赵浩

- 身份：店小二''');
    });

    test('空正文跳过：不覆盖也不新增', () {
      const delta = '# 主角\n## 林远\n\n## 顾青\n';
      expect(
        CharacterStateMerge.apply(base: compactBase, delta: delta),
        compactBase,
        reason: '没有实际改动 → 原样返回',
      );
    });

    test('同一角色在增量里出现两次：后者胜出', () {
      const delta = '# 主角\n## 林远\n- 气血：70\n## 林远\n- 气血：60';
      final merged = CharacterStateMerge.apply(base: compactBase, delta: delta);
      expect(merged, contains('- 气血：60'));
      expect(merged, isNot(contains('- 气血：70')));
      expect(RegExp(r'^## 林远$', multiLine: true).allMatches(merged).length, 1);
    });
  });

  group('类别', () {
    test('新类别按本书角色类别顺序插入，未知类别追加到末尾', () {
      const delta =
          '# 女主角\n## 顾青\n- 身份：剑修\n'
          '# 彩蛋\n## 小猫\n- 状态：困';
      final merged = CharacterStateMerge.apply(
        base: compactBase,
        delta: delta,
        categoryOrder: const ['主角', '女主角', 'NPC'],
      );
      expect(merged.indexOf('# 主角'), lessThan(merged.indexOf('# 女主角')));
      expect(merged.indexOf('# 女主角'), lessThan(merged.indexOf('# NPC')));
      expect(merged.indexOf('# NPC'), lessThan(merged.indexOf('# 彩蛋')));
      expect(merged, contains('# 女主角\n\n## 顾青'));
    });

    test('类别标题与首个角色之间的备注保留', () {
      const base = '# 主角\n（本类别为主视角）\n## 林远\n- 气血：80';
      final merged = CharacterStateMerge.apply(
        base: base,
        delta: '# 主角\n## 林远\n- 气血：70',
      );
      expect(merged, contains('（本类别为主视角）'));
      expect(merged, contains('- 气血：70'));
    });

    test('类别 / 角色名中的标点原样保留', () {
      const base = '# 反派（暗线）\n## 赵·浩\n- 身份：卧底';
      const delta =
          '# 反派（暗线）\n## 赵·浩\n- 身份：暴露\n'
          '# 新类别·测试\n## 林（小）远\n- 状态：未知';
      final merged = CharacterStateMerge.apply(base: base, delta: delta);
      expect(merged, contains('# 反派（暗线）'));
      expect(merged, contains('## 赵·浩'));
      expect(merged, contains('- 身份：暴露'));
      expect(merged, contains('# 新类别·测试'));
      expect(merged, contains('## 林（小）远'));
    });
  });

  group('同名全局唯一', () {
    test('同名跨类别：原地更新并保留原类别，不产生重复', () {
      const delta = '# 女主角\n## 苏浅浅\n- 心情：紧张';
      final merged = CharacterStateMerge.apply(base: compactBase, delta: delta);
      expect(merged, isNot(contains('# 女主角')));
      expect(RegExp(r'^## 苏浅浅$', multiLine: true).allMatches(merged).length, 1);
      expect(merged, contains('# 主角\n\n## 林远'));
      expect(merged, contains('## 苏浅浅\n\n- 心情：紧张'));
    });

    test('删除同名：删除全部同名条目，空类别一并移除', () {
      const duplicateBase =
          '# 主角\n## 林远\n- 气血：80\n'
          '# NPC\n## 林远\n- 身份：路人\n## 赵浩\n- 身份：店小二';
      final merged = CharacterStateMerge.apply(
        base: duplicateBase,
        delta: '# NPC\n## 林远\n<<< Delete. >>>',
      );
      expect(merged, isNot(contains('## 林远')));
      expect(merged, isNot(contains('# 主角')));
      expect(merged, contains('## 赵浩'));
    });

    test('删除不存在的角色：无改动，原样返回', () {
      const delta = '# NPC\n## 不存在\n<<< Delete. >>>';
      expect(
        CharacterStateMerge.apply(base: compactBase, delta: delta),
        compactBase,
      );
    });
  });

  group('无类别兜底与换行', () {
    test('无类别角色保留在最前；新增无类别角色也放最前', () {
      const base = '## 林远\n- 气血：80\n# 主角\n## 苏浅浅\n- 心情：平静';
      const delta = '## 林远\n- 气血：70\n## 顾青\n- 状态：新';
      final merged = CharacterStateMerge.apply(base: base, delta: delta);
      expect(merged.indexOf('## 林远'), 0);
      expect(merged.indexOf('## 顾青'), greaterThan(merged.indexOf('## 林远')));
      expect(merged.indexOf('# 主角'), greaterThan(merged.indexOf('## 顾青')));
      expect(merged, contains('- 气血：70'));
      expect(merged, contains('## 苏浅浅'));
    });

    test('空上一轮：直接规范化增量', () {
      const delta = '# 主角\n## 林远\n- 气血：80';
      expect(
        CharacterStateMerge.apply(base: '', delta: delta),
        '# 主角\n\n## 林远\n\n- 气血：80',
      );
    });

    test('CRLF 输入也能解析并输出规范换行', () {
      const base = '# 主角\r\n## 林远\r\n- 气血：80';
      const delta = '# 主角\r\n## 林远\r\n- 气血：70';
      expect(
        CharacterStateMerge.apply(base: base, delta: delta),
        '# 主角\n\n## 林远\n\n- 气血：70',
      );
    });
  });

  group('删除标记在合并中的严格性', () {
    test('空白变体都删；大小写 / 全半角 / 附加文字都不删', () {
      for (final marker in const [
        '<<< Delete. >>>',
        '<<<Delete.>>>',
        '\n<<<\tDelete.\n>>>\n',
        '<<<　Delete.　>>>',
      ]) {
        final merged = CharacterStateMerge.apply(
          base: compactBase,
          delta: '# NPC\n## 赵浩\n$marker',
        );
        expect(merged, isNot(contains('赵浩')), reason: marker);
        expect(merged, isNot(contains('# NPC')), reason: '类别空了要一起移除');
        expect(merged, contains('林远'));
      }

      for (final body in const [
        '<<< delete. >>>',
        '＜＜＜ Delete. ＞＞＞',
        '<<< Delete. >>>\n（已退场）',
      ]) {
        final merged = CharacterStateMerge.apply(
          base: compactBase,
          delta: '# NPC\n## 赵浩\n$body',
        );
        expect(merged, contains('## 赵浩'), reason: body);
        expect(merged, contains(body), reason: body);
      }
    });
  });

  group('merge 角色名单', () {
    test('变更 / 新增 / 删除同时出现，文本与 apply 一致', () {
      const delta =
          '# 主角\n## 林远\n- 气血：70\n'
          '## 顾青\n- 身份：剑修\n'
          '# NPC\n## 赵浩\n<<< Delete. >>>';
      final result = CharacterStateMerge.merge(base: compactBase, delta: delta);
      expect(result.changedNames, ['林远']);
      expect(result.addedNames, ['顾青']);
      expect(result.deletedNames, ['赵浩']);
      expect(
        result.text,
        CharacterStateMerge.apply(base: compactBase, delta: delta),
      );
    });

    test('正文相同 → 名单为空且原文返回', () {
      final result = CharacterStateMerge.merge(
        base: compactBase,
        delta: '# 主角\n## 林远\n- 气血：80',
      );
      expect(result.changedNames, isEmpty);
      expect(result.addedNames, isEmpty);
      expect(result.deletedNames, isEmpty);
      expect(result.text, compactBase);
    });

    test('同一角色在增量里重复出现只记一次', () {
      final result = CharacterStateMerge.merge(
        base: compactBase,
        delta: '# 主角\n## 林远\n- 气血：70\n## 林远\n- 气血：60',
      );
      expect(result.changedNames, ['林远']);
      expect(result.addedNames, isEmpty);
      expect(result.deletedNames, isEmpty);
    });

    test('删除不存在的角色不进名单', () {
      final result = CharacterStateMerge.merge(
        base: compactBase,
        delta: '# NPC\n## 不存在\n<<< Delete. >>>',
      );
      expect(result.deletedNames, isEmpty);
      expect(result.text, compactBase);
    });

    test('空增量 → 原文 + 空名单', () {
      final result = CharacterStateMerge.merge(
        base: compactBase,
        delta: '  \n ',
      );
      expect(result.text, compactBase);
      expect(result.changedNames, isEmpty);
      expect(result.addedNames, isEmpty);
      expect(result.deletedNames, isEmpty);
    });
  });
}
