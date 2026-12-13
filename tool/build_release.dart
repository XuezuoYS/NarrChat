// NarrChat 发布构建脚本（替代 build_release.bat）。
//
// 用法（在项目根目录执行）：
//   dart run tool/build_release.dart                # 交互向导：先选版本号处理，再选产物
//   dart run tool/build_release.dart --android      # 仅 Android（CI / 非交互）
//   dart run tool/build_release.dart --windows      # Windows（setup.exe 壳 + ZIP 便携包）
//   dart run tool/build_release.dart --zip-only     # Windows 仅 ZIP 便携包
//   dart run tool/build_release.dart --all          # Android + Windows
//   dart run tool/build_release.dart --no-bump      # 跳过 build 号自增（仅非交互）
//   dart run tool/build_release.dart --no-clean     # 跳过构建前的缓存清理（快速增量构建）
//   dart run tool/build_release.dart --version 1.2.0  # 构建前设置版本号（仅非交互）
//
// 交互向导（所有数字选择都是「回车 = 0」）：
//   1. 版本号处理
//      0. 不变版本号，仅 build +1（默认；当前是 beta/rc 时会再问是否把序号 +1，默认 y）
//      1. patch +1        2. minor +1        3. major +1
//      4. 变更预发布类型（仅当前是 beta/rc：beta → 正式版 / rc，rc → 正式版）
//      选 1~3 后还能选：0 直接出正式版（默认）/ 1 新建 beta / 2 新建 rc
//   2. 构建产物
//      0. 全部（Android arm64 APK + Windows x64）（默认）
//      1. 仅 Android arm64 APK
//      2. 仅 Windows x64（免安装 ZIP + setup.exe 安装包，一起出）
//   3. 构建成功后打印产物目录直接退出；需要停住时把 [_keepConsoleOpen] 改成 true。
//
// 构建流程：
//   1. 读取 release.yaml（版本号唯一来源：version 显示用 / build = Android versionCode）
//   2. 按向导选择改写 version、把 build +1 写回 release.yaml，
//      并同步 pubspec.yaml 的 version 字段为 `{version}+{build}`
//   3. 默认先执行 flutter clean + flutter pub get，彻底清掉构建缓存
//      （增量缓存的引擎包装源码缺失等报错就是这样避免的；--no-clean 可跳过）
//   4. 执行 flutter build ...
//   5. Windows 构建时把 MSVC 运行库 DLL 复制到应用目录（ZIP / 安装包都会带上）
//   6. 产物统一输出到项目根目录的 release/（不再是 build/release/）
//      - Android: NarrChat_{version}-{build}_android_arm64.apk
//      - Windows: NarrChat_{version}-{build}_windows_x64.zip
//                 + NarrChat_{version}-{build}_windows_x64-setup.exe
//                   （Rust + egui 壳，内嵌 Inno Setup 生成的安装包）
//
// 版本号规范见 README「版本号规范」：a.b.c / a.b.c-beta.d / a.b.c-rc.d。
//
// Windows 安装包需要两套工具：
//   - Inno Setup（免费，https://jrsoftware.org/isdl.php）：生成内嵌用的安装包；
//   - Rust/cargo（https://rustup.rs）：编译 installer_windows/ 下的壳。
// 未装 Inno 时只产出 ZIP；未装 cargo 时回退为原始 Inno setup.exe。
//
// VC++ 运行库：Windows 构建会从 Visual Studio 的 VC\Redist 目录把运行库 DLL
// 复制进应用目录，ZIP 和安装包都自带，不需要用户另装 VC++ Redistributable。
//
// 依赖：dev_dependencies 中的 archive 包（纯 Dart 打 ZIP，无需系统工具）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

// ---------------------------------------------------------------------------
// 纯函数（可单元测试）
// ---------------------------------------------------------------------------

/// release.yaml 中解析出的版本信息。
class ReleaseConfig {
  const ReleaseConfig({required this.version, required this.build});

  /// 语义化版本号（显示用，如 1.2.3 / 1.2.3-beta.1）。
  final String version;

  /// 构建号（Android versionCode）。
  final int build;
}

/// 从 release.yaml 文本中解析 `version` 与 `build`。
///
/// 轻量正则解析，不引入 yaml 依赖（与 lib/utils/release_info.dart 一致）。
/// 缺失 / 非法字段回退到 [defaultVersion] / [defaultBuild]。
ReleaseConfig parseReleaseYaml(
  String raw, {
  String defaultVersion = '1.0.0',
  int defaultBuild = 1,
}) {
  var version = defaultVersion;
  var build = defaultBuild;
  for (final line in raw.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final v = RegExp(r'^version\s*:\s*(\S+)').firstMatch(trimmed);
    if (v != null) {
      version = v.group(1)!;
      continue;
    }
    final b = RegExp(r'^build\s*:\s*(\d+)').firstMatch(trimmed);
    if (b != null) {
      build = int.tryParse(b.group(1)!) ?? build;
    }
  }
  return ReleaseConfig(version: version, build: build);
}

/// 更新 release.yaml 文本中的 `version` 字段为 [version]。
/// 保留其余内容与注释不变；未找到该行时原样返回。
String setVersionInYaml(String raw, String version) {
  final line = RegExp(r'^(\s*version\s*:\s*)\S+.*$', multiLine: true);
  if (!line.hasMatch(raw)) return raw;
  return raw.replaceAllMapped(line, (m) => '${m.group(1)}$version');
}

/// 把 release.yaml 文本中的 `build` 改为 [newBuild]（缺省为当前 build + 1）。
/// 保留其余内容与注释不变；未找到 `build` 行时在文件末尾追加。
String bumpBuildInYaml(String raw, {int? newBuild}) {
  final current = parseReleaseYaml(raw);
  final target = newBuild ?? current.build + 1;
  final line = RegExp(r'^(\s*build\s*:\s*)\d+\s*$', multiLine: true);
  if (line.hasMatch(raw)) {
    return raw.replaceAllMapped(line, (m) => '${m.group(1)}$target');
  }
  final sep = raw.endsWith('\n') ? '' : '\n';
  return '$raw${sep}build: $target\n';
}

/// 生成 pubspec.yaml 的 version 字段值（如 `1.2.3+8`）。
String buildPubspecVersion(String version, int build) => '$version+$build';

/// 同步 pubspec.yaml 中的 `version` 字段为 `{version}+{build}`。
/// 返回更新后的文本；未找到 `version` 行时原样返回。
String syncPubspecVersion(String pubspec, String version, int build) {
  final line = RegExp(r'^version\s*:\s*.*$', multiLine: true);
  if (!line.hasMatch(pubspec)) return pubspec;
  return pubspec.replaceAllMapped(
    line,
    (m) => 'version: ${buildPubspecVersion(version, build)}',
  );
}

// ---------------------------------------------------------------------------
// 语义化版本号（发布脚本用）
// ---------------------------------------------------------------------------

/// 预发布阶段：beta 早于 rc，正式版没有阶段。
///
/// 与 README「版本号规范」和 `lib/utils/app_version.dart` 一致：
/// `a.b.c` 是正式版，`a.b.c-beta.d` / `a.b.c-rc.d` 是测试版。
enum PrereleaseStage { beta, rc }

/// 解析后的版本号；只认 `a.b.c` / `a.b.c-beta.d` / `a.b.c-rc.d` 三种写法。
class ReleaseVersion {
  const ReleaseVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.stage,
    this.stageNumber = 0,
  });

  /// 版本号解析规则（不接受 `v` 前缀和 `+build` 元数据）。
  static final RegExp _pattern = RegExp(
    r'^(\d+)\.(\d+)\.(\d+)(?:-(beta|rc)\.(\d+))?$',
  );

  /// 语义号第 1 段（`a.b.c` 的 `a`）。
  final int major;

  /// 语义号第 2 段（`a.b.c` 的 `b`）。
  final int minor;

  /// 语义号第 3 段（`a.b.c` 的 `c`）。
  final int patch;

  /// 预发布阶段；正式版为 null。
  final PrereleaseStage? stage;

  /// 预发布序号（`-beta.2` 的 2）；正式版为 0。
  final int stageNumber;

  /// 是否为 beta / rc 测试版。
  bool get isPrerelease => stage != null;

  /// 解析失败（缺段、多余段、未知阶段、带 `v` 前缀等）返回 null。
  static ReleaseVersion? tryParse(String raw) {
    final match = _pattern.firstMatch(raw.trim());
    if (match == null) return null;
    return ReleaseVersion(
      major: int.parse(match.group(1)!),
      minor: int.parse(match.group(2)!),
      patch: int.parse(match.group(3)!),
      stage: switch (match.group(4)) {
        null => null,
        'beta' => PrereleaseStage.beta,
        _ => PrereleaseStage.rc,
      },
      stageNumber: match.group(5) == null ? 0 : int.parse(match.group(5)!),
    );
  }

  @override
  String toString() {
    final currentStage = stage;
    if (currentStage == null) return '$major.$minor.$patch';
    return '$major.$minor.$patch-${currentStage.name}.$stageNumber';
  }
}

