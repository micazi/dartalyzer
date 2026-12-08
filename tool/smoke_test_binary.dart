import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/src/engines/analysis_engine/helpers/dart_sdk_locator_helper.dart';
import 'package:path/path.dart' as p;

import 'build_cli.dart';

String? _argValue(List<String> args, String name) {
  for (var i = 0; i < args.length; i++) {
    if (args[i] == name && i + 1 < args.length) {
      return args[i + 1];
    }
    if (args[i].startsWith('$name=')) {
      return args[i].substring(name.length + 1);
    }
  }
  return null;
}

void _copyDirectorySync(Directory src, Directory dst) {
  if (!dst.existsSync()) {
    dst.createSync(recursive: true);
  }
  for (final entity in src.listSync(followLinks: false)) {
    final targetPath = p.join(dst.path, p.basename(entity.path));
    if (entity is Directory) {
      _copyDirectorySync(entity, Directory(targetPath));
    } else if (entity is File) {
      entity.copySync(targetPath);
      if (!Platform.isWindows) {
        final mode = entity.statSync().mode;
        if ((mode & 0x49) != 0) {
          Process.runSync('chmod', ['+x', targetPath]);
        }
      }
    } else if (entity is Link) {
      Link(targetPath).createSync(entity.targetSync());
    }
  }
}

Future<void> _extractArchive(String archivePath, String targetDir) async {
  final absArchive = p.normalize(p.absolute(archivePath));
  if (!File(absArchive).existsSync()) {
    throw StateError('Archive does not exist: $absArchive');
  }
  Directory(targetDir).createSync(recursive: true);

  if (Platform.isWindows && absArchive.toLowerCase().endsWith('.zip')) {
    final tarRes = await Process.run('tar', [
      '-xf',
      absArchive,
      '-C',
      targetDir,
    ]);
    if (tarRes.exitCode == 0) return;

    final psRes = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "Expand-Archive -Path '$absArchive' -DestinationPath '$targetDir' -Force",
    ]);
    if (psRes.exitCode != 0) {
      throw StateError('Failed to extract zip archive: ${psRes.stderr}');
    }
    return;
  }

  final tarRes = await Process.run('tar', [
    '-xzf',
    absArchive,
    '-C',
    targetDir,
  ]);
  if (tarRes.exitCode != 0) {
    throw StateError(
      'Failed to extract tar.gz archive (${tarRes.exitCode}): ${tarRes.stderr}',
    );
  }
}

Map<String, String> _minimalEnvironment({
  required String homeDir,
  String? dartSdkPath,
}) {
  final minimalPath = Platform.isWindows
      ? '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32'
      : '/usr/bin:/bin';

  final env = <String, String>{
    'PATH': minimalPath,
    if (Platform.isWindows)
      'SystemRoot': Platform.environment['SystemRoot'] ?? r'C:\Windows',
    if (Platform.isWindows) 'USERPROFILE': homeDir,
    if (!Platform.isWindows) 'HOME': homeDir,
    'DART_SDK': ?dartSdkPath,
  };
  return env;
}

void _createSampleProject(String projectDir) {
  Directory(p.join(projectDir, 'lib')).createSync(recursive: true);
  File(p.join(projectDir, 'pubspec.yaml')).writeAsStringSync('''
name: smoke_sample_pkg
version: 1.0.0
environment:
  sdk: "^3.13.4"
''');
  File(p.join(projectDir, 'lib', 'math_service.dart')).writeAsStringSync('''
class MathCalculatorService {
  int multiply(int a, int b) => a * b;
}
''');
  File(p.join(projectDir, 'lib', 'app.dart')).writeAsStringSync('''
import 'math_service.dart';

class AppRunner {
  final MathCalculatorService calc;
  const AppRunner(this.calc);

  int run() => calc.multiply(6, 7);
}
''');
}

Future<ProcessResult> _runCli(
  String binaryPath,
  List<String> args, {
  required Map<String, String> environment,
  bool expectSuccess = true,
}) async {
  final res = await Process.run(
    binaryPath,
    args,
    environment: environment,
    includeParentEnvironment: false,
  );
  if (expectSuccess && res.exitCode != 0) {
    throw StateError(
      'Command failed (${res.exitCode}): $binaryPath ${args.join(' ')}\n'
      'stdout: ${res.stdout}\nstderr: ${res.stderr}',
    );
  }
  return res;
}

