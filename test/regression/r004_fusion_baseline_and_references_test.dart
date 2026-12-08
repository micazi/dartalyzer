import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:dartalyzer/src/mcp/protocol/mcp_models.dart';
import 'package:dartalyzer/src/mcp/session/mcp_project_session.dart';
import 'package:dartalyzer/src/mcp/tools/get_callers_tool.dart';
import 'package:dartalyzer/src/mcp/tools/get_references_tool.dart';
import 'package:dartalyzer/src/mcp/validation/mcp_input_validator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../test_helpers/cli_test_harness.dart';

void main() {
  group('R.004 — Fusion Baseline & Full Reference Tracking', () {
    late Directory tempDir;
    late String rootPath;
    late DartalyzerCoordinator coordinator;
    late DartalyzerIndex index;

    setUpAll(() async {
      tempDir = Directory.systemTemp.createTempSync('dartalyzer_r004_fusion_');
      rootPath = tempDir.path;
      _materializeFusionSample(rootPath);

      coordinator = await DartalyzerCoordinator.open(rootPath);
      final buildRes = await coordinator.index();
      expect(buildRes.isSuccess, isTrue, reason: buildRes.errorMessage);
      index = await coordinator.openIndex();
    });

    tearDownAll(() async {
      await index.close();
      await coordinator.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('fixture has zero compiler diagnostics', () async {
      final diags = await index.getDiagnostics(limit: 500);
      expect(diags, isEmpty);
    });

    test(
      'S1a & S1b: Host.spaceV2MaxS resolves cleanly and reports all 3 usages',
      () async {
        final byQualified = await index.findByQualifiedName('Host.spaceV2MaxS');
        expect(byQualified, hasLength(1));
        final spaceId = byQualified.first.id;
        expect(spaceId.qualifiedName, equals('Host.spaceV2MaxS'));

        final callers = await index.getCallers(spaceId);
        final callSites = await index.getCallSites(spaceId);
        final referencers = await index.getReferencers(spaceId);
        final references = await index.getReferences(spaceId);

        expect(callers, hasLength(3));
        expect(
          callers.map((c) => c.id.qualifiedName).toSet(),
          equals({'Host.computeLimit', 'main'}),
        );
        expect(
          callers.map((c) => '${c.relativePath}#${c.id.qualifiedName}').toSet(),
          equals({
            'lib/host.dart#Host.computeLimit',
            'test/host_test.dart#main',
            'test/auth_test.dart#main',
          }),
        );
        expect(callSites, hasLength(3));
        expect(referencers, hasLength(3));
        expect(references, hasLength(3));
      },
    );

    test(
      'S2: stampTakeMode preserves all 9 discrete call sites inside main()',
      () async {
        final stampId = (await index.findByName('stampTakeMode')).single.id;
        final callers = await index.getCallers(stampId);
        final callSites = await index.getCallSites(stampId);
        final references = await index.getReferences(stampId);

        expect(callers, hasLength(1));
        expect(callers.single.id.qualifiedName, equals('main'));
        expect(callSites, hasLength(9));
        expect(
          callSites.map((s) => s.location?.startLine).toSet(),
          hasLength(9),
        );
        expect(references, hasLength(9));
      },
    );

    test('S3: Auth implementations continue returning all 3 types', () async {
      final authId = (await index.findByName('Auth')).single.id;
      final impls = await index.getImplementations(authId);
      expect(
        impls.map((i) => i.name).toSet(),
        equals({'DevAuth', 'FirebaseAuthSource', 'FakeAuth'}),
      );
    });

    test(
      'S4: formatMode tear-off is excluded from callers but captured by references',
      () async {
        final formatModeId = (await index.findByName('formatMode')).single.id;
        final callers = await index.getCallers(formatModeId);
        final referencers = await index.getReferencers(formatModeId);
        final references = await index.getReferences(formatModeId);

        expect(callers, isEmpty);
        expect(referencers.map((r) => r.name), equals(['describeAuth']));
        expect(references, hasLength(1));
        expect(references.single.kind, equals(RelationshipKind.references_));
      },
    );

    test(
      'S5: Host.defaultTimeoutS resolves by qualified name and reports both reads',
      () async {
        final resolved = await index.findByQualifiedName(
          'Host.defaultTimeoutS',
        );
        expect(resolved, hasLength(1));
        final id = resolved.single.id;

        final callers = await index.getCallers(id);
        final callSites = await index.getCallSites(id);
        final referencers = await index.getReferencers(id);
        final references = await index.getReferences(id);

        expect(
          callers.map((c) => c.id.qualifiedName).toSet(),
          equals({'bootTimeout', 'describeAuth'}),
        );
        expect(callSites, hasLength(2));
        expect(referencers, hasLength(2));
        expect(references, hasLength(2));
      },
    );

    test(
      'S6a & S6b: Host.retries and Host.label reads/writes/compound assignments have exact counts',
      () async {
        final retriesId = (await index.findByQualifiedName(
          'Host.retries',
        )).single.id;
        final retriesCallers = await index.getCallers(retriesId);
        final retriesSites = await index.getCallSites(retriesId);
        final retriesRefs = await index.getReferences(retriesId);

        expect(
          retriesCallers.map((c) => c.id.qualifiedName).toSet(),
          equals({'Host.computeLimit', 'Host.reset', 'describeAuth'}),
        );
        expect(retriesSites, hasLength(4));
        expect(retriesRefs, hasLength(4));

        final labelId = (await index.findByQualifiedName(
          'Host.label',
        )).single.id;
        final labelCallers = await index.getCallers(labelId);
        final labelSites = await index.getCallSites(labelId);
        final labelRefs = await index.getReferences(labelId);

        expect(
          labelCallers.map((c) => c.id.qualifiedName).toSet(),
          equals({'Host.reset', 'describeAuth'}),
        );
        expect(labelSites, hasLength(3));
        expect(labelRefs, hasLength(3));
      },
    );

    test(
      'S7a & S7b: implicit and explicit constructors surface in callers and references',
      () async {
        final implicitId = (await index.findByName(
          'ImplicitService',
        )).single.id;
        final implicitCallers = await index.getCallers(implicitId);
        final implicitSites = await index.getCallSites(implicitId);
        final implicitRefs = await index.getReferences(implicitId);

        expect(implicitCallers.map((c) => c.name), equals(['describeAuth']));
        expect(implicitSites, hasLength(1));
        expect(
          implicitSites.single.kind,
          equals(RelationshipKind.instantiates_),
        );
        expect(implicitRefs, hasLength(1));

        final explicitId = (await index.findByName(
          'ExplicitService',
        )).single.id;
        final explicitCallers = await index.getCallers(explicitId);
        final explicitSites = await index.getCallSites(explicitId);
        final explicitRefs = await index.getReferences(explicitId);

        expect(explicitCallers.map((c) => c.name), equals(['describeAuth']));
        expect(explicitSites, hasLength(2));
        expect(explicitRefs, hasLength(2));

        final explicitNewId = (await index.findByQualifiedName(
          'ExplicitService.new',
        )).single.id;
        expect(
          (await index.getCallers(explicitNewId)).map((c) => c.name),
          equals(['describeAuth']),
        );
        expect(await index.getCallSites(explicitNewId), hasLength(1));

        final explicitUnlimitedId = (await index.findByQualifiedName(
          'ExplicitService.unlimited',
        )).single.id;
        expect(
          (await index.getCallers(explicitUnlimitedId)).map((c) => c.name),
          equals(['describeAuth']),
        );
        expect(await index.getCallSites(explicitUnlimitedId), hasLength(1));
      },
    );

    test(
      'S8 & S9: nested local helper attributes to main; top-level initializer attributes to variable',
      () async {
        final helperTargetId = (await index.findByName(
          'helperTarget',
        )).single.id;
        final helperCallers = await index.getCallers(helperTargetId);
        final helperSites = await index.getCallSites(helperTargetId);

        expect(helperCallers.map((c) => c.name), equals(['main']));
        expect(helperSites, hasLength(1));
        expect(helperSites.single.fromId.qualifiedName, equals('main'));

        final bootInitId = (await index.findByName('bootInit')).single.id;
        final bootCallers = await index.getCallers(bootInitId);
        final bootSites = await index.getCallSites(bootInitId);

        expect(bootCallers.map((c) => c.name), equals(['bootValue']));
        expect(bootSites, hasLength(1));
      },
    );

    test(
      'S10: Auth total incoming references include implements and type references',
      () async {
        final authId = (await index.findByName('Auth')).single.id;
        final allRefs = await index.getReferences(authId);
        final typeRefsOnly = await index.getReferences(
          authId,
          kinds: {RelationshipKind.references_},
        );

        expect(allRefs, hasLength(4));
        expect(
          allRefs.where((r) => r.kind == RelationshipKind.implements_),
          hasLength(3),
        );
        expect(typeRefsOnly, hasLength(1));
        expect(
          typeRefsOnly.single.fromId.qualifiedName,
          equals('describeAuth'),
        );
      },
    );

    test(
      'CLI: query callers & query references return accurate JSON and human output',
      () async {
        final callersSpace = await CliTestHarness.run([
          'query',
          'callers',
          'Host.spaceV2MaxS',
          '-p',
          rootPath,
          '-j',
        ]);
        expect(callersSpace.isSuccess, isTrue, reason: callersSpace.stderr);
        final callersSpaceJson = callersSpace.jsonMap;
        expect((callersSpaceJson['callers'] as List), hasLength(3));
        expect((callersSpaceJson['call_sites'] as List), hasLength(3));

        final callersStamp = await CliTestHarness.run([
          'query',
          'callers',
          'stampTakeMode',
          '-p',
          rootPath,
          '-j',
        ]);
        expect(callersStamp.isSuccess, isTrue, reason: callersStamp.stderr);
        expect((callersStamp.jsonMap['call_sites'] as List), hasLength(9));

        final refsFormat = await CliTestHarness.run([
          'query',
          'references',
          'formatMode',
          '-p',
          rootPath,
          '-j',
        ]);
        expect(refsFormat.isSuccess, isTrue, reason: refsFormat.stderr);
        final refsFormatJson = refsFormat.jsonMap;
        expect((refsFormatJson['references'] as List), hasLength(1));
        expect(
          (refsFormatJson['referencers'] as List).single['name'],
          equals('describeAuth'),
        );

        final refsAuth = await CliTestHarness.run([
          'query',
          'references',
          'Auth',
          '-p',
          rootPath,
          '-j',
        ]);
        expect(refsAuth.isSuccess, isTrue, reason: refsAuth.stderr);
        final refsAuthJson = refsAuth.jsonMap;
        expect((refsAuthJson['references'] as List), hasLength(4));
        expect(
          refsAuthJson['counts_by_kind'],
          equals({'implements': 3, 'references': 1}),
        );

        final refsAuthFiltered = await CliTestHarness.run([
          'query',
          'references',
          'Auth',
          '-k',
          'references',
          '-p',
          rootPath,
          '-j',
        ]);
        expect(
          refsAuthFiltered.isSuccess,
          isTrue,
          reason: refsAuthFiltered.stderr,
        );
        expect((refsAuthFiltered.jsonMap['references'] as List), hasLength(1));

        final refsHuman = await CliTestHarness.run([
          'query',
          'references',
          'Host.spaceV2MaxS',
          '-p',
          rootPath,
        ]);
        expect(refsHuman.isSuccess, isTrue, reason: refsHuman.stderr);
        expect(refsHuman.stdout, contains('References for: Host.spaceV2MaxS'));
        expect(refsHuman.stdout, contains('Total References: 3'));
        expect(refsHuman.stdout, isNot(contains('No references found')));
      },
    );

    test(
      'MCP: dartalyzer_get_callers and dartalyzer_get_references work accurately',
      () async {
        final session = McpProjectSession.forCoordinator(coordinator);

        final callersTool = GetCallersTool(session);
        final refsTool = GetReferencesTool(session);

        final spaceCallersRes = await callersTool.execute({
          'target': 'Host.spaceV2MaxS',
        });
        final spaceCallers =
            jsonDecode((spaceCallersRes.content.first as McpTextContent).text)
                as Map<String, dynamic>;
        expect(spaceCallers['resolved_target_ids'], hasLength(1));
        expect((spaceCallers['callers'] as List), hasLength(3));
        expect((spaceCallers['call_sites'] as List), hasLength(3));

        final stampCallersRes = await callersTool.execute({
          'target': 'stampTakeMode',
        });
        final stampCallers =
            jsonDecode((stampCallersRes.content.first as McpTextContent).text)
                as Map<String, dynamic>;
        expect((stampCallers['call_sites'] as List), hasLength(9));

        final formatRefsRes = await refsTool.execute({'target': 'formatMode'});
        final formatRefs =
            jsonDecode((formatRefsRes.content.first as McpTextContent).text)
                as Map<String, dynamic>;
        expect((formatRefs['references'] as List), hasLength(1));

        final authRefsRes = await refsTool.execute({'target': 'Auth'});
        final authRefs =
            jsonDecode((authRefsRes.content.first as McpTextContent).text)
                as Map<String, dynamic>;
        expect((authRefs['references'] as List), hasLength(4));
        expect(
          authRefs['counts_by_kind'],
          equals({'implements': 3, 'references': 1}),
        );

        final authFilteredRes = await refsTool.execute({
          'target': 'Auth',
          'kinds': ['references'],
        });
        final authFiltered =
            jsonDecode((authFilteredRes.content.first as McpTextContent).text)
                as Map<String, dynamic>;
        expect((authFiltered['references'] as List), hasLength(1));

        await expectLater(
          () => refsTool.execute({
            'target': 'Auth',
            'kinds': ['not_a_kind'],
          }),
          throwsA(isA<McpValidationException>()),
        );
      },
    );
  });

  group('R.004 — SQLite Deduplicated Pagination & Incremental Integrity', () {
    test(
      'paginates unique caller/referencer symbols rather than raw rows',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'dartalyzer_r004_page_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        _writePackage(tempDir.path, 'page_pkg', {
          'lib/target.dart': '''
int targetFn() => 1;

int alpha() {
  return targetFn() + targetFn() + targetFn() + targetFn() + targetFn();
}

int beta() => targetFn();
''',
        });

        final coordinator = await DartalyzerCoordinator.open(tempDir.path);
        addTearDown(() => coordinator.close());
        await coordinator.index();
        final index = await coordinator.openIndex();
        addTearDown(() => index.close());

        final targetId = (await index.findByName('targetFn')).single.id;
        final page1 = await index.getCallers(targetId, limit: 2, offset: 0);
        expect(page1.map((s) => s.name).toSet(), equals({'alpha', 'beta'}));

        final page2 = await index.getCallers(targetId, limit: 1, offset: 1);
        expect(page2, hasLength(1));
        expect(page2.single.name, isNot(equals(page1.first.name)));
      },
    );

    test(
      'incremental reconciliation preserves implicit ctor/nested edges and invalidates getter readers',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'dartalyzer_r004_incr_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        _materializeFusionSample(tempDir.path);
        final coordinator = await DartalyzerCoordinator.open(tempDir.path);
        addTearDown(() => coordinator.close());
        await coordinator.index();

        // 1. Local body edit in auth.dart should preserve ImplicitService & helperTarget edges
        final authFile = File(p.join(tempDir.path, 'lib', 'auth.dart'));
        authFile.writeAsStringSync(
          authFile.readAsStringSync().replaceFirst("=> 'dev';", "=> 'dev2';"),
        );
        final localRes = await coordinator.reconcile(
          pathHints: ['lib/auth.dart'],
        );
        expect(localRes.isSuccess, isTrue);

        final idxAfterLocal = await coordinator.openIndex();
        try {
          final implicitId = (await idxAfterLocal.findByName(
            'ImplicitService',
          )).single.id;
          expect(await idxAfterLocal.getCallers(implicitId), hasLength(1));

          final helperId = (await idxAfterLocal.findByName(
            'helperTarget',
          )).single.id;
          expect(
            (await idxAfterLocal.getCallers(helperId)).single.name,
            equals('main'),
          );
        } finally {
          await idxAfterLocal.close();
        }

        // 2. Signature change on Host.spaceV2MaxS must invalidate test/host_test.dart and test/auth_test.dart
        final hostFile = File(p.join(tempDir.path, 'lib', 'host.dart'));
        hostFile.writeAsStringSync(
          hostFile.readAsStringSync().replaceFirst(
            'static int get spaceV2MaxS => 45;',
            'static num get spaceV2MaxS => 45;',
          ),
        );
        final depRes = await coordinator.reconcile(
          pathHints: ['lib/host.dart'],
        );
        expect(depRes.isSuccess, isTrue);
        expect(
          depRes.updatedFiles,
          containsAll([
            'lib/host.dart',
            'test/host_test.dart',
            'test/auth_test.dart',
          ]),
        );
      },
    );
  });

  group('R.004 — Constructor Annotations & Dart 3 Pattern References', () {
    test(
      'tracks @CustomTag(...) constructor annotations and object pattern/assignment fields',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'dartalyzer_r004_patterns_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        _writePackage(tempDir.path, 'pattern_pkg', {
          'lib/patterns.dart': '''
class CustomTag {
  final String label;
  const CustomTag(this.label);
}

sealed class Outcome {}

final class Failure extends Outcome {
  final String reason;
  final int code;
  const Failure(this.reason, this.code);
}

int globalCount = 0;

class Holder {
  String lastMsg = '';
}

(int, String) nextPair() => (42, 'err');

@CustomTag('cls')
class Service {
  @CustomTag('mtd')
  String inspect(Outcome outcome, Holder holder) {
    (globalCount, holder.lastMsg) = nextPair();
    return switch (outcome) {
      Failure(:final reason, code: final c) => '\$reason:\$c:\$globalCount:\${holder.lastMsg}',
    };
  }
}
''',
        });

        final coordinator = await DartalyzerCoordinator.open(tempDir.path);
        addTearDown(() => coordinator.close());
        final res = await coordinator.index();
        expect(res.isSuccess, isTrue, reason: res.errorMessage);

        final index = await coordinator.openIndex();
        addTearDown(() => index.close());

        final tagId = (await index.findByName('CustomTag')).single.id;
        final tagRefs = await index.getReferences(tagId);
        final tagAnnotatedOnly = await index.getReferences(
          tagId,
          kinds: {RelationshipKind.annotatedWith_},
        );
        expect(tagRefs, hasLength(2));
        expect(tagAnnotatedOnly, hasLength(2));
        expect(
          tagAnnotatedOnly.map((r) => r.fromId.qualifiedName).toSet(),
          equals({'Service', 'Service.inspect'}),
        );

        final reasonId = (await index.findByQualifiedName(
          'Failure.reason',
        )).single.id;
        final reasonRefs = await index.getReferences(reasonId);
        expect(reasonRefs, hasLength(2)); // this.reason + :final reason

        final codeId = (await index.findByQualifiedName(
          'Failure.code',
        )).single.id;
        final codeRefs = await index.getReferences(codeId);
        expect(codeRefs, hasLength(2)); // this.code + code: final c

        final globalCountId = (await index.findByName('globalCount')).single.id;
        final globalCountRefs = await index.getReferences(globalCountId);
        expect(
          globalCountRefs.map((r) => r.fromId.qualifiedName).toList(),
          contains('Service.inspect'),
        );

        final lastMsgId = (await index.findByQualifiedName(
          'Holder.lastMsg',
        )).single.id;
        final lastMsgRefs = await index.getReferences(lastMsgId);
        expect(lastMsgRefs, hasLength(2)); // pattern write + string interp read
      },
    );
  });
}