/// 交互向导「版本号处理」的选项（对应输入 0~4）。
enum VersionChoice {
  /// 不变版本号，仅 build +1（当前是 beta/rc 时还能选是否增加序号）。
  buildOnly,

  /// patch +1。
  patch,

  /// minor +1，patch 归零。
  minor,

  /// major +1，minor / patch 归零。
  major,

  /// 变更当前预发布类型（只有当前是 beta / rc 时才可选）。
  switchStage,
}

/// 计算交互选择后的版本号文本；返回 null 表示版本号保持不变。
///
/// - [VersionChoice.buildOnly]：正式版返回 null；beta / rc 且 [bumpPrerelease]
///   为真时把序号 +1（`3.3.0-beta.2` → `3.3.0-beta.3`），否则返回 null。
/// - [VersionChoice.patch] / [minor] / [major]：升语义号并清掉预发布后缀，
///   [stage] 为 null 出正式版，否则出 `-{stage}.1`。
/// - [VersionChoice.switchStage]：把当前版本的预发布类型换成 [stage]
///   （null = 转正式版），序号统一从 1 重来（与 README 里
///   `3.0.0-beta.4` → `3.0.0-rc.1` 一致）。
String? resolveNextVersion(
  ReleaseVersion current, {
  required VersionChoice choice,
  PrereleaseStage? stage,
  bool bumpPrerelease = true,
}) {
  switch (choice) {
    case VersionChoice.buildOnly:
      if (!current.isPrerelease || !bumpPrerelease) return null;
      return ReleaseVersion(
        major: current.major,
        minor: current.minor,
        patch: current.patch,
        stage: current.stage,
        stageNumber: current.stageNumber + 1,
      ).toString();
    case VersionChoice.patch:
      return _versionWithStage(
        current.major,
        current.minor,
        current.patch + 1,
        stage,
      );
    case VersionChoice.minor:
      return _versionWithStage(current.major, current.minor + 1, 0, stage);
    case VersionChoice.major:
      return _versionWithStage(current.major + 1, 0, 0, stage);
    case VersionChoice.switchStage:
      return _versionWithStage(
        current.major,
        current.minor,
        current.patch,
        stage,
      );
  }
}

/// 用语义号三段 + 可选预发布阶段拼出 `a.b.c` / `a.b.c-{stage}.1`。
String _versionWithStage(
  int major,
  int minor,
  int patch,
  PrereleaseStage? stage,
) {
  return ReleaseVersion(
    major: major,
    minor: minor,
    patch: patch,
    stage: stage,
    stageNumber: stage == null ? 0 : 1,
  ).toString();
}

/// 解析向导里的数字选择：空输入取 [defaultChoice]，非法或越界返回 null。
int? parseNumericChoice(
  String input, {
  required int maxChoice,
  int defaultChoice = 0,
}) {
  final text = input.trim();
  if (text.isEmpty) return defaultChoice;
  final value = int.tryParse(text);
  if (value == null || value < 0 || value > maxChoice) return null;
  return value;
}

/// 解析 y / n 输入：空输入取 [defaultValue]，其它返回 null。
bool? parseYesNo(String input, {bool defaultValue = true}) {
  switch (input.trim().toLowerCase()) {
    case '':
      return defaultValue;
    case 'y':
    case 'yes':
      return true;
    case 'n':
    case 'no':
      return false;
    default:
      return null;
  }
}

/// 生成发布产物的统一基础名，格式：`NarrChat_{version}-{build}_{device}_{arch}`。
///
/// 例如 `NarrChat_1.2.3-57_windows_x64`。
/// [device] 为目标设备（如 android / windows），[arch] 为架构（如 arm64 / x64）。
String artifactBaseName(
  ReleaseConfig config, {
  required String device,
  required String arch,
}) => 'NarrChat_${config.version}-${config.build}_${device}_$arch';

/// 构建 Windows 前需要清理的旧产物文件名。
///
/// 只做 ZIP 时保留已有的 setup.exe，避免顺手删掉上次构建好的安装包。
List<String> staleWindowsArtifactNames(
  ReleaseConfig config, {
  required bool withInstaller,
}) {
  final base = artifactBaseName(config, device: 'windows', arch: 'x64');
  return [
    '$base.zip',
    if (withInstaller) '$base-setup.exe',
    if (withInstaller) 'NarrChatSetupPayload.exe',
  ];
}

/// 应用目录必须自带的 VC++ 运行库 DLL。
///
/// 这里只校验基础三项；其余 CRT DLL 一并复制，避免插件以后用到
/// `msvcp140_1.dll` / `concrt140.dll` 之类时又缺文件。
const requiredVcRuntimeDlls = <String>[
  'msvcp140.dll',
  'vcruntime140.dll',
  'vcruntime140_1.dll',
];

/// 从候选目录名里挑最新的 MSVC 版本目录。
///
/// 只接受纯数字版本（如 `14.51.36231`），`v145` 这种别名会被忽略。
String? pickLatestMsvcVersionDir(Iterable<String> names) {
  final versions = names
      .where((name) => RegExp(r'^\d+(?:\.\d+)+$').hasMatch(name))
      .toList();
  if (versions.isEmpty) return null;
  versions.sort(
    (a, b) => _compareVersionParts(
      a.split('.').map(int.parse).toList(),
      b.split('.').map(int.parse).toList(),
    ),
  );
  return versions.last;
}

int _compareVersionParts(List<int> a, List<int> b) {
  final length = a.length > b.length ? a.length : b.length;
  for (var i = 0; i < length; i++) {
    final left = i < a.length ? a[i] : 0;
    final right = i < b.length ? b[i] : 0;
    if (left != right) return left.compareTo(right);
  }
  return 0;
}

/// 构建目录布局：产物放项目根目录的 `release/`，临时文件放 `.dart_tool/` 下。
///
/// 拆成纯路径类便于单元测试，也避免临时文件混进产物目录。
class ReleaseLayout {
  ReleaseLayout(String projectRoot) : projectRoot = p.normalize(projectRoot);

  final String projectRoot;

  /// 发布产物目录：`<项目根>/release`（不再是 `build/release`）。
  String get outputDir => p.join(projectRoot, 'release');

  /// 构建期间的临时目录（ZIP 暂存 / Inno 输出等），构建结束即删除。
  String get workDir => p.join(projectRoot, '.dart_tool', 'narrchat_build');
}

// ---------------------------------------------------------------------------
// 控制台输出
// ---------------------------------------------------------------------------

const _ansiReset = '\x1B[0m';
const _ansiBold = '\x1B[1m';
const _ansiGreen = '\x1B[32m';
const _ansiYellow = '\x1B[33m';
const _ansiRed = '\x1B[31m';
const _ansiCyan = '\x1B[36m';
const _ansiDim = '\x1B[2m';

bool get _useColor => stdout.supportsAnsiEscapes;

void _print(String message, {String? color, bool bold = false}) {
  if (_useColor && color != null) {
    stdout.writeln('${bold ? _ansiBold : ''}$color$message$_ansiReset');
  } else {
    stdout.writeln(message);
  }
}

