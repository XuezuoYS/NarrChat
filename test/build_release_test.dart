// tool/build_release.dart 纯函数 / 文件工具的单元测试
// （版本解析 / 自增 / pubspec 同步 / 目录布局 / VC++ 运行库）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../tool/build_release.dart';

void main() {
  group('parseReleaseYaml', () {
    test('解析正常文件（含注释）', () {
      const raw = '''
# 注释行
version: 1.1.3
build: 7
''';
      final cfg = parseReleaseYaml(raw);
      expect(cfg.version, '1.1.3');
      expect(cfg.build, 7);
    });

    test('缺失字段回退默认值', () {
      final cfg = parseReleaseYaml('# 只有注释\n');
      expect(cfg.version, '1.0.0');
      expect(cfg.build, 1);
    });

    test('字段顺序无关、容忍缩进', () {
      final cfg = parseReleaseYaml('build: 12\nversion: 2.0.0\n');
      expect(cfg.version, '2.0.0');
      expect(cfg.build, 12);
    });

    test('build 非数字回退默认', () {
      final cfg = parseReleaseYaml('version: 1.0.0\nbuild: abc\n');
      expect(cfg.build, 1);
    });

    test('version 带内联注释只取字段值', () {
      final cfg = parseReleaseYaml('version: 1.2.3 # 注释\nbuild: 4\n');
      expect(cfg.version, '1.2.3');
      expect(cfg.build, 4);
    });

    test('解析 beta / rc 版本号', () {
      expect(
        parseReleaseYaml('version: 3.4.0-beta.2\nbuild: 9\n').version,
        '3.4.0-beta.2',
      );
      expect(
        parseReleaseYaml('version: 3.4.0-rc.1\nbuild: 9\n').version,
        '3.4.0-rc.1',
      );
    });
  });

  group('setVersionInYaml', () {
    test('更新版本号并保留 build', () {
      const raw = 'version: 1.1.3\nbuild: 7\n';
      final out = setVersionInYaml(raw, '2.0.0');
      expect(out, contains('version: 2.0.0'));
      expect(out, contains('build: 7'));
    });

    test('未找到 version 行时原样返回', () {
      const raw = 'build: 7\n';
      expect(setVersionInYaml(raw, '2.0.0'), raw);
    });

    test('写入 beta / rc 版本号', () {
      const raw = 'version: 3.3.0\nbuild: 7\n';
      final beta = setVersionInYaml(raw, '3.4.0-beta.1');
      expect(beta, contains('version: 3.4.0-beta.1'));
      expect(beta, contains('build: 7'));
      expect(
        setVersionInYaml(raw, '3.4.0-rc.1'),
        contains('version: 3.4.0-rc.1'),
      );
    });
  });

  group('bumpBuildInYaml', () {
    test('自增并保留注释与 version', () {
      const raw = '# 版本\nversion: 1.1.3\nbuild: 7\n';
      final out = bumpBuildInYaml(raw);
      expect(out, startsWith('# 版本'));
      expect(out, contains('version: 1.1.3'));
      expect(out, contains('build: 8'));
    });

    test('指定 newBuild', () {
      const raw = 'version: 1.1.3\nbuild: 7\n';
      expect(bumpBuildInYaml(raw, newBuild: 100), contains('build: 100'));
    });

    test('缺失 build 行时追加到末尾', () {
      const raw = 'version: 1.0.0\n';
      final out = bumpBuildInYaml(raw);
      expect(out, endsWith('build: 2\n'));
    });

    test('build 行带缩进也能更新', () {
      const raw = 'version: 1.0.0\n  build: 3\n';
      expect(bumpBuildInYaml(raw), contains('  build: 4'));
    });
  });

  group('pubspec 版本同步', () {
    test('buildPubspecVersion 拼装格式', () {
      expect(buildPubspecVersion('1.1.3', 8), '1.1.3+8');
    });

    test('syncPubspecVersion 更新 version 行', () {
      const raw =
          'name: narrchat\nversion: 1.0.0+1\nenvironment:\n  sdk: ^3.12.2\n';
      final out = syncPubspecVersion(raw, '1.1.3', 8);
      expect(out, contains('name: narrchat'));
      expect(out, contains('version: 1.1.3+8'));
      expect(out, contains('sdk: ^3.12.2'));
    });

    test('syncPubspecVersion 不误伤注释行', () {
      const raw =
          '# The following defines the version and build number\n'
          'version: 1.0.0+1\n';
      final out = syncPubspecVersion(raw, '2.0.0', 3);
      expect(
        out,
        contains('# The following defines the version and build number'),
      );
      expect(out, contains('version: 2.0.0+3'));
    });

    test('无 version 行时原样返回', () {
      const raw = 'name: narrchat\n';
      expect(syncPubspecVersion(raw, '1.1.3', 8), raw);
    });
  });

  group('ReleaseVersion（版本号解析）', () {
    test('解析正式版', () {
      final v = ReleaseVersion.tryParse('3.3.0')!;
      expect(v.major, 3);
      expect(v.minor, 3);
      expect(v.patch, 0);
      expect(v.isPrerelease, isFalse);
      expect(v.toString(), '3.3.0');
    });

    test('解析 beta / rc 版本并保留序号', () {
      final beta = ReleaseVersion.tryParse('3.4.0-beta.2')!;
      expect(beta.stage, PrereleaseStage.beta);
      expect(beta.stageNumber, 2);
      expect(beta.isPrerelease, isTrue);
      expect(beta.toString(), '3.4.0-beta.2');

      final rc = ReleaseVersion.tryParse('3.4.0-rc.10')!;
      expect(rc.stage, PrereleaseStage.rc);
      expect(rc.stageNumber, 10);
      expect(rc.toString(), '3.4.0-rc.10');
    });

    test('不规范写法返回 null', () {
      for (final raw in [
        '3.3',
        '3.3.0.1',
        'v3.3.0',
        '3.3.0-beta',
        '3.3.0-alpha.1',
        '3.3.0+120',
        '',
      ]) {
        expect(ReleaseVersion.tryParse(raw), isNull, reason: raw);
      }
    });
  });

  group('resolveNextVersion（交互式版本递增）', () {
    ReleaseVersion parse(String raw) => ReleaseVersion.tryParse(raw)!;

    test('0：正式版只升 build，版本号不变', () {
      expect(
        resolveNextVersion(parse('3.3.0'), choice: VersionChoice.buildOnly),
        isNull,
      );
    });

    test('0：beta / rc 默认把序号 +1', () {
      expect(
        resolveNextVersion(
          parse('3.3.0-beta.2'),
          choice: VersionChoice.buildOnly,
        ),
        '3.3.0-beta.3',
      );
      expect(
        resolveNextVersion(
          parse('3.3.0-rc.9'),
          choice: VersionChoice.buildOnly,
        ),
        '3.3.0-rc.10',
      );
    });

    test('0：选择不增加 beta / rc 序号时版本号不变', () {
      expect(
        resolveNextVersion(
          parse('3.3.0-beta.2'),
          choice: VersionChoice.buildOnly,
          bumpPrerelease: false,
        ),
        isNull,
      );
    });

    test('1~3：升语义号并清掉预发布后缀', () {
      expect(
        resolveNextVersion(parse('3.3.7-beta.2'), choice: VersionChoice.patch),
        '3.3.8',
      );
      expect(
        resolveNextVersion(parse('3.3.7-rc.1'), choice: VersionChoice.minor),
        '3.4.0',
      );
      expect(
        resolveNextVersion(parse('3.3.7'), choice: VersionChoice.major),
        '4.0.0',
      );
    });

    test('1~3：可改为创建 beta / rc 版本（序号从 1 开始）', () {
      expect(
        resolveNextVersion(
          parse('3.3.0'),
          choice: VersionChoice.patch,
          stage: PrereleaseStage.beta,
        ),
        '3.3.1-beta.1',
      );
      expect(
        resolveNextVersion(
          parse('3.3.0'),
          choice: VersionChoice.minor,
          stage: PrereleaseStage.rc,
        ),
        '3.4.0-rc.1',
      );
      expect(
        resolveNextVersion(
          parse('3.3.0'),
          choice: VersionChoice.major,
          stage: PrereleaseStage.beta,
        ),
        '4.0.0-beta.1',
      );
    });

    test('4：beta 转正式版 / rc，序号重置为 1', () {
      expect(
        resolveNextVersion(
          parse('3.3.0-beta.4'),
          choice: VersionChoice.switchStage,
        ),
        '3.3.0',
      );
      expect(
        resolveNextVersion(
          parse('3.3.0-beta.4'),
          choice: VersionChoice.switchStage,
          stage: PrereleaseStage.rc,
        ),
        '3.3.0-rc.1',
      );
    });

    test('4：rc 只能转正式版', () {
      expect(
        resolveNextVersion(
          parse('3.3.0-rc.2'),
          choice: VersionChoice.switchStage,
        ),
        '3.3.0',
      );
    });
  });

  group('向导输入解析', () {
    test('空输入取默认 0', () {
      expect(parseNumericChoice('', maxChoice: 3), 0);
      expect(parseNumericChoice('   ', maxChoice: 4), 0);
    });

    test('合法数字原样返回（容忍空格）', () {
      expect(parseNumericChoice('3', maxChoice: 4), 3);
      expect(parseNumericChoice(' 2 ', maxChoice: 4), 2);
    });

    test('越界或非数字返回 null', () {
      expect(parseNumericChoice('5', maxChoice: 4), isNull);
      expect(parseNumericChoice('x', maxChoice: 4), isNull);
      expect(parseNumericChoice('-1', maxChoice: 4), isNull);
    });

    test('y / n 解析：回车默认 y', () {
      expect(parseYesNo(''), isTrue);
      expect(parseYesNo('y'), isTrue);
      expect(parseYesNo('YES'), isTrue);
      expect(parseYesNo('n'), isFalse);
      expect(parseYesNo('No'), isFalse);
      expect(parseYesNo('x'), isNull);
    });

    test('可切换默认值为 n', () {
      expect(parseYesNo('', defaultValue: false), isFalse);
    });
  });

  group('artifactBaseName（产物命名）', () {
    const config = ReleaseConfig(version: '1.2.3', build: 57);

    test('Windows x64 命名', () {
      expect(
        artifactBaseName(config, device: 'windows', arch: 'x64'),
        'NarrChat_1.2.3-57_windows_x64',
      );
    });

    test('Android arm64 命名', () {
      expect(
        artifactBaseName(config, device: 'android', arch: 'arm64'),
        'NarrChat_1.2.3-57_android_arm64',
      );
    });
  });

  group('staleWindowsArtifactNames（旧产物清理）', () {
    const config = ReleaseConfig(version: '1.2.3', build: 57);

    test('完整构建清理 ZIP、setup 与 Inno 临时包', () {
      expect(staleWindowsArtifactNames(config, withInstaller: true), [
        'NarrChat_1.2.3-57_windows_x64.zip',
        'NarrChat_1.2.3-57_windows_x64-setup.exe',
        'NarrChatSetupPayload.exe',
      ]);
    });

    test('仅 ZIP 时保留 setup.exe', () {
      expect(staleWindowsArtifactNames(config, withInstaller: false), [
        'NarrChat_1.2.3-57_windows_x64.zip',
      ]);
    });
  });

  group('ReleaseLayout（目录布局）', () {
    test('产物目录为项目根下的 release，而非 build/release', () {
      final layout = ReleaseLayout(r'C:\project');
      expect(layout.outputDir, p.join(r'C:\project', 'release'));
      expect(
        layout.outputDir,
        isNot(p.join(r'C:\project', 'build', 'release')),
      );
    });

    test('临时目录位于 .dart_tool 下，不混入产物目录', () {
      final layout = ReleaseLayout(r'C:\project');
      expect(
        layout.workDir,
        p.join(r'C:\project', '.dart_tool', 'narrchat_build'),
      );
      expect(p.isWithin(layout.outputDir, layout.workDir), isFalse);
    });
  });

  group('pascalString', () {
    test('普通文本原样返回', () {
      expect(pascalString('abc'), 'abc');
    });

    test('转义单引号', () {
      expect(pascalString("it's"), "it''s");
    });

    test('换行转为 Pascal 拼接', () {
      expect(pascalString('a\nb'), "a' + #13#10 + 'b");
    });

    test('CRLF 只保留换行拼接', () {
      expect(pascalString('a\r\nb'), "a' + #13#10 + 'b");
    });

    test('空字符串返回空', () {
      expect(pascalString(''), '');
    });
  });

  group('buildIssContent（Inno 安装脚本）', () {
    const config = ReleaseConfig(version: '1.1.3', build: 8);
    const notes = 'NarrChat v1.1.3\n【更新】\n- 修复若干问题';

    String build() => buildIssContent(
      config: config,
      appDirPath: r'C:\build\Release',
      iconPath: r'C:\project\app_icon.ico',
      outputDirPath: r'C:\project\release',
      updateNotes: notes,
      languageFilePath: r'C:\project\tool\inno\ChineseSimplified.isl',
    );

    test('包含中文语言配置', () {
      final out = build();
      expect(out, contains('[Languages]'));
      expect(out, contains('ChineseSimplified.isl'));
      expect(out, contains('ShowLanguageDialog=no'));
    });

    test('关闭 SetupLdr 启动确认框', () {
      expect(build(), contains('DisableStartupPrompt=yes'));
    });

    test('包含已安装跳过目录选择逻辑', () {
      final out = build();
      expect(out, contains('DefaultDirName={code:GetDefaultDir}'));
      expect(out, contains('function ShouldSkipPage'));
      expect(out, contains('wpSelectDir'));
      expect(out, contains('IsAppInstalled()'));
    });

    test('包含「更新说明」页面与内嵌内容', () {
      final out = build();
      expect(out, contains('更新说明'));
      expect(out, contains('您正在升级到新版本'));
      expect(out, contains('感谢选择 NarrChat'));
      // 更新说明多行文本以 Pascal 表达式内嵌
      expect(
        out,
        contains("'NarrChat v1.1.3' + #13#10 + '【更新】' + #13#10 + '- 修复若干问题'"),
      );
    });

    test('Inno payload 命名与快捷方式任务', () {
      final out = build();
      expect(out, contains('OutputBaseFilename=NarrChatSetupPayload'));
      expect(out, contains('创建桌面快捷方式'));
      expect(out, contains('创建开始菜单快捷方式'));
      expect(out, contains('{autoprograms}'));
      expect(out, contains('{autodesktop}'));
    });

    test('Inno 产物输出到传入目录', () {
      expect(build(), contains(r'OutputDir=C:\project\release'));
    });

    test('Inno 从应用目录复制全部文件（含运行库 DLL）', () {
      expect(build(), contains(r'Source: "C:\build\Release\*"'));
    });

    test('AppId 与卸载注册键一致', () {
      final out = build();
      expect(out, contains('AppId={{8F2E1A3C-5B6D-4E7F-9A8B-0C1D2E3F4A5B}'));
      expect(
        out,
        contains(
          r"'Software\Microsoft\Windows\CurrentVersion\Uninstall\{8F2E1A3C-5B6D-4E7F-9A8B-0C1D2E3F4A5B}_is1'",
        ),
      );
    });
  });

  group('pickLatestMsvcVersionDir（VC++ 运行库定位）', () {
    test('按数字段选择最新版本', () {
      expect(
        pickLatestMsvcVersionDir(['14.9.1', '14.10.2', 'v145', '14.10.1']),
        '14.10.2',
      );
    });

    test('忽略非数字别名', () {
      expect(pickLatestMsvcVersionDir(['v145', '']), isNull);
    });

    test('不同位数版本按数值比较', () {
      expect(
        pickLatestMsvcVersionDir(['14.44.35207', '14.51.36231']),
        '14.51.36231',
      );
    });
  });

  group('copyVcRuntimeTo（内置 VC++ 运行库）', () {
    late Directory tempRoot;
    late Directory source;
    late Directory app;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('narrchat_vc_runtime_');
      source = Directory(p.join(tempRoot.path, 'source'))..createSync();
      app = Directory(p.join(tempRoot.path, 'app'))..createSync();
    });

    tearDown(() {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });

    void writeDll(String name) {
      File(p.join(source.path, name)).writeAsBytesSync([0x4D, 0x5A]);
    }

    test('复制 CRT 目录里的全部 DLL', () {
      writeDll('msvcp140.dll');
      writeDll('vcruntime140.dll');
      writeDll('vcruntime140_1.dll');
      writeDll('concrt140.dll');

      final copied = copyVcRuntimeTo(app, sourceDir: source);

      expect(copied, [
        'concrt140.dll',
        'msvcp140.dll',
        'vcruntime140.dll',
        'vcruntime140_1.dll',
      ]);
      for (final name in copied) {
        expect(File(p.join(app.path, name)).existsSync(), isTrue);
      }
    });

    test('缺少必需 DLL 时抛错', () {
      writeDll('msvcp140.dll');
      writeDll('vcruntime140.dll');

      expect(
        () => copyVcRuntimeTo(app, sourceDir: source),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('Rust 安装壳运行库', () {
    test('启用静态 CRT，setup.exe 不依赖 VC++ 运行库', () {
      final config = File(p.join('installer_windows', '.cargo', 'config.toml'));
      expect(config.existsSync(), isTrue);
      final text = config.readAsStringSync();
      expect(text, contains('x86_64-pc-windows-msvc'));
      expect(text, contains('+crt-static'));
    });
  });
}
