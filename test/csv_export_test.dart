import 'dart:io';

import 'package:checks/checks.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverside_atlas/data/services/csv_export_native.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(csvExportChannel, null);
  });

  test(
    'saveCsvExport invokes native Save panel on macOS and returns selected path',
    () async {
      MethodCall? recordedCall;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(csvExportChannel, (call) async {
            recordedCall = call;
            return '/Users/example/Documents/riverside.csv';
          });

      final path = await saveCsvExport(
        fileName: 'riverside.csv',
        contents: 'address\n1200 Market St\n',
      );

      check(recordedCall).isNotNull();
      check(recordedCall!.method).equals('saveCsvFile');
      check(recordedCall!.arguments).isA<Map<Object?, Object?>>().deepEquals({
        'fileName': 'riverside.csv',
        'contents': 'address\n1200 Market St\n',
      });
      check(path).equals('/Users/example/Documents/riverside.csv');
    },
    skip: !Platform.isMacOS,
  );

  test(
    'saveCsvExport returns null when macOS Save panel is cancelled',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(csvExportChannel, (_) async => null);

      final path = await saveCsvExport(
        fileName: 'riverside.csv',
        contents: 'address\n',
      );

      check(path).isNull();
    },
    skip: !Platform.isMacOS,
  );

  test(
    'saveCsvExport surfaces PlatformException when native write fails',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(csvExportChannel, (_) async {
            throw PlatformException(
              code: 'write_failed',
              message: 'Permission denied',
            );
          });

      await check(
        saveCsvExport(fileName: 'riverside.csv', contents: 'address\n'),
      ).throws<PlatformException>();
    },
    skip: !Platform.isMacOS,
  );
}