void _info(String m) => _print(m, color: _ansiCyan);
void _success(String m) => _print(m, color: _ansiGreen);
void _warn(String m) => _print(m, color: _ansiYellow);
void _error(String m) => _print(m, color: _ansiRed);
void _step(String m) => _print('==> $m', color: _ansiCyan, bold: true);
void _dim(String m) => _print(m, color: _ansiDim);

Never _fail(String message) {
  _error('[错误] $message');
  _waitForExit();
  exit(1);
}

/// 构建结束后是否停住等回车，而不是打印完结果直接退出。
///
/// 默认 false：构建成功就打印产物目录并结束，适合在终端里连续构建。
/// 需要双击运行、或想在窗口里看清结果时改成 true。
const bool _keepConsoleOpen = false;

/// 由 [_keepConsoleOpen] 控制的退出前等待。
/// 管道输入（无终端）或句柄无效时静默跳过，不阻塞、不抛异常。
void _waitForExit() {
  if (!_keepConsoleOpen) return;
  if (!stdin.hasTerminal) return;
  stdout.writeln();
  stdout.write('按回车键退出...');
  try {
    stdin.readLineSync();
  } catch (_) {
    // 句柄无效 / 非交互：跳过等待，不抛异常。
  }
}

/// 终端 `\|/-` 转圈指示器：构建（如 Gradle `assembleRelease`）可能长时间无输出，
/// 用转圈告知用户「仍在运行而非卡死」。仅当 stdout 是真实终端时启用；
/// 打印真实输出前先 [clearAndPrint] 清掉转圈行，避免与内容叠在一起。
class _TtySpinner {
  _TtySpinner(this.label);

  final String label;

  static const List<String> _frames = ['\\', '|', '/', '-'];

  Timer? _timer;
  int _frame = 0;
  bool _on = false;

  void start() {
    _on = true;
    _frame = 0;
    _tick();
    _timer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      _frame = (_frame + 1) % _frames.length;
      _tick();
    });
  }

  void _tick() => stdout.write('\r${_frames[_frame]} $label');

  /// 打印真实输出前清空当前转圈行（`\r` 回行首 + 空格覆盖 + 回行首）。
  void clear() {
    if (!_on) return;
    stdout.write('\r${' ' * (label.length + 4)}\r');
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    if (_on) {
      clear();
      stdout.write('\r');
      _on = false;
    }
  }
}

// ---------------------------------------------------------------------------
// 全局状态
// ---------------------------------------------------------------------------

late final Directory _root;
late final Directory _releaseDir;
late final Directory _workDir;
final List<String> _artifacts = [];

/// Flutter 版本号解析结果缓存（见 [_resolveFlutterVersion]）。
String? _cachedFlutterVersion;

// ---------------------------------------------------------------------------
// 构建目标
// ---------------------------------------------------------------------------

enum BuildTarget { android, windows, zipOnly, all }

// ---------------------------------------------------------------------------
// 入口
// ---------------------------------------------------------------------------

Future<void> main(List<String> args) async {
  _root = _findProjectRoot();
  final layout = ReleaseLayout(_root.path);
  _releaseDir = Directory(layout.outputDir)..createSync(recursive: true);
  _workDir = Directory(layout.workDir);

  final cli = _parseArgs(args);
  if (cli == null) return; // 帮助 / 参数错误已处理

  final target = cli.target;
  if (target != null) {
    // 非交互：命令行指定了产物，直接构建。
    await _runBuild(
      target,
      bump: cli.bump,
      clean: cli.clean,
      newVersion: cli.version,
    );
    _waitForExit();
    return;
  }

  // 交互向导：版本号处理 → 产物选择 → 构建 → 打印产物目录后退出。
  if (!cli.bump || cli.version != null) {
    _warn('--no-bump / --version 只用于非交互构建；交互向导会自己询问版本号，这两个参数已忽略。');
  }
  final plan = _promptBuildPlan(clean: cli.clean);
  await _runBuild(
    plan.target,
    bump: true,
    clean: cli.clean,
    newVersion: plan.version,
  );
  _waitForExit();
}

// ---------------------------------------------------------------------------
// 参数解析
// ---------------------------------------------------------------------------

class _CliArgs {
  const _CliArgs({
    this.target,
    this.bump = true,
    this.clean = true,
    this.version,
  });
  final BuildTarget? target;
  final bool bump;
  final bool clean;
  final String? version;
}

_CliArgs? _parseArgs(List<String> args) {
  if (args.isEmpty) return const _CliArgs();
  BuildTarget? target;
  var bump = true;
  var clean = true;
  String? version;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--android':
        target = BuildTarget.android;
      case '--windows':
        target = BuildTarget.windows;
      case '--zip-only':
        target = BuildTarget.zipOnly;
      case '--all':
        target = BuildTarget.all;
      case '--no-bump':
        bump = false;
      case '--no-clean':
        clean = false;
      case '--version':
        if (i + 1 >= args.length) {
          _error('--version 需要一个参数（如 --version 1.2.0）');
          _printUsage();
          _waitForExit();
          exit(2);
        }
        version = args[++i];
      case '--help':
      case '-h':
        _printUsage();
        return null;
      default:
        _error('未知参数：${args[i]}');
        _printUsage();
        _waitForExit();
        exit(2);
    }
  }
  return _CliArgs(target: target, bump: bump, clean: clean, version: version);
}

void _printUsage() {
  _print('''
NarrChat 发布构建脚本
用法：
  dart run tool/build_release.dart                 交互向导：先选版本号处理，再选产物
  dart run tool/build_release.dart --android       仅 Android arm64 APK
  dart run tool/build_release.dart --windows       Windows（Rust 壳 setup.exe + ZIP）
  dart run tool/build_release.dart --zip-only      Windows 仅 ZIP 便携包
  dart run tool/build_release.dart --all           Android + Windows
  dart run tool/build_release.dart --no-bump       跳过 build 号自增（仅非交互）
  dart run tool/build_release.dart --no-clean      跳过构建前的缓存清理
  dart run tool/build_release.dart --version 1.2.0 构建前设置版本号（仅非交互）

产物输出目录：<项目根>/release
每次构建默认先执行 flutter clean + flutter pub get；需要快速增量构建时加 --no-clean。
交互向导里所有数字选择直接回车 = 0。
''');
}

// ---------------------------------------------------------------------------
// 交互向导：版本号处理 → 构建产物
// ---------------------------------------------------------------------------

/// 向导选出的构建计划。
class _BuildPlan {
  const _BuildPlan({required this.target, this.version});

  final BuildTarget target;

  /// 要写回 release.yaml 的新版本号；null 表示沿用当前版本号。
  final String? version;
}

/// 交互向导：先选版本号怎么变，再选这一次构建哪些产物。
///
/// 所有数字选择直接回车等于 0；标准输入提前关闭（管道里没给输入）时按取消处理。
_BuildPlan _promptBuildPlan({required bool clean}) {
  final cfg = _loadConfig();
  final current = ReleaseVersion.tryParse(cfg.version);

  _print('============================================', color: _ansiCyan);
  _print('  NarrChat Release 构建', color: _ansiCyan, bold: true);
  _print('============================================', color: _ansiCyan);
  _print('  当前版本：${cfg.version}  (build ${cfg.build})');
  _print('  产物目录：${_releaseDir.path}');
  _print(clean ? '  构建前会自动清理 Flutter 缓存' : '  跳过构建前缓存清理（--no-clean）');

  String? newVersion;
  if (current == null) {
    _print('');
    _warn(
      'release.yaml 的版本号「${cfg.version}」不符合规范'
      '（a.b.c / a.b.c-beta.d / a.b.c-rc.d），本次仅自增 build 号。',
    );
  } else {
    newVersion = _promptVersionChange(current);
  }

  final target = _promptArtifact(
    version: newVersion ?? cfg.version,
    build: cfg.build + 1,
  );
  return _BuildPlan(target: target, version: newVersion);
}

