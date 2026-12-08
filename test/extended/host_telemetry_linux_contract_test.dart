import 'dart:async';

import 'package:black_hydra/services/host_telemetry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Linux telemetry collection returns a safe, typed metrics envelope',
    () async {
      final collector = HydraHostTelemetryCollector();
      final metrics = await collector.collect().timeout(
        const Duration(seconds: 4),
        onTimeout: () =>
            throw TimeoutException('Host telemetry exceeded 4 seconds.'),
      );

      expect(
        metrics.keys,
        containsAll(<String>[
          'cpuPercent',
          'ramUsedGb',
          'ramFreeGb',
          'cpuTemperatureC',
          'batteryPercent',
          'batteryTemperatureC',
          'channelOnline',
          'metricsAt',
        ]),
      );
      expect(metrics['channelOnline'], isA<bool>());
      expect(DateTime.tryParse(metrics['metricsAt']! as String), isNotNull);

      final cpu = metrics['cpuPercent'];
      if (cpu is num) expect(cpu, inInclusiveRange(0, 100));

      final used = metrics['ramUsedGb'];
      final free = metrics['ramFreeGb'];
      if (used is num) expect(used, greaterThanOrEqualTo(0));
      if (free is num) expect(free, greaterThanOrEqualTo(0));

      final temperature = metrics['cpuTemperatureC'];
      if (temperature is num) {
        expect(temperature, inInclusiveRange(-20, 130));
      }
    },
  );
}
