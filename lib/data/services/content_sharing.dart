import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

/// Platform boundary for sharing property text and exported address lists.
abstract interface class ContentSharing {
  Future<void> shareText(String text, Rect origin);
  Future<void> shareCsv(String contents, String fileName, Rect origin);
}

class NativeContentSharing implements ContentSharing {
  const NativeContentSharing();

  @override
  Future<void> shareText(String text, Rect origin) async {
    await SharePlus.instance.share(
      ShareParams(text: text, sharePositionOrigin: origin),
    );
  }

  @override
  Future<void> shareCsv(String contents, String fileName, Rect origin) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(utf8.encode(contents), mimeType: 'text/csv')],
        fileNameOverrides: [fileName],
        sharePositionOrigin: origin,
      ),
    );
  }
}

/// Override in tests or an embedding application without invoking native UI.
class SharingScope extends InheritedWidget {
  const SharingScope({super.key, required this.service, required super.child});
  final ContentSharing service;
  static ContentSharing of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SharingScope>()?.service ??
      const NativeContentSharing();
  @override
  bool updateShouldNotify(SharingScope oldWidget) =>
      service != oldWidget.service;
}

/// Anchors native popovers to the action that opened them.
Rect sharingOrigin(BuildContext context) {
  final renderObject = context.findRenderObject();
  if (renderObject is RenderBox &&
      renderObject.hasSize &&
      !renderObject.size.isEmpty) {
    return renderObject.localToGlobal(Offset.zero) & renderObject.size;
  }
  final size = MediaQuery.maybeSizeOf(context);
  if (size != null && !size.isEmpty) {
    return Rect.fromLTWH(size.width / 2, size.height / 2, 1, 1);
  }
  return const Rect.fromLTWH(0, 0, 1, 1);
}

Future<void> shareProperty(BuildContext context, String text) async {
  try {
    await SharingScope.of(context).shareText(text, sharingOrigin(context));
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not share. You can still copy these details.'),
        ),
      );
    }
  }
}