/// 询问版本号怎么变；返回新的版本号文本，null 表示版本号不变。
String? _promptVersionChange(ReleaseVersion current) {
  final maxChoice = current.isPrerelease ? 4 : 3;
  _print('');
  _print('--------------------------------------------');
  _print('  版本号处理（回车 = 0）：');
  _print('    0. 不变版本号，仅 build +1');
  _print('    1. patch +1  → ${_bumpedSubject(current, VersionChoice.patch)}');
  _print('    2. minor +1  → ${_bumpedSubject(current, VersionChoice.minor)}');
  _print('    3. major +1  → ${_bumpedSubject(current, VersionChoice.major)}');
  if (current.isPrerelease) {
    _print('    4. 变更预发布类型（当前 ${current.stage!.name} 版本）');
  }
  _print('--------------------------------------------');
  final choice = _askChoice(maxChoice: maxChoice);
  switch (choice) {
    case 0:
      return _promptPrereleaseBump(current);
    case 4:
      return _promptStageSwitch(current);
    default:
      return _promptSemanticUpgrade(current, choice);
  }
}

/// 当前是 beta / rc 且选了 0：问是否把 beta/rc 序号 +1（默认 y）。
String? _promptPrereleaseBump(ReleaseVersion current) {
  final stageName = current.stage!.name;
  final keep = current.toString();
  final bumped = resolveNextVersion(current, choice: VersionChoice.buildOnly)!;
  _print('');
  _print('是否增加 $stageName 版本号？（当前 $keep）');
  _print('  y（默认）→ $bumped；n → 保持 $keep');
  return _askYesNo() ? bumped : null;
}

/// 当前是 beta / rc 且选了 4：转正式版（beta 还能转 rc），序号从 1 重来。
String? _promptStageSwitch(ReleaseVersion current) {
  final canSwitchToRc = current.stage == PrereleaseStage.beta;
  _print('');
  _print('变更预发布类型（当前 $current）：');
  _print(
    '  0. 正式版本（默认）  → '
    '${_previewVersion(current, VersionChoice.switchStage)}',
  );
  if (canSwitchToRc) {
    _print(
      '  1. rc 版本          → '
      '${_previewVersion(current, VersionChoice.switchStage, stage: PrereleaseStage.rc)}',
    );
  }
  final choice = _askChoice(maxChoice: canSwitchToRc ? 1 : 0);
  return resolveNextVersion(
    current,
    choice: VersionChoice.switchStage,
    stage: choice == 1 ? PrereleaseStage.rc : null,
  );
}

/// 选了 1~3：问新版本直接出正式版，还是先出 beta / rc（默认正式版）。
String? _promptSemanticUpgrade(ReleaseVersion current, int choice) {
  final bump = switch (choice) {
    1 => VersionChoice.patch,
    2 => VersionChoice.minor,
    _ => VersionChoice.major,
  };
  final stable = _bumpedSubject(current, bump);
  _print('');
  _print('新版本类型（$stable）：');
  _print('  0. 直接升级为正式版（默认）  → $stable');
  _print(
    '  1. 创建 beta 版本            → '
    '${_previewVersion(current, bump, stage: PrereleaseStage.beta)}',
  );
  _print(
    '  2. 创建 rc 版本              → '
    '${_previewVersion(current, bump, stage: PrereleaseStage.rc)}',
  );
  return resolveNextVersion(
    current,
    choice: bump,
    stage: switch (_askChoice(maxChoice: 2)) {
      1 => PrereleaseStage.beta,
      2 => PrereleaseStage.rc,
      _ => null,
    },
  );
}

/// 询问构建哪些产物；回车 = 全部。
BuildTarget _promptArtifact({required String version, required int build}) {
  _print('');
  _print('--------------------------------------------');
  _print('  构建后版本：$version  (build $build)');
  _print('  构建产物（回车 = 0）：');
  _print('    0. 全部：Android arm64 APK + Windows x64（ZIP + 安装包）');
  _print('    1. 仅 Android arm64 APK');
  _print('    2. 仅 Windows x64：免安装 ZIP + setup.exe 安装包');
  _print('--------------------------------------------');
  return switch (_askChoice(maxChoice: 2)) {
    1 => BuildTarget.android,
    2 => BuildTarget.windows,
    _ => BuildTarget.all,
  };
}

/// patch / minor / major 升级后的主体版本（不带 beta/rc 后缀）。
String _bumpedSubject(ReleaseVersion current, VersionChoice choice) =>
    resolveNextVersion(current, choice: choice)!;

/// 预演某个选择会得到的版本号。
String _previewVersion(
  ReleaseVersion current,
  VersionChoice choice, {
  PrereleaseStage? stage,
}) => resolveNextVersion(current, choice: choice, stage: stage)!;

/// 询问 0~[maxChoice] 的数字；回车 = 0，非法输入重问，EOF 取消构建。
int _askChoice({required int maxChoice}) {
  while (true) {
    stdout.write(
      maxChoice == 0 ? '请选择 (0，回车=0): ' : '请选择 (0/$maxChoice，回车=0): ',
    );
    final line = _readInputLine();
    if (line == null) _fail('标准输入已关闭，已取消构建。');
    final choice = parseNumericChoice(line, maxChoice: maxChoice);
    if (choice != null) return choice;
    _error('无效输入：${line.trim()}，请输入 0~$maxChoice。');
  }
}

/// 询问 y / n；回车取 [defaultValue]，非法输入重问，EOF 取消构建。
bool _askYesNo({bool defaultValue = true}) {
  while (true) {
    stdout.write(defaultValue ? '请选择 (Y/n，回车=y): ' : '请选择 (y/N，回车=n): ');
    final line = _readInputLine();
    if (line == null) _fail('标准输入已关闭，已取消构建。');
    final value = parseYesNo(line, defaultValue: defaultValue);
    if (value != null) return value;
    _error('无效输入：${line.trim()}，请输入 y 或 n。');
  }
}

/// 读一行输入；EOF / 句柄异常返回 null。
String? _readInputLine() {
  try {
    return stdin.readLineSync();
  } on StdinException {
    return null;
  }
}

ReleaseConfig _loadConfig() {
  final f = File(p.join(_root.path, 'release.yaml'));
  return parseReleaseYaml(f.readAsStringSync());
}

// ---------------------------------------------------------------------------
// 版本准备（第一步：build 号自增 + pubspec 同步）
// ---------------------------------------------------------------------------

/// 读取 release.yaml，按需设置版本号 / 自增 build，写回并同步 pubspec.yaml。
/// 返回最终使用的版本配置。
ReleaseConfig _prepareVersion({required bool bump, String? newVersion}) {
  final releaseFile = File(p.join(_root.path, 'release.yaml'));
  final pubspecFile = File(p.join(_root.path, 'pubspec.yaml'));

  var text = releaseFile.readAsStringSync();

  if (newVersion != null && newVersion.isNotEmpty) {
    _step('设置版本号：$newVersion');
    text = setVersionInYaml(text, newVersion);
  }

  var config = parseReleaseYaml(text);
  if (bump) {
    _step('自增 build 号：${config.build} → ${config.build + 1}');
    config = ReleaseConfig(version: config.version, build: config.build + 1);
    text = bumpBuildInYaml(text, newBuild: config.build);
  }

  releaseFile.writeAsStringSync(text);
  _success(
    '已更新 release.yaml → version: ${config.version}, build: ${config.build}',
  );

  // 同步 pubspec.yaml 的 version 字段，保持与 release.yaml 一致。
  final pubspec = pubspecFile.readAsStringSync();
  final synced = syncPubspecVersion(pubspec, config.version, config.build);
  if (synced != pubspec) {
    pubspecFile.writeAsStringSync(synced);
    _dim(
      '已同步 pubspec.yaml version → ${buildPubspecVersion(config.version, config.build)}',
    );
  }
  return config;
}

// ---------------------------------------------------------------------------
// 构建执行
// ---------------------------------------------------------------------------

Future<void> _runBuild(
  BuildTarget target, {
  required bool bump,
  required bool clean,
  String? newVersion,
}) async {
  // 第一步：版本号准备（build +1 并同步 pubspec）。
  final config = _prepareVersion(bump: bump, newVersion: newVersion);
  _print('');
  _info('本次构建版本：${config.version} (build ${config.build})');
  _print('');

  if (clean) {
    await _cleanBuildCache();
  } else {
    _step('跳过缓存清理（--no-clean），使用现有增量缓存');
    _deleteDirIfExists(_workDir);
  }
  _workDir.createSync(recursive: true);

  try {
    switch (target) {
      case BuildTarget.android:
        await _buildAndroid(config);
      case BuildTarget.zipOnly:
        await _buildWindows(config, withInstaller: false);
      case BuildTarget.windows:
        await _buildWindows(config, withInstaller: true);
      case BuildTarget.all:
        await _buildAndroid(config);
        await _buildWindows(config, withInstaller: true);
    }
  } finally {
    _deleteDirIfExists(_workDir);
  }

  _printSummary();
}