Future<void> _verifyMcpStdio({
  required String binaryPath,
  required String projectDir,
  required Map<String, String> environment,
}) async {
  final proc = await Process.start(
    binaryPath,
    ['mcp', '-p', projectDir],
    environment: environment,
    includeParentEnvironment: false,
  );

  final stderrLines = <String>[];
  proc.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(stderrLines.add);

  final stdoutLines = <String>[];
  final stdoutDone = Completer<void>();
  proc.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(
        (line) {
          if (line.trim().isNotEmpty) {
            stdoutLines.add(line);
          }
        },
        onDone: () {
          if (!stdoutDone.isCompleted) stdoutDone.complete();
        },
      );

  final requests = [
    {
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': {
        'protocolVersion': '2025-06-18',
        'capabilities': <String, dynamic>{},
        'clientInfo': {'name': 'native-smoke', 'version': '1.0.0'},
      },
    },
    {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
    {
      'jsonrpc': '2.0',
      'id': 2,
      'method': 'tools/call',
      'params': {
        'name': 'dartalyzer_search_symbols',
        'arguments': {'query': 'Calculator'},
      },
    },
    {
      'jsonrpc': '2.0',
      'id': 3,
      'method': 'resources/read',
      'params': {'uri': 'dartalyzer://index/stats'},
    },
  ];

  for (final req in requests) {
    proc.stdin.writeln(jsonEncode(req));
  }
  await proc.stdin.close();

  final code = await proc.exitCode.timeout(const Duration(seconds: 20));
  await stdoutDone.future.timeout(const Duration(seconds: 5));
  if (code != 0) {
    throw StateError(
      'dartalyzer mcp exited with $code. stderr: ${stderrLines.join('\n')}',
    );
  }
  if (stdoutLines.length != 3) {
    throw StateError(
      'Expected 3 JSON-RPC responses on stdout, got ${stdoutLines.length}: '
      '${stdoutLines.join('\n')}',
    );
  }

  final responses = <int, Map<String, dynamic>>{};
  for (final raw in stdoutLines) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    if (decoded['jsonrpc'] != '2.0') {
      throw StateError('Invalid JSON-RPC frame on stdout: $raw');
    }
    responses[decoded['id'] as int] = decoded;
  }

  final searchPayload =
      jsonDecode(responses[2]!['result']['content'][0]['text'] as String)
          as Map<String, dynamic>;
  final results = searchPayload['results'] as List;
  if (results.isEmpty) {
    throw StateError('MCP dartalyzer_search_symbols returned empty results.');
  }

  final statsPayload =
      jsonDecode(responses[3]!['result']['contents'][0]['text'] as String)
          as Map<String, dynamic>;
  final statsMap = statsPayload['statistics'] as Map<String, dynamic>;
  if ((statsMap['symbol_count'] as int) <= 0) {
    throw StateError('MCP stats resource reported 0 symbols.');
  }
}

