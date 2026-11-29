import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/models/branch.dart';
import 'package:narrchat/models/round_generation.dart';
import 'package:narrchat/services/bookmark_jump.dart';

/// 书签跳转的纯逻辑规则：不碰库，只验“该判成什么状态、要激活哪些代”。
void main() {
  final epoch = DateTime.utc(2026, 1, 1);

  RoundMeta meta(
    String uuid, {
    String? father,
    String branch = '',
    int index = 1,
    int serial = 1,
    bool using = false,
  }) {
    return RoundMeta(
      uuid: uuid,
      fatherUuid: father,
      branchUuid: branch,
      roundIndex: index,
      roundSerialNum: serial,
      isUsing: using,
      operatedAt: epoch,
    );
  }

  Branch branch(String uuid, {String name = '如果'}) => Branch(
    branchUuid: uuid,
    branchName: name,
    createdAt: epoch,
    updatedAt: epoch,
  );

  test('已在活动链上：active，不需要激活路径', () {
    final check = BookmarkJumpPlanner.check(
      all: [
        meta('g1', using: true),
        meta('g2', father: 'g1', index: 2, using: true),
      ],
      branches: const [],
      workingBranch: '',
      targetUuid: 'g2',
    );
    expect(check.kind, BookmarkJumpKind.active);
    expect(check.roundIndex, 2);
    expect(check.targetSerial, 1);
    expect(check.changes, isEmpty);
    expect(check.activationPath, isEmpty);
    expect(check.branchWillSwitch, isFalse);
  });

  test('同轮换了另一代：inactive，列出这一轮的当前代 → 书签代', () {
    final check = BookmarkJumpPlanner.check(
      all: [meta('g1a', serial: 1, using: true), meta('g1b', serial: 2)],
      branches: const [],
      workingBranch: '',
      targetUuid: 'g1b',
    );
    expect(check.kind, BookmarkJumpKind.inactive);
    expect(check.activationPath, ['g1b']);
    expect(check.changes, hasLength(1));
    expect(check.changes.single.roundIndex, 1);
    expect(check.changes.single.currentSerial, 1);
    expect(check.changes.single.targetSerial, 2);
  });

  test('链首换版 + 后代目标：只列出真正会改选中的轮', () {
    final check = BookmarkJumpPlanner.check(
      all: [
        meta('g1a', serial: 1, using: true),
        meta('g1b', serial: 2),
        meta('g2a', father: 'g1a', index: 2, serial: 1, using: true),
        meta('g2b', father: 'g1b', index: 2, serial: 1, using: true),
      ],
      branches: const [],
      workingBranch: '',
      targetUuid: 'g2b',
    );
    expect(check.kind, BookmarkJumpKind.inactive);
    expect(check.activationPath, ['g1b', 'g2b']);
    expect(check.changes, hasLength(1), reason: '第 2 轮组内只有 g2b，本来就“选中”，不用列');
    expect(check.changes.single.roundIndex, 1);
    expect(check.changes.single.currentSerial, 1);
    expect(check.changes.single.targetSerial, 2);
  });

  test('祖先和目标同组都要换：改动列表按轮号升序列出两条', () {
    final check = BookmarkJumpPlanner.check(
      all: [
        meta('g1a', serial: 1, using: true),
        meta('g1b', serial: 2),
        meta('g2a', father: 'g1a', index: 2, serial: 1, using: true),
        meta('g2b', father: 'g1b', index: 2, serial: 1, using: true),
        meta('g2c', father: 'g1b', index: 2, serial: 2),
      ],
      branches: const [],
      workingBranch: '',
      targetUuid: 'g2c',
    );
    expect(check.kind, BookmarkJumpKind.inactive);
    expect(check.activationPath, ['g1b', 'g2c']);
    expect(check.changes.map((c) => c.roundIndex), [1, 2]);
    expect(check.changes[0].currentSerial, 1);
    expect(check.changes[0].targetSerial, 2);
    expect(check.changes[1].currentSerial, 1);
    expect(check.changes[1].targetSerial, 2);
  });

  test('书签在别的分支：inactive + 会切换分支；分支内已是激活状态时无改动轮', () {
    final check = BookmarkJumpPlanner.check(
      all: [
        meta('g1', using: true),
        meta('g2', father: 'g1', index: 2, using: true),
        meta('h2', branch: 'br1', index: 2, using: true),
      ],
      branches: [branch('br1', name: '如果')],
      workingBranch: '',
      targetUuid: 'h2',
    );
    expect(check.kind, BookmarkJumpKind.inactive);
    expect(check.branchWillSwitch, isTrue);
    expect(check.targetBranchName, '如果');
    expect(check.currentBranchName, Branch.defaultBranchName);
    expect(check.changes, isEmpty);
    expect(check.activationPath, ['h2']);
  });

  test('书签在别的分支且组内未选中：列出该分支内要改的轮', () {
    final check = BookmarkJumpPlanner.check(
      all: [
        meta('g1', using: true),
        meta('h1', branch: 'br1', using: true),
        meta(
          'h2a',
          father: 'h1',
          branch: 'br1',
          index: 2,
          serial: 1,
          using: true,
        ),
        meta('h2b', father: 'h1', branch: 'br1', index: 2, serial: 2),
      ],
      branches: [branch('br1')],
      workingBranch: '',
      targetUuid: 'h2b',
    );
    expect(check.kind, BookmarkJumpKind.inactive);
    expect(check.branchWillSwitch, isTrue);
    expect(check.activationPath, ['h1', 'h2b']);
    expect(check.changes.single.roundIndex, 2);
    expect(check.changes.single.currentSerial, 1);
    expect(check.changes.single.targetSerial, 2);
  });

  test('uuid 找不到：missing', () {
    final check = BookmarkJumpPlanner.check(
      all: [meta('g1', using: true)],
      branches: const [],
      workingBranch: '',
      targetUuid: 'gone',
    );
    expect(check.kind, BookmarkJumpKind.missing);
    expect(check.roundIndex, isNull);
    expect(check.activationPath, isEmpty);
  });

  test('父代被删：unreachable，不能靠激活修回来', () {
    final check = BookmarkJumpPlanner.check(
      all: [meta('g2', father: 'gone', index: 2, using: true)],
      branches: const [],
      workingBranch: '',
      targetUuid: 'g2',
    );
    expect(check.kind, BookmarkJumpKind.unreachable);
  });

  test('父代跨分支：unreachable', () {
    final check = BookmarkJumpPlanner.check(
      all: [
        meta('g1'),
        meta('h2', father: 'g1', branch: 'br1', index: 2, using: true),
      ],
      branches: [branch('br1')],
      workingBranch: '',
      targetUuid: 'h2',
    );
    expect(check.kind, BookmarkJumpKind.unreachable);
  });

  test('父指针成环：unreachable（不会卡死）', () {
    final check = BookmarkJumpPlanner.check(
      all: [
        meta('a', father: 'b'),
        meta('b', father: 'a', index: 2),
      ],
      branches: const [],
      workingBranch: '',
      targetUuid: 'a',
    );
    expect(check.kind, BookmarkJumpKind.unreachable);
  });

  test('组内一个 is_using 都没有：按序号最大者算当前代', () {
    final check = BookmarkJumpPlanner.check(
      all: [meta('g1a', serial: 1), meta('g1b', serial: 2)],
      branches: const [],
      workingBranch: '',
      targetUuid: 'g1a',
    );
    expect(check.kind, BookmarkJumpKind.inactive);
    expect(check.changes.single.currentSerial, 2);
    expect(check.changes.single.targetSerial, 1);
  });
}