/// 构建前彻底清理 Flutter / Dart 缓存。
///
/// 增量缓存损坏时，`flutter build windows` 会报 C1083（找不到
/// `windows/flutter/ephemeral/cpp_client_wrapper/*.cc`）之类的错误；
/// 每次构建前 `flutter clean` 是最省心的规避方式。`--no-clean` 可跳过。
Future<void> _cleanBuildCache() async {
  _step('清理构建缓存：flutter clean + flutter pub get');
  final cleanCode = await _runFlutterLive(const ['clean'], label: '清理缓存');
  if (cleanCode != 0) _fail('flutter clean 失败（退出码 $cleanCode）。');
  final pubCode = await _runFlutterLive(const ['pub', 'get'], label: '获取依赖');
  if (pubCode != 0) _fail('flutter pub get 失败（退出码 $pubCode）。');
  _success('构建缓存已清理。');
}

Future<void> _buildAndroid(ReleaseConfig config) async {
  _step(
    'Android：编译 arm64 Release APK '
    '(build-name=${config.version}, build-number=${config.build})',
  );
  final code = await _runFlutterLive([
    'build',
    'apk',
    '--release',
    '--target-platform',
    'android-arm64',
    '--build-name=${config.version}',
    '--build-number=${config.build}',
    ..._flutterVersionDefine(),
  ]);
  if (code != 0) _fail('Android 构建失败（flutter 退出码 $code）。');

  final src = File(
    p.join(
      _root.path,
      'build',
      'app',
      'outputs',
      'flutter-apk',
      'app-release.apk',
    ),
  );
  if (!src.existsSync()) _fail('未找到构建产物：${src.path}');

  final name =
      '${artifactBaseName(config, device: 'android', arch: 'arm64')}.apk';
  final dst = File(p.join(_releaseDir.path, name));
  _deleteIfExists(dst);
  src.renameSync(dst.path);
  _success('APK 已生成：${dst.path}');
  _artifacts.add(dst.path);
}

void _stageVcRuntime(Directory appDir) {
  _step('Windows：内置 VC++ 运行库');
  final source = findVcRuntimeSourceDir();
  if (source == null) {
    _fail(
      '未找到 Visual Studio 的 VC++ Redist 目录，无法内置运行库。'
      '请安装「使用 C++ 的桌面开发」工作负载后重试。',
    );
  }
  try {
    final copied = copyVcRuntimeTo(appDir, sourceDir: source);
    _success('已内置 VC++ 运行库：${p.basename(source.path)}（${copied.length} 个 DLL）');
    _dim('  来源：${source.path}');
  } catch (e) {
    _fail('内置 VC++ 运行库失败：$e');
  }
}

Future<void> _buildWindows(
  ReleaseConfig config, {
  required bool withInstaller,
}) async {
  _checkWindowsEphemeralHealth();
  _step('Windows：编译 x64 Release');
  final code = await _runFlutterLive([
    'build',
    'windows',
    '--release',
    ..._flutterVersionDefine(),
  ]);
  if (code != 0) _fail('Windows 构建失败（flutter 退出码 $code）。');

  final srcDir = Directory(
    p.join(_root.path, 'build', 'windows', 'x64', 'runner', 'Release'),
  );
  if (!File(p.join(srcDir.path, 'narrchat.exe')).existsSync()) {
    _fail('未找到构建产物：${p.join(srcDir.path, 'narrchat.exe')}');
  }

  _stageVcRuntime(srcDir);

  _cleanWindowsArtifacts(config, withInstaller: withInstaller);

  // --- ZIP 便携包 ---
  final zipName =
      '${artifactBaseName(config, device: 'windows', arch: 'x64')}.zip';
  final zipPath = p.join(_releaseDir.path, zipName);
  // 暂存目录：ZIP 顶层统一为 Narrchat 文件夹（解压即得干净程序目录）。
  // 放在临时目录里，避免产物目录出现构建中间物。
  final staging = Directory(p.join(_workDir.path, 'Narrchat'));
  _copyDirContents(srcDir, staging);

  _step('打包 ZIP：$zipName');
  try {
    await _zipDir(staging, zipPath);
  } on FileSystemException catch (e) {
    _fail('ZIP 打包失败（可能旧 ZIP 正被其他程序占用）：$e');
  }
  _success('ZIP 已生成：$zipPath');
  _artifacts.add(zipPath);

  // 清理暂存目录。
  _deleteDirIfExists(staging);

  // --- setup.exe 安装包（Rust 壳 + 内嵌 Inno） ---
  if (!withInstaller) return;
  final iscc = _findIscc();
  if (iscc == null) {
    _warn('未检测到 Inno Setup（ISCC.exe），跳过安装包生成。');
    _warn('请安装 Inno Setup 后重试：https://jrsoftware.org/isdl.php');
    return;
  }

  final innoOut = Directory(p.join(_workDir.path, 'inno'))
    ..createSync(recursive: true);
  final issPath = _writeIss(config, appDir: srcDir, outputDir: innoOut);
  _step('Inno Setup：编译内嵌安装包');
  final result = await Process.run(iscc, [
    issPath,
  ], workingDirectory: _root.path);
  if (result.exitCode != 0) {
    _error('Inno Setup 输出：\n${result.stdout}${result.stderr}');
    _warn('已保留调试脚本：$issPath（修复后可手动删除临时目录）');
    _fail('Inno 安装包生成失败（ISCC 退出码 ${result.exitCode}）。');
  }
  _deleteDirIfExists(Directory(p.dirname(issPath)));

  final rawSetup = File(p.join(innoOut.path, 'NarrChatSetupPayload.exe'));
  if (!rawSetup.existsSync()) {
    _fail('未找到 Inno Setup 产物：${rawSetup.path}');
  }
  _success('Inno 安装包已生成：${rawSetup.path}');

  final setupName =
      '${artifactBaseName(config, device: 'windows', arch: 'x64')}-setup.exe';
  final setupPath = p.join(_releaseDir.path, setupName);

  // 没装 Rust 时回退为原始 Inno 安装包，至少还能出安装器。
  if (!_hasCargo()) {
    _warn('未检测到 cargo，无法构建 Rust 壳。');
    _warn('请安装 Rust（https://rustup.rs）后重试；本次回退为原始 Inno setup.exe。');
    _deleteIfExists(File(setupPath));
    try {
      rawSetup.copySync(setupPath);
    } on FileSystemException catch (e) {
      _fail('写出 setup.exe 失败（可能被占用）：$e');
    }
    _deleteIfExists(rawSetup);
    _success('setup.exe（Inno 回退）已生成：$setupPath');
    _artifacts.add(setupPath);
    return;
  }

  final installerDir = Directory(p.join(_root.path, 'installer_windows'));
  final cargoToml = File(p.join(installerDir.path, 'Cargo.toml'));
  if (!cargoToml.existsSync()) {
    _fail('未找到 Rust 安装器工程：${cargoToml.path}');
  }

  _step('Rust 壳：把 Inno 安装包放到 payload');
  final payloadDir = Directory(p.join(installerDir.path, 'payload'))
    ..createSync(recursive: true);
  final payloadPath = p.join(payloadDir.path, 'narrchat-setup.exe');
  _deleteIfExists(File(payloadPath));
  rawSetup.copySync(payloadPath);

  final shellExe = File(
    p.join(installerDir.path, 'target', 'release', 'narrchat-installer.exe'),
  );
  _deleteIfExists(shellExe);
  _step('Rust 壳：清理旧构建');
  _cleanRustShellArtifacts(installerDir);

  _step('Rust 壳：编译 release（内嵌 Inno）');
  final shellCode = await _runCargoLive(
    ['build', '--release', '--locked'],
    environment: {'NARRCHAT_APP_VERSION': config.version},
  );
  if (shellCode != 0) {
    _fail(
      'Rust 壳构建失败（cargo 退出码 $shellCode）。'
      '原始 Inno 安装包保留在：${rawSetup.path}',
    );
  }
  if (!shellExe.existsSync()) {
    _fail('未找到 Rust 壳产物：${shellExe.path}');
  }
  if (shellExe.lengthSync() <= rawSetup.lengthSync()) {
    _fail(
      'Rust 壳没有内嵌安装包（壳 ${shellExe.lengthSync()} B <= '
      '安装包 ${rawSetup.lengthSync()} B）。'
      '请检查 installer_windows/build.rs 与 payload。',
    );
  }

  _deleteIfExists(File(setupPath));
  try {
    shellExe.copySync(setupPath);
  } on FileSystemException catch (e) {
    _fail('写出 setup.exe 失败（可能被占用）：$e');
  }
  _success('setup.exe（Rust 壳，内嵌 Inno）已生成：$setupPath');
  _artifacts.add(setupPath);

  // 发布产物只需要壳；release 根目录的临时 payload 清掉，
  // installer_windows/payload 下的保留给调试 / sidecar 用（已被 gitignore）。
  _deleteIfExists(rawSetup);
  _dim('调试用 Inno payload 保留在：$payloadPath');
}