Future<void> _runModeA({
  required String label,
  required String binaryPath,
  required String projectDir,
  required Map<String, String> environment,
}) async {
  stdout.writeln('  [Mode A / $label] Testing with DART_SDK & minimal PATH...');
  final ver = await _runCli(binaryPath, [
    '--version',
  ], environment: environment);
  if (!ver.stdout.toString().contains('dartalyzer')) {
    throw StateError('Unexpected --version output: ${ver.stdout}');
  }

  final initRes = await _runCli(binaryPath, [
    'init',
    '-p',
    projectDir,
    '--json',
  ], environment: environment);
  final initJson =
      jsonDecode(initRes.stdout.toString()) as Map<String, dynamic>;
  if (initJson['initialized'] != true) {
    throw StateError('init failed: ${initRes.stdout}');
  }

  final idxRes = await _runCli(binaryPath, [
    'index',
    '-p',
    projectDir,
    '--json',
  ], environment: environment);
  final idxJson = jsonDecode(idxRes.stdout.toString()) as Map<String, dynamic>;
  if (idxJson['is_success'] != true) {
    throw StateError('index failed: ${idxRes.stdout}');
  }

  final searchRes = await _runCli(binaryPath, [
    'query',
    'search',
    'Calculator',
    '-p',
    projectDir,
    '--json',
  ], environment: environment);
  final searchJson = jsonDecode(searchRes.stdout.toString()) as List<dynamic>;
  if (searchJson.isEmpty) {
    throw StateError('FTS5 CamelCase search returned no hits.');
  }

  final fnSearch = await _runCli(binaryPath, [
    'query',
    'search',
    'multiply',
    '-p',
    projectDir,
    '--json',
  ], environment: environment);
  final fnJson = jsonDecode(fnSearch.stdout.toString()) as List<dynamic>;
  final multiplyId =
      (fnJson.first as Map<String, dynamic>)['symbol']['id'] as String;

  final callersRes = await _runCli(binaryPath, [
    'query',
    'callers',
    multiplyId,
    '-p',
    projectDir,
    '--json',
  ], environment: environment);
  final callersJson =
      jsonDecode(callersRes.stdout.toString()) as Map<String, dynamic>;
  if ((callersJson['callers'] as List).isEmpty) {
    throw StateError('query callers returned empty callers for $multiplyId.');
  }

  final statusRes = await _runCli(binaryPath, [
    'status',
    '-p',
    projectDir,
    '--json',
  ], environment: environment);
  final statusJson =
      jsonDecode(statusRes.stdout.toString()) as Map<String, dynamic>;
  if ((statusJson['index_status'] as Map<String, dynamic>?)?['status'] !=
      'ready') {
    throw StateError('status reported not ready: ${statusRes.stdout}');
  }

  await _verifyMcpStdio(
    binaryPath: binaryPath,
    projectDir: projectDir,
    environment: environment,
  );

  final cleanRes = await _runCli(binaryPath, [
    'clean',
    '-p',
    projectDir,
    '--json',
  ], environment: environment);
  final cleanJson =
      jsonDecode(cleanRes.stdout.toString()) as Map<String, dynamic>;
  if (cleanJson['cleaned'] != true) {
    throw StateError('clean failed: ${cleanRes.stdout}');
  }
}

Future<void> _runModeB({
  required String binaryPath,
  required String preIndexedProjectDir,
  required Map<String, String> zeroSdkEnv,
}) async {
  stdout.writeln(
    '  [Mode B / zero-SDK] Testing non-analysis commands & SDK-missing error...',
  );
  await _runCli(binaryPath, ['--version'], environment: zeroSdkEnv);
  await _runCli(binaryPath, [
    'init',
    '-p',
    preIndexedProjectDir,
    '--json',
  ], environment: zeroSdkEnv);
  final statusRes = await _runCli(binaryPath, [
    'status',
    '-p',
    preIndexedProjectDir,
    '--json',
  ], environment: zeroSdkEnv);
  final statusJson =
      jsonDecode(statusRes.stdout.toString()) as Map<String, dynamic>;
  if ((statusJson['index_status'] as Map<String, dynamic>?)?['status'] !=
      'ready') {
    throw StateError('Mode B status failed: ${statusRes.stdout}');
  }

  final searchRes = await _runCli(binaryPath, [
    'query',
    'search',
    'Calculator',
    '-p',
    preIndexedProjectDir,
    '--json',
  ], environment: zeroSdkEnv);
  if ((jsonDecode(searchRes.stdout.toString()) as List<dynamic>).isEmpty) {
    throw StateError('Mode B query search failed.');
  }

  await _verifyMcpStdio(
    binaryPath: binaryPath,
    projectDir: preIndexedProjectDir,
    environment: zeroSdkEnv,
  );

  await _runCli(binaryPath, [
    'clean',
    '-p',
    preIndexedProjectDir,
    '--json',
  ], environment: zeroSdkEnv);

  // Now index without any Dart SDK: must fail cleanly with actionable message.
  final noSdkIndex = await _runCli(
    binaryPath,
    ['index', '-p', preIndexedProjectDir, '--json'],
    environment: zeroSdkEnv,
    expectSuccess: false,
  );
  if (noSdkIndex.exitCode == 0) {
    throw StateError('Expected index without Dart SDK to fail, but got exit 0');
  }
  final combined = '${noSdkIndex.stdout}\n${noSdkIndex.stderr}';
  if (!combined.contains('DART_SDK') && !combined.contains('Dart SDK')) {
    throw StateError(
      'Expected actionable Dart SDK error message, got: $combined',
    );
  }
}