void _writePackage(String rootPath, String name, Map<String, String> files) {
  void writeFile(String relPath, String content) {
    final file = File(p.join(rootPath, relPath));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  writeFile('pubspec.yaml', '''
name: $name
description: R.004 test package.
version: 1.0.0
publish_to: none

environment:
  sdk: "^3.11.0"
''');

  writeFile(
    '.dart_tool/package_config.json',
    jsonEncode({
      'configVersion': 2,
      'packages': [
        {
          'name': name,
          'rootUri': '../',
          'packageUri': 'lib/',
          'languageVersion': '3.11',
        },
      ],
    }),
  );

  for (final entry in files.entries) {
    writeFile(entry.key, entry.value);
  }
}

void _materializeFusionSample(String rootPath) {
  _writePackage(rootPath, 'fusion_sample', {
    'lib/host.dart': '''
class Host {
  static int get spaceV2MaxS => 45;
  static const int defaultTimeoutS = 30;

  int _retries = 3;
  int get retries => _retries;
  set retries(int value) => _retries = value;

  String label = 'default';

  int computeLimit() => spaceV2MaxS + retries;

  void reset() {
    retries = 1;
    label = 'reset';
  }
}

String stampTakeMode(String input) => 'take:\$input';

String formatMode(String input) => input.toUpperCase();

String helperTarget() => 'nested';

String bootInit() => 'ready';

final String bootValue = bootInit();
final int bootTimeout = Host.defaultTimeoutS;

class ImplicitService {
  void ping() {}
}

class ExplicitService {
  final int limit;
  ExplicitService(this.limit);
  ExplicitService.unlimited() : limit = 99;
}
''',
    'lib/auth.dart': '''
import 'package:fusion_sample/host.dart';

abstract interface class Auth {
  Future<String> token();
}

class DevAuth implements Auth {
  @override
  Future<String> token() async => 'dev';
}

class FirebaseAuthSource implements Auth {
  @override
  Future<String> token() async => 'fb';
}

String describeAuth(Auth auth) {
  final svc = ImplicitService();
  svc.ping();
  final exp1 = ExplicitService(10);
  final exp2 = ExplicitService.unlimited();
  final h = Host();
  final timeout = Host.defaultTimeoutS;
  h.retries = 5;
  h.retries += 1;
  h.label = 'prod';
  final currentLabel = h.label;
  final modes = ['a', 'b'].map(formatMode).toList();
  return '\${auth.runtimeType}:\${exp1.limit}:\${exp2.limit}:\$timeout:\$currentLabel:\$modes:\${h.computeLimit()}';
}
''',
    'test/host_test.dart': '''
import 'package:fusion_sample/host.dart';

void test(String name, void Function() body) => body();

void main() {
  test('reads spaceV2MaxS', () {
    final maxS = Host.spaceV2MaxS;
    if (maxS <= 0) {
      throw StateError('invalid');
    }
  });

  test('stamp 1', () {
    stampTakeMode('m1');
  });
  test('stamp 2', () {
    stampTakeMode('m2');
  });
  test('stamp 3', () {
    stampTakeMode('m3');
  });
  test('stamp 4', () {
    stampTakeMode('m4');
  });
  test('stamp 5', () {
    stampTakeMode('m5');
  });
  test('stamp 6', () {
    stampTakeMode('m6');
  });
  test('stamp 7', () {
    stampTakeMode('m7');
  });
  test('stamp 8', () {
    stampTakeMode('m8');
  });
  test('stamp 9', () {
    stampTakeMode('m9');
  });

  void localHelper() {
    helperTarget();
  }

  test('nested helper', () {
    localHelper();
  });
}
''',
    'test/auth_test.dart': '''
import 'package:fusion_sample/auth.dart';
import 'package:fusion_sample/host.dart';

class FakeAuth implements Auth {
  @override
  Future<String> token() async => 'fake';
}

void test(String name, void Function() body) => body();

void main() {
  test('auth uses spaceV2MaxS and describeAuth', () {
    final limit = Host.spaceV2MaxS;
    final fake = FakeAuth();
    final desc = describeAuth(fake);
    if (limit <= 0 || desc.isEmpty) {
      throw StateError('invalid');
    }
  });
}
''',
  });
}