// ---------------------------------------------------------------------------
// Windows 引擎缓存自愈
// ---------------------------------------------------------------------------

/// 检查 Flutter 引擎包装源码（cpp_client_wrapper/*.cc）是否就位。
///
/// 根因：MSBuild 的 up-to-date 检查可能跳过 `flutter_assemble` 步骤（负责把
/// SDK 引擎缓存的 cpp_client_wrapper/*.cc 解包到 windows/flutter/ephemeral/），
/// 导致 .cc 缺失、MSBuild 报 C1083（无法打开源文件）。
/// 检测到缺失时自动清理相关缓存强制重新解包。
void _checkWindowsEphemeralHealth() {
  const required = [
    'core_implementations.cc',
    'flutter_engine.cc',
    'flutter_view_controller.cc',
    'plugin_registrar.cc',
    'standard_codec.cc',
  ];
  final wrapper = Directory(
    p.join(_root.path, 'windows', 'flutter', 'ephemeral', 'cpp_client_wrapper'),
  );
  // 缓存刚被整体清理时目录本就不存在，构建会重新解包，无需报警。
  if (!wrapper.existsSync()) return;
  final missing = required
      .where((f) => !File(p.join(wrapper.path, f)).existsSync())
      .toList();
  if (missing.isEmpty) return;

  _warn(
    '检测到 Windows 引擎包装源码缺失（${missing.join(', ')}），'
    '可能是增量构建缓存损坏，正在清理后重新构建...',
  );
  // 1) 删除残缺的 ephemeral，触发重新解包。
  _deleteDirIfExists(
    Directory(p.join(_root.path, 'windows', 'flutter', 'ephemeral')),
  );
  // 2) 删除 flutter assemble 的 depfile，防止增量跳过解包。
  final flutterBuild = Directory(
    p.join(_root.path, '.dart_tool', 'flutter_build'),
  );
  if (flutterBuild.existsSync()) {
    for (final dir in flutterBuild.listSync().whereType<Directory>()) {
      _deleteIfExists(File(p.join(dir.path, 'windows_engine_sources.d')));
    }
  }
  // 3) 删除 build/windows，强制 CMake 重新配置（仅删 ephemeral/depfile 不够，
  //    MSBuild 仍可能按 up-to-date 跳过 flutter_assemble）。
  _deleteDirIfExists(Directory(p.join(_root.path, 'build', 'windows')));
}

// ---------------------------------------------------------------------------
// Flutter 进程
// ---------------------------------------------------------------------------

/// 启动 flutter 进程。Windows 下 `flutter` 无法直接启动（.bat）时回退 `flutter.bat`。
Future<Process> _startFlutter(List<String> args) async {
  final candidates = Platform.isWindows
      ? const ['flutter', 'flutter.bat']
      : const ['flutter'];
  ProcessException? last;
  for (final cmd in candidates) {
    try {
      return await Process.start(cmd, args, workingDirectory: _root.path);
    } on ProcessException catch (e) {
      last = e;
    }
  }
  throw last!;
}

/// 解析当前 Flutter 版本号（`flutter --version --machine` 的 frameworkVersion），
/// 供 `--dart-define=NARRCHAT_FLUTTER_VERSION` 注入「关于」面板展示。
///
/// 解析失败返回 null（此时不注入 define，「关于」面板隐藏 Flutter 行）；
/// 结果缓存，一次构建只解析一次。
String? _resolveFlutterVersion() {
  if (_cachedFlutterVersion != null) return _cachedFlutterVersion;
  String? version;
  final candidates = Platform.isWindows
      ? const ['flutter', 'flutter.bat']
      : const ['flutter'];
  for (final cmd in candidates) {
    try {
      final result = Process.runSync(cmd, [
        '--version',
        '--machine',
      ], workingDirectory: _root.path);
      if (result.exitCode != 0) continue;
      final map = jsonDecode((result.stdout as String).trim());
      final v = (map as Map<String, dynamic>)['frameworkVersion'];
      if (v is String && v.isNotEmpty) {
        version = v;
        break;
      }
    } catch (_) {
      // 尝试下一个候选命令。
    }
  }
  _cachedFlutterVersion = version;
  return version;
}

/// `--dart-define=NARRCHAT_FLUTTER_VERSION=...` 参数列表；解析失败返回空列表。
///
/// ⚠️ 不能使用 `FLUTTER_VERSION`——Flutter 3.44 已将其保留为框架内置
/// dart-define（`FlutterVersion`），运行时用 `--dart-define` 覆盖会直接报错。
List<String> _flutterVersionDefine() {
  final version = _resolveFlutterVersion();
  return version == null
      ? const []
      : ['--dart-define=NARRCHAT_FLUTTER_VERSION=$version'];
}