Future<void> main(List<String> args) async {
  final bundleArg = _argValue(args, '--bundle');
  final archiveArg = _argValue(args, '--archive');
  if (bundleArg == null && archiveArg == null) {
    stderr.writeln(
      'Usage: dart run tool/smoke_test_binary.dart (--bundle <dir> | --archive <file>) [--dart-sdk <dir>]',
    );
    exitCode = 64;
    return;
  }

  final sdkPath = _argValue(args, '--dart-sdk') ?? DartSdkLocator.locate();
  if (sdkPath == null) {
    stderr.writeln(
      'ERROR: Unable to locate host Dart SDK for Mode A smoke test.',
    );
    exitCode = 1;
    return;
  }

  final tempRoot = Directory.systemTemp.createTempSync('dartalyzer_bin_smoke_');
  try {
    final isolatedParent = Directory(p.join(tempRoot.path, 'isolated'))
      ..createSync(recursive: true);
    late final String isolatedBundleDir;
    if (archiveArg != null) {
      await _extractArchive(archiveArg, isolatedParent.path);
      isolatedBundleDir = p.join(isolatedParent.path, 'bundle');
    } else {
      isolatedBundleDir = p.join(isolatedParent.path, 'bundle');
      _copyDirectorySync(Directory(bundleArg!), Directory(isolatedBundleDir));
    }

    final validation = CliBuildTool.validateBundle(
      isolatedBundleDir,
      os: Platform.operatingSystem,
    );
    if (!validation.isValid) {
      throw StateError('Invalid bundle: ${validation.errors.join('; ')}');
    }

    final directBin = validation.executablePath;
    final emptyHome = Directory(p.join(tempRoot.path, 'empty_home'))
      ..createSync(recursive: true);
    final envWithSdk = _minimalEnvironment(
      homeDir: emptyHome.path,
      dartSdkPath: sdkPath,
    );
    final zeroSdkEnv = _minimalEnvironment(
      homeDir: emptyHome.path,
      dartSdkPath: null,
    );

    // Mode A (direct)
    final projDirect = p.join(tempRoot.path, 'proj_direct');
    _createSampleProject(projDirect);
    await _runModeA(
      label: 'direct',
      binaryPath: directBin,
      projectDir: projDirect,
      environment: envWithSdk,
    );

    // Mode A (symlinked — emulates Homebrew libexec + bin symlink)
    final symlinkDir = Directory(p.join(tempRoot.path, 'symlink_bin'))
      ..createSync(recursive: true);
    final symlinkPath = p.join(
      symlinkDir.path,
      CliBuildTool.executableNameForOs(Platform.operatingSystem),
    );
    var symlinkCreated = false;
    try {
      Link(symlinkPath).createSync(directBin);
      symlinkCreated = true;
    } on FileSystemException catch (e) {
      if (!Platform.isWindows) rethrow;
      stdout.writeln(
        '  [WARN] Skipping Windows symlink test (insufficient privilege): $e',
      );
    }
    if (symlinkCreated) {
      final projSymlink = p.join(tempRoot.path, 'proj_symlink');
      _createSampleProject(projSymlink);
      await _runModeA(
        label: 'symlink',
        binaryPath: symlinkPath,
        projectDir: projSymlink,
        environment: envWithSdk,
      );
    }

    // Mode B (zero Dart SDK — pre-indexed via Mode A, then queried/cleaned without SDK)
    final projZeroSdk = p.join(tempRoot.path, 'proj_zero_sdk');
    _createSampleProject(projZeroSdk);
    await _runCli(directBin, [
      'index',
      '-p',
      projZeroSdk,
      '--json',
    ], environment: envWithSdk);
    await _runModeB(
      binaryPath: symlinkCreated ? symlinkPath : directBin,
      preIndexedProjectDir: projZeroSdk,
      zeroSdkEnv: zeroSdkEnv,
    );

    stdout.writeln('Native binary smoke test PASSED (Mode A + Mode B).');
  } finally {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  }
}
