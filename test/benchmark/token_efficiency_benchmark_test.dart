import 'dart:convert';
import 'dart:io';

import 'package:dartalyzer/dartalyzer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Helper to estimate LLM BPE tokens (calibrated to GPT-4o / Claude 3.5 / Gemini tokenizers).
int estimateTokens(String text) {
  if (text.isEmpty) return 0;
  // Regex that captures subwords, camelCase segments, numbers, symbols, and whitespace chunks
  final regex = RegExp(r'[A-Z]?[a-z]+|[A-Z]+(?![a-z])|[0-9]+|[^\s\w]|\s+');
  return regex.allMatches(text).length;
}

void main() {
  group('Token Efficiency & Minimization Benchmark Test Suite', () {
    late Directory tempDir;
    late String rootPath;
    late DartalyzerCoordinator coordinator;

    late File paymentProcessorFile;
    late File stripeProcessorFile;
    late File paypalProcessorFile;
    late File checkoutControllerFile;
    late File pubspecFile;
    late File lockfile;

    setUpAll(() async {
      tempDir = Directory.systemTemp.createTempSync('dartalyzer_token_bench_');
      rootPath = tempDir.path;

      pubspecFile = File(p.join(rootPath, 'pubspec.yaml'))
        ..writeAsStringSync('''
name: ecommerce_backend
description: Production-grade e-commerce backend service in Dart.
version: 1.2.0
environment:
  sdk: ">=3.0.0 <4.0.0"

dependencies:
  meta: ^1.11.0
  collection: ^1.18.0
  crypto: ^3.0.3
  http: ^1.2.0
  intl: ^0.19.0

dev_dependencies:
  test: ^1.25.0
  lints: ^3.0.0
''');

      // Realistic lockfile with 15 package dependencies
      final lockPackages = <String, dynamic>{};
      for (final pkg in [
        'async',
        'boolean_selector',
        'collection',
        'crypto',
        'http',
        'http_parser',
        'intl',
        'lints',
        'matcher',
        'meta',
        'path',
        'source_span',
        'string_scanner',
        'term_glyph',
        'test',
        'test_api',
        'typed_data',
      ]) {
        lockPackages[pkg] = {
          'dependency': 'direct main',
          'description': {'name': pkg, 'url': 'https://pub.dev'},
          'source': 'hosted',
          'version': '1.5.0',
        };
      }
      lockfile = File(p.join(rootPath, 'pubspec.lock'))
        ..writeAsStringSync(jsonEncode({'packages': lockPackages}));

      final libDir = Directory(p.join(rootPath, 'lib'))..createSync();

      paymentProcessorFile = File(p.join(libDir.path, 'payment_processor.dart'))
        ..writeAsStringSync('''
import 'dart:async';

/// Configuration options for payment gateway connection and encryption.
class PaymentGatewayConfig {
  final String environment;
  final Duration timeout;
  final bool enableTelemetry;

  const PaymentGatewayConfig({
    required this.environment,
    this.timeout = const Duration(seconds: 30),
    this.enableTelemetry = true,
  });
}

/// Abstract payment processing interface supporting charge, refund, and validation.
///
/// Implementations must guarantee idempotency and thread-safe execution across
/// concurrent billing workers.
abstract class PaymentProcessor {
  /// The unique identifier of this payment gateway.
  String get gatewayId;

  /// The active gateway configuration.
  PaymentGatewayConfig get config;

  /// Authorizes and charges [amountCents] to the given payment method token.
  Future<bool> charge({
    required String customerId,
    required int amountCents,
    required String currency,
  });

  /// Issues a partial or full refund for a previous transaction.
  Future<bool> refund({
    required String transactionId,
    required int amountCents,
  });

  /// Validates gateway connectivity and credentials.
  Future<bool> healthCheck();

  /// Closes persistent HTTP connections and releases network resources.
  Future<void> dispose();
}
''');

      stripeProcessorFile = File(p.join(libDir.path, 'stripe_processor.dart'))
        ..writeAsStringSync('''
import 'payment_processor.dart';

/// Production Stripe implementation of [PaymentProcessor].
class StripeProcessor implements PaymentProcessor {
  final String apiKey;
  final String webhookSecret;
  final int maxRetries;
  @override
  final PaymentGatewayConfig config;

  StripeProcessor({
    required this.apiKey,
    required this.webhookSecret,
    this.maxRetries = 3,
    this.config = const PaymentGatewayConfig(environment: 'production'),
  });

  @override
  String get gatewayId => 'stripe_v3';

  @override
  Future<bool> charge({
    required String customerId,
    required int amountCents,
    required String currency,
  }) async {
    if (amountCents <= 0) return false;
    // Simulate network API call to Stripe charge endpoint
    return true;
  }

  @override
  Future<bool> refund({
    required String transactionId,
    required int amountCents,
  }) async {
    if (transactionId.isEmpty) return false;
    return true;
  }

  @override
  Future<bool> healthCheck() async => apiKey.isNotEmpty;

  @override
  Future<void> dispose() async {}
}
''');

      paypalProcessorFile = File(p.join(libDir.path, 'paypal_processor.dart'))
        ..writeAsStringSync('''
import 'payment_processor.dart';

/// Production PayPal implementation of [PaymentProcessor].
class PayPalProcessor implements PaymentProcessor {
  final String clientId;
  final String clientSecret;
  @override
  final PaymentGatewayConfig config;

  PayPalProcessor({
    required this.clientId,
    required this.clientSecret,
    this.config = const PaymentGatewayConfig(environment: 'sandbox'),
  });

  @override
  String get gatewayId => 'paypal_rest';

  @override
  Future<bool> charge({
    required String customerId,
    required int amountCents,
    required String currency,
  }) async {
    if (amountCents < 50) return false;
    return true;
  }

  @override
  Future<bool> refund({
    required String transactionId,
    required int amountCents,
  }) async {
    return true;
  }

  @override
  Future<bool> healthCheck() async => clientId.isNotEmpty;

  @override
  Future<void> dispose() async {}
}
''');

      checkoutControllerFile =
          File(p.join(libDir.path, 'checkout_controller.dart'))
            ..writeAsStringSync('''
import 'payment_processor.dart';
import 'stripe_processor.dart';

/// Orchestrates cart checkout, payment execution, and order fulfillment.
class CheckoutController {
  final PaymentProcessor processor;

  CheckoutController(this.processor);

  /// Executes checkout for a customer cart.
  Future<bool> processCheckout({
    required String orderId,
    required String customerId,
    required int totalCents,
  }) async {
    final success = await processor.charge(
      customerId: customerId,
      amountCents: totalCents,
      currency: 'USD',
    );
    if (!success) {
      await processor.refund(
        transactionId: orderId,
        amountCents: totalCents,
      );
    }
    return success;
  }

  /// Verifies processor readiness before opening checkout.
  Future<bool> isReady() => processor.healthCheck();
}
''');

      coordinator = await DartalyzerCoordinator.open(rootPath);
      await coordinator.index();
    });

    tearDownAll(() async {
      await coordinator.close();
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test(
      '1. Symbol definition & documentation lookup achieves >65% token reduction',
      () async {
        // Baseline: LLM greps for 'PaymentProcessor' and reads the entire file
        final baselineText = paymentProcessorFile.readAsStringSync();
        final baselineTokens = estimateTokens(baselineText);

        // Dartalyzer: exact symbol retrieval
        final index = await coordinator.openIndex();
        try {
          final symbols = await index.findByName('PaymentProcessor');
          expect(symbols, isNotEmpty);
          final target = symbols.first;

          final dartalyzerPayload = jsonEncode({
            'symbolId': target.id.canonicalValue,
            'name': target.name,
            'kind': target.kind.name,
            'typeSignature': target.typeSignature,
            'docComment': target.docComment,
            'relativePath': target.relativePath,
            'line': target.location.startLine,
          });
          final dartalyzerTokens = estimateTokens(dartalyzerPayload);

          final reductionPct =
              ((baselineTokens - dartalyzerTokens) / baselineTokens) * 100.0;

          expect(
            reductionPct,
            greaterThan(65.0),
            reason:
                'Token reduction was $reductionPct% (baseline: $baselineTokens tokens, dartalyzer: $dartalyzerTokens tokens)',
          );
        } finally {
          await index.close();
        }
      },
    );

    test('2. Caller graph impact analysis achieves >80% token reduction', () async {
      // Baseline: LLM greps for calls to 'charge' or 'healthCheck'.
      // It must read the files containing matches to verify if they call PaymentProcessor.charge
      final baselineText =
          checkoutControllerFile.readAsStringSync() +
          stripeProcessorFile.readAsStringSync() +
          paypalProcessorFile.readAsStringSync();
      final baselineTokens = estimateTokens(baselineText);

      // Dartalyzer: query callers directly from the indexed call graph
      final index = await coordinator.openIndex();
      try {
        final methodSymbols = await index.findByName('charge');
        expect(methodSymbols, isNotEmpty);
        final method = methodSymbols.first;

        final callers = await index.getCallers(method.id);
        final dartalyzerPayload = jsonEncode({
          'callee': method.name,
          'callers': callers
              .map(
                (c) => {
                  'callerSymbolId': c.id.canonicalValue,
                  'callerName': c.name,
                  'kind': c.kind.name,
                  'relativePath': c.relativePath,
                  'line': c.location.startLine,
                },
              )
              .toList(),
        });
        final dartalyzerTokens = estimateTokens(dartalyzerPayload);

        final reductionPct =
            ((baselineTokens - dartalyzerTokens) / baselineTokens) * 100.0;

        expect(
          reductionPct,
          greaterThan(80.0),
          reason:
              'Caller analysis reduction was $reductionPct% (baseline: $baselineTokens, dartalyzer: $dartalyzerTokens)',
        );
      } finally {
        await index.close();
      }
    });

    test('3. Type hierarchy traversal achieves >75% token reduction', () async {
      // Baseline: To understand implementations of PaymentProcessor,
      // LLM must read PaymentProcessor, StripeProcessor, and PayPalProcessor
      final baselineText =
          paymentProcessorFile.readAsStringSync() +
          stripeProcessorFile.readAsStringSync() +
          paypalProcessorFile.readAsStringSync();
      final baselineTokens = estimateTokens(baselineText);

      // Dartalyzer: direct implementation hierarchy query
      final index = await coordinator.openIndex();
      try {
        final interfaceSymbols = await index.findByName('PaymentProcessor');
        expect(interfaceSymbols, isNotEmpty);
        final base = interfaceSymbols.first;

        final implementations = await index.getImplementations(base.id);
        final dartalyzerPayload = jsonEncode({
          'baseClass': base.name,
          'implementations': implementations
              .map(
                (s) => {
                  'id': s.id.canonicalValue,
                  'name': s.name,
                  'relativePath': s.relativePath,
                },
              )
              .toList(),
        });
        final dartalyzerTokens = estimateTokens(dartalyzerPayload);

        final reductionPct =
            ((baselineTokens - dartalyzerTokens) / baselineTokens) * 100.0;

        expect(
          reductionPct,
          greaterThan(75.0),
          reason:
              'Hierarchy traversal reduction was $reductionPct% (baseline: $baselineTokens, dartalyzer: $dartalyzerTokens)',
        );
      } finally {
        await index.close();
      }
    });

    test(
      '4. Dependency topology inspection achieves >80% token reduction',
      () async {
        // Baseline: LLM reads pubspec.yaml and entire pubspec.lock file
        final baselineText =
            pubspecFile.readAsStringSync() + lockfile.readAsStringSync();
        final baselineTokens = estimateTokens(baselineText);

        // Dartalyzer: query dependencies recorded in the index
        final index = await coordinator.openIndex();
        try {
          final deps = await index.getDeclaredDependencies();
          final dartalyzerPayload = jsonEncode({
            'dependencies': deps
                .map(
                  (d) => {
                    'name': d.name,
                    'scope': d.scope.name,
                    'versionConstraint': d.versionConstraint,
                  },
                )
                .toList(),
          });
          final dartalyzerTokens = estimateTokens(dartalyzerPayload);

          final reductionPct =
              ((baselineTokens - dartalyzerTokens) / baselineTokens) * 100.0;

          expect(
            reductionPct,
            greaterThan(80.0),
            reason:
                'Dependency inspection reduction was $reductionPct% (baseline: $baselineTokens, dartalyzer: $dartalyzerTokens)',
          );
        } finally {
          await index.close();
        }
      },
    );

    test('5. Cumulative context window preservation exceeds 80%', () async {
      // Calculate overall savings across all 4 workflows
      final baseText1 = paymentProcessorFile.readAsStringSync();
      final baseText2 =
          checkoutControllerFile.readAsStringSync() +
          stripeProcessorFile.readAsStringSync() +
          paypalProcessorFile.readAsStringSync();
      final baseText3 =
          paymentProcessorFile.readAsStringSync() +
          stripeProcessorFile.readAsStringSync() +
          paypalProcessorFile.readAsStringSync();
      final baseText4 =
          pubspecFile.readAsStringSync() + lockfile.readAsStringSync();

      final totalBaseline = estimateTokens(
        baseText1 + baseText2 + baseText3 + baseText4,
      );

      final index = await coordinator.openIndex();
      try {
        final symbol = (await index.findByName('PaymentProcessor')).first;
        final chargeMethod = (await index.findByName('charge')).first;
        final callers = await index.getCallers(chargeMethod.id);
        final implementations = await index.getImplementations(symbol.id);
        final deps = await index.getDeclaredDependencies();

        final totalDartalyzer = estimateTokens(
          jsonEncode({
            'symbol': symbol.id.canonicalValue,
            'callers': callers.map((c) => c.id.canonicalValue).toList(),
            'implementations': implementations
                .map((i) => i.id.canonicalValue)
                .toList(),
            'deps': deps.map((d) => d.name).toList(),
          }),
        );

        final totalSavingsPct =
            ((totalBaseline - totalDartalyzer) / totalBaseline) * 100.0;

        expect(
          totalSavingsPct,
          greaterThan(80.0),
          reason: 'Cumulative token savings were $totalSavingsPct%',
        );
      } finally {
        await index.close();
      }
    });
  });
}