/// 开发机是否装了 cargo（Rust 壳构建需要）。
bool _hasCargo() {
  try {
    final result = Process.runSync('cargo', [
      '--version',
    ], workingDirectory: _root.path);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// 实时输出 cargo 构建日志，返回退出码。
Future<int> _runCargoLive(
  List<String> args, {
  Map<String, String>? environment,
}) async {
  final Process process;
  try {
    process = await Process.start(
      'cargo',
      args,
      workingDirectory: p.join(_root.path, 'installer_windows'),
      environment: environment,
      includeParentEnvironment: true,
    );
  } on ProcessException catch (e) {
    _fail('无法启动 cargo 命令：${e.message}（请确认 Rust 已加入 PATH）');
  }
  return _runLiveProcess(process, label: 'Rust 壳构建中');
}

/// 实时输出 flutter 构建日志，返回退出码。
Future<int> _runFlutterLive(List<String> args, {String label = '构建中'}) async {
  final Process process;
  try {
    process = await _startFlutter(args);
  } on ProcessException catch (e) {
    _fail('无法启动 flutter 命令：${e.message}（请确认 Flutter 已加入 PATH）');
  }
  return _runLiveProcess(process, label: label);
}

/// 把子进程 stdout/stderr 实时转发；长时间无输出时显示转圈。
Future<int> _runLiveProcess(Process process, {String label = '构建中'}) async {
  final spinner = stdout.hasTerminal ? _TtySpinner(label) : null;
  spinner?.start();

  void emit(Stream<List<int>> stream, IOSink out) {
    stream.transform(utf8.decoder).listen((s) {
      spinner?.clear();
      out.write(s);
    });
  }

  emit(process.stdout, stdout);
  emit(process.stderr, stderr);

  final code = await process.exitCode;
  spinner?.stop();
  if (stdout.hasTerminal) stdout.writeln();
  return code;
}

// ---------------------------------------------------------------------------
// 文件与目录工具
// ---------------------------------------------------------------------------

Directory _findProjectRoot() {
  var dir = Directory.current;
  while (true) {
    if (File(p.join(dir.path, 'pubspec.yaml')).existsSync()) return dir;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('未找到项目根目录（缺少 pubspec.yaml）。请在项目根目录运行本脚本。');
}

void _deleteIfExists(File file) {
  if (!file.existsSync()) return;
  try {
    file.deleteSync();
  } catch (_) {
    _warn('无法删除旧产物 ${p.basename(file.path)}（可能被占用），已跳过。');
  }
}

void _deleteDirIfExists(Directory dir) {
  if (!dir.existsSync()) return;
  try {
    dir.deleteSync(recursive: true);
  } catch (e) {
    _warn('无法清理目录 ${dir.path}：$e');
  }
}

/// 清理 Windows 旧产物（同名 ZIP / setup.exe）与 NarrChat* 暂存目录残留。
///
/// 只做 ZIP 时保留已有的 setup.exe，避免把上次构建好的安装包顺手删掉。
void _cleanWindowsArtifacts(
  ReleaseConfig config, {
  required bool withInstaller,
}) {
  for (final name in staleWindowsArtifactNames(
    config,
    withInstaller: withInstaller,
  )) {
    _deleteIfExists(File(p.join(_releaseDir.path, name)));
  }
  // 旧版脚本把 ZIP 暂存 / Inno 输出放在产物目录，顺手清掉。
  _deleteDirIfExists(Directory(p.join(_releaseDir.path, 'iss_tmp')));
  if (!_releaseDir.existsSync()) return;
  for (final entity in _releaseDir.listSync()) {
    if (entity is Directory && p.basename(entity.path).startsWith('NarrChat')) {
      _deleteDirIfExists(entity);
    }
  }
}

/// 清理 Rust 壳自己的 release 产物，保留依赖缓存，确保 payload 变化会触发重编。
void _cleanRustShellArtifacts(Directory installerDir) {
  final release = Directory(p.join(installerDir.path, 'target', 'release'));
  if (!release.existsSync()) return;

  for (final name in [
    'narrchat-installer.exe',
    'narrchat-installer.pdb',
    'narrchat-installer.d',
  ]) {
    _deleteIfExists(File(p.join(release.path, name)));
  }

  for (final sub in ['deps', 'build', '.fingerprint']) {
    final dir = Directory(p.join(release.path, sub));
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync()) {
      final name = p.basename(entity.path);
      final matches = sub == 'deps'
          ? name.startsWith('narrchat_installer')
          : name.startsWith('narrchat-installer');
      if (!matches) continue;
      if (entity is Directory) {
        _deleteDirIfExists(entity);
      } else if (entity is File) {
        _deleteIfExists(entity);
      }
    }
  }
}

/// 递归复制目录内容（不含顶层目录本身）。
void _copyDirContents(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final entity in from.listSync(recursive: false)) {
    final name = p.basename(entity.path);
    if (entity is Directory) {
      _copyDirContents(entity, Directory(p.join(to.path, name)));
    } else if (entity is File) {
      entity.copySync(p.join(to.path, name));
    }
  }
}

/// 查找 Visual Studio 的 x64 VC++ Redist CRT 目录。
///
/// 依次尝试环境变量 `VCToolsRedistDir`、`vswhere.exe` 和
/// `Program Files` 下已安装的 VS；找不到返回 null。
Directory? findVcRuntimeSourceDir() {
  final crtDirs = <String>{};
  final env = Platform.environment['VCToolsRedistDir'];
  if (env != null && env.trim().isNotEmpty) {
    crtDirs.addAll(_crtDirsUnder(env.trim()));
  }
  crtDirs.addAll(_vswhereCrtDirs());
  if (crtDirs.isEmpty) crtDirs.addAll(_scanInstalledVcRedist());

  final byVersion = <String, String>{};
  for (final dir in crtDirs) {
    final version = _msvcVersionOfCrtDir(dir);
    if (version != null) byVersion[version] = dir;
  }

  final latest = pickLatestMsvcVersionDir(byVersion.keys);
  return latest == null ? null : Directory(byVersion[latest]!);
}

Iterable<String> _vswhereCrtDirs() sync* {
  final vswhere = p.join(
    Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)',
    'Microsoft Visual Studio',
    'Installer',
    'vswhere.exe',
  );
  if (!File(vswhere).existsSync()) return;

  ProcessResult result;
  try {
    result = Process.runSync(vswhere, [
      '-latest',
      '-products',
      '*',
      '-find',
      r'VC\Redist\MSVC\**\x64\Microsoft.VC*.CRT\msvcp140.dll',
    ]);
  } on ProcessException {
    return;
  }
  if (result.exitCode != 0) return;

  for (final line in (result.stdout as String).split(RegExp(r'\r?\n'))) {
    final path = line.trim();
    if (path.endsWith('msvcp140.dll')) yield p.dirname(path);
  }
}

Iterable<String> _scanInstalledVcRedist() sync* {
  final roots = <String>{};
  for (final base in [
    Platform.environment['ProgramFiles'],
    Platform.environment['ProgramFiles(x86)'],
    r'C:\Program Files',
    r'C:\Program Files (x86)',
  ]) {
    if (base == null || base.isEmpty) continue;
    final vsRoot = Directory(p.join(base, 'Microsoft Visual Studio'));
    if (!vsRoot.existsSync()) continue;
    for (final versionDir in vsRoot.listSync().whereType<Directory>()) {
      for (final editionDir in versionDir.listSync().whereType<Directory>()) {
        roots.add(p.join(editionDir.path, 'VC', 'Redist', 'MSVC'));
      }
    }
  }
  for (final root in roots) {
    yield* _crtDirsUnder(root);
  }
}

Iterable<String> _crtDirsUnder(String root) sync* {
  final dir = Directory(root);
  if (!dir.existsSync()) return;
  if (_isCrtDir(root)) {
    yield root;
    return;
  }

  // root 既可能是 <ver>/x64/Microsoft.VC*.CRT，也可能是 <ver>/ 或 MSVC/。
  final bases = <String>[root];
  if (!Directory(p.join(root, 'x64')).existsSync()) {
    bases.addAll(dir.listSync().whereType<Directory>().map((d) => d.path));
  }
  for (final base in bases) {
    final x64 = Directory(p.join(base, 'x64'));
    if (!x64.existsSync()) continue;
    for (final child in x64.listSync().whereType<Directory>()) {
      if (_isCrtDir(child.path)) yield child.path;
    }
  }
}

bool _isCrtDir(String path) {
  final name = p.basename(path);
  return name.startsWith('Microsoft.VC') && name.endsWith('.CRT');
}

String? _msvcVersionOfCrtDir(String crtDir) {
  final versionDir = p.dirname(p.dirname(crtDir));
  final name = p.basename(versionDir);
  return RegExp(r'^\d+(?:\.\d+)+$').hasMatch(name) ? name : null;
}

/// 把 VC++ 运行库 DLL 复制到 [appDir]。
///
/// [sourceDir] 可注入测试；默认自动查找 VS 的 Redist CRT 目录。
/// 返回复制过去的文件名（已排序）。
List<String> copyVcRuntimeTo(Directory appDir, {Directory? sourceDir}) {
  final source = sourceDir ?? findVcRuntimeSourceDir();
  if (source == null) {
    throw StateError(
      '未找到 VC++ Redist 目录；请安装 Visual Studio 的「使用 C++ 的桌面开发」工作负载。',
    );
  }

  final dlls = source
      .listSync()
      .whereType<File>()
      .where((file) => p.extension(file.path).toLowerCase() == '.dll')
      .toList();
  if (dlls.isEmpty) {
    throw StateError('VC++ Redist 目录里没有 DLL：${source.path}');
  }

  final names = dlls.map((file) => p.basename(file.path).toLowerCase()).toSet();
  final missing = requiredVcRuntimeDlls
      .where((name) => !names.contains(name))
      .toList();
  if (missing.isNotEmpty) {
    throw StateError(
      'VC++ Redist 缺少必需文件：${missing.join(', ')}（${source.path}）',
    );
  }

  appDir.createSync(recursive: true);
  final copied = <String>[];
  for (final dll in dlls) {
    final name = p.basename(dll.path);
    dll.copySync(p.join(appDir.path, name));
    copied.add(name);
  }
  copied.sort();
  return copied;
}

