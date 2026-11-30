import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Method channel used on macOS to present an App Sandbox-safe `NSSavePanel`.
const MethodChannel csvExportChannel = MethodChannel(
  'com.skippy.riversideAtlas/csv_export',
);

/// Whether [saveCsvExport] can write a file the user can get at afterwards.
///
/// iOS has no Downloads folder, but the app declares `UIFileSharingEnabled`
/// and `LSSupportsOpeningDocumentsInPlace`, so its documents folder is the
/// app's folder in Files — a written export is reachable there.
bool get canSaveCsvExport =>
    Platform.isMacOS ||
    Platform.isWindows ||
    Platform.isLinux ||
    Platform.isIOS;

/// Writes [contents] as [fileName] and returns the full path written, or `null`
/// if the user cancelled a native Save dialog.
///
/// On macOS, delegates to a native `NSSavePanel` so the user selects the target
/// location without requiring a Downloads folder entitlement. On iOS — where
/// [getDownloadsDirectory] is unsupported — exports are saved to the app's
/// documents folder, exposed in the Files app.
Future<String?> saveCsvExport({
  required String fileName,
  required String contents,
}) async {
  if (Platform.isMacOS) {
    return csvExportChannel.invokeMethod<String>('saveCsvFile', {
      'fileName': fileName,
      'contents': contents,
    });
  }
  Directory? directory;
  try {
    directory = await getDownloadsDirectory();
  } on UnsupportedError {
    directory = null;
  }
  directory ??= await getApplicationDocumentsDirectory();
  await directory.create(recursive: true);
  final file = File(p.join(directory.path, fileName));
  await file.writeAsString(contents, flush: true);
  return file.path;
}