/// 用 archive 包把目录打成 ZIP（顶层包含目录名，流式写盘不占内存）。
Future<void> _zipDir(Directory dir, String zipPath) async {
  final encoder = ZipFileEncoder();
  encoder.create(zipPath);
  await encoder.addDirectory(dir, includeDirName: true);
  encoder.closeSync();
}

// ---------------------------------------------------------------------------
// Inno Setup 安装包
// ---------------------------------------------------------------------------

/// 查找 ISCC.exe（Inno Setup 编译器）。
String? _findIscc() {
  final which = Process.runSync(Platform.isWindows ? 'where' : 'which', [
    'ISCC',
  ]);
  if (which.exitCode == 0) {
    final line = (which.stdout as String).trim().split('\n').first.trim();
    if (line.isNotEmpty && !line.toLowerCase().contains('could not find')) {
      return line;
    }
  }
  const candidates = [
    r'C:\Program Files (x86)\Inno Setup 6\ISCC.exe',
    r'C:\Program Files\Inno Setup 6\ISCC.exe',
  ];
  for (final c in candidates) {
    if (File(c).existsSync()) return c;
  }
  return null;
}

/// 生成并写入 Inno Setup 脚本（.iss，UTF-8 BOM 保证中文正常）。
String _writeIss(
  ReleaseConfig config, {
  required Directory appDir,
  required Directory outputDir,
}) {
  final issDir = Directory(p.join(_workDir.path, 'iss_tmp'))
    ..createSync(recursive: true);
  final issFile = File(p.join(issDir.path, 'installer.iss'));
  final content = _buildIssContent(
    config,
    appDir: appDir,
    outputDir: outputDir,
  );
  issFile.writeAsBytesSync([0xEF, 0xBB, 0xBF, ...utf8.encode(content)]);
  return issFile.path;
}

/// 把普通文本转成 Inno [Code] 可用的 Pascal 字符串表达式。
///
/// 转义单引号（`'` → `''`），换行转为 `' + #13#10 + '`。
String pascalString(String s) {
  final escaped = s.replaceAll("'", "''").replaceAll('\r', '');
  return escaped.replaceAll('\n', "' + #13#10 + '");
}

/// 读取更新说明：优先 `UPDATE_NOTES.md`，其次 `CHANGELOG.md`，否则返回默认文案。
String _loadUpdateNotes(ReleaseConfig config) {
  for (final name in ['UPDATE_NOTES.md', 'CHANGELOG.md']) {
    final file = File(p.join(_root.path, name));
    if (file.existsSync()) {
      final text = file.readAsStringSync().trim();
      if (text.isNotEmpty) return text;
    }
  }
  return 'NarrChat v${config.version}（build ${config.build}）\n\n'
      '【安装 / 更新说明】\n'
      '• 默认安装到当前用户目录，无需管理员权限\n'
      '• 可选择创建桌面 / 开始菜单快捷方式\n'
      '• 升级安装：直接覆盖旧版本即可，数据不受影响';
}

/// 生成 Inno Setup 脚本内容：
/// - 全中文向导（ChineseSimplified.isl + 微软雅黑字体）
/// - 标准向导式，默认装到用户目录（{localappdata}\Programs\NarrChat，免 UAC）
/// - 可勾选桌面 / 开始菜单快捷方式
/// - 「更新说明」页面（内容来自 UPDATE_NOTES.md / CHANGELOG.md）
/// - 已安装时跳过「选择安装目录」页面，直接进入快捷方式（任务）页面
/// - 自动注册卸载；升级 = 安装到同一目录覆盖
String buildIssContent({
  required ReleaseConfig config,
  required String appDirPath,
  required String iconPath,
  required String outputDirPath,
  required String updateNotes,
  required String languageFilePath,
}) {
  final notesExpr = pascalString(updateNotes);
  return '''
; NarrChat 安装脚本（由 tool/build_release.dart 自动生成，请勿手动修改）

[Setup]
AppId={{8F2E1A3C-5B6D-4E7F-9A8B-0C1D2E3F4A5B}
AppName=NarrChat
AppVersion=${config.version}
AppPublisher=NarrChat
DisableStartupPrompt=yes
DefaultDirName={code:GetDefaultDir}
UsePreviousAppDir=yes
PrivilegesRequired=lowest
DisableProgramGroupPage=yes
OutputDir=$outputDirPath
OutputBaseFilename=NarrChatSetupPayload
Compression=lzma2
SolidCompression=yes
SetupIconFile=$iconPath
UninstallDisplayIcon={app}\\narrchat.exe
UninstallDisplayName=NarrChat
; 仅内置中文，不弹语言选择框
ShowLanguageDialog=no

[Languages]
Name: "chinesesimp"; MessagesFile: "$languageFilePath"

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加图标:"; Flags: unchecked
Name: "startmenuicon"; Description: "创建开始菜单快捷方式"; GroupDescription: "附加图标:"

[Files]
Source: "$appDirPath\\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\\NarrChat"; Filename: "{app}\\narrchat.exe"; Tasks: startmenuicon
Name: "{autodesktop}\\NarrChat"; Filename: "{app}\\narrchat.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\\narrchat.exe"; Description: "立即运行 NarrChat"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: filesandordirs; Name: "{app}"

[Code]
const
  UninstallKey = 'Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{8F2E1A3C-5B6D-4E7F-9A8B-0C1D2E3F4A5B}_is1';

var
  UpdateNotesPage: TOutputMsgMemoWizardPage;

// 是否已安装（Inno 卸载信息固定存于 HKCU\\...\\Uninstall\\{AppId}_is1）
function IsAppInstalled(): Boolean;
begin
  Result := RegKeyExists(HKCU, UninstallKey);
end;

// 已安装时返回旧安装目录，否则返回用户目录默认值
function GetDefaultDir(Param: String): String;
var
  InstalledDir: String;
begin
  if RegQueryStringValue(HKCU, UninstallKey, 'Inno Setup: App Path', InstalledDir) then
    Result := InstalledDir
  else
    Result := ExpandConstant('{localappdata}\\Programs\\NarrChat');
end;

// 已安装时跳过「选择安装目录」页面，直接进入快捷方式（任务）页面
function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := False;
  if PageID = wpSelectDir then
    Result := IsAppInstalled();
end;

procedure InitializeWizard;
begin
  // 中文字体无需显式指定：Windows 字体回退（Segoe UI → 微软雅黑）已能正常渲染中文。
  if IsAppInstalled() then
    UpdateNotesPage := CreateOutputMsgMemoPage(wpWelcome, '更新说明', '您正在升级到新版本', '', '$notesExpr')
  else
    UpdateNotesPage := CreateOutputMsgMemoPage(wpWelcome, '更新说明', '感谢选择 NarrChat', '', '$notesExpr');
end;
''';
}

/// 组装当前构建的 Inno Setup 脚本（注入项目实际路径与更新说明）。
String _buildIssContent(
  ReleaseConfig config, {
  required Directory appDir,
  required Directory outputDir,
}) {
  final iconPath = p.join(
    _root.path,
    'windows',
    'runner',
    'resources',
    'app_icon.ico',
  );
  return buildIssContent(
    config: config,
    appDirPath: appDir.path,
    iconPath: iconPath,
    outputDirPath: outputDir.path,
    updateNotes: _loadUpdateNotes(config),
    // 中文语言文件随项目一起管理（来自 jrsoftware/issrc，Inno Setup License），
    // 避免依赖本机 Inno Setup 是否随附 ChineseSimplified.isl。
    languageFilePath: p.join(
      _root.path,
      'tool',
      'inno',
      'ChineseSimplified.isl',
    ),
  );
}

// ---------------------------------------------------------------------------
// 汇总
// ---------------------------------------------------------------------------

void _printSummary() {
  _print('');
  _step('构建完成，产物清单：');
  for (final path in _artifacts) {
    final f = File(path);
    final size = f.existsSync() ? f.lengthSync() : 0;
    _success('  ${p.basename(path)}  (${_formatSize(size)})');
    _dim('    $path');
  }
  _print('');
  _success('产物目录：${_releaseDir.path}');
}

String _formatSize(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}
